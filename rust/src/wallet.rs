//! Client-side Cashu wallet orchestration (NUT-04 mint, NUT-05 melt, NUT-06
//! mint info, NUT-07 proof state check).
//!
//! This module wraps the Cashu Development Kit (`cdk` crate, MIT) with a
//! Redb-backed store (`cdk-redb`, MIT). It is deliberately exposed to Dart as a
//! set of **synchronous** FFI functions: each one `block_on`s the underlying
//! async CDK call on a process-wide Tokio runtime, so the `flutter_rust_bridge`
//! boundary stays simple and the Dart side only ever sees plain strings/u64s
//! (JSON for compound results). No code is copied from the AGPL-licensed
//! upstream `MostroP2P/app` client — everything here is the MIT/Apache-2.0 CDK.
//!
//! A wallet is keyed by its mint URL and cached in a process-wide registry for
//! the lifetime of the app. Proofs, quotes and transactions are persisted by
//! `cdk-redb` in the file at `db_path` (an absolute path supplied by Dart via
//! `path_provider`). The 64-byte signing seed is currently generated per
//! session; NUT-11 P2PK key-persistence across restarts is a documented
//! follow-up (see `docs/architecture/CASHU_WALLET_CLIENT.md`).

use std::collections::HashMap;
use std::path::Path;
use std::sync::{Arc, LazyLock, RwLock};

use anyhow::{anyhow, Context, Result};
use std::str::FromStr;

use cashu::amount::SplitTarget;
use cashu::nuts::CurrencyUnit;
use cdk::nuts::nut00::Witness;
use cdk::nuts::nut11::P2PKWitness;
use cdk::nuts::{Conditions, PaymentMethod, SigFlag, SpendingConditions, Token};
use cdk::wallet::{ReceiveOptions, Wallet};
use cdk_redb::WalletRedbDatabase;
use tokio::runtime::Runtime;

/// Process-wide Tokio runtime used to drive the async CDK wallet from the
/// synchronous FFI surface.
fn runtime() -> &'static Runtime {
    static RT: LazyLock<Runtime> =
        LazyLock::new(|| Runtime::new().expect("failed to build Tokio runtime"));
    &RT
}

/// Live wallets keyed by mint URL.
static WALLETS: LazyLock<RwLock<HashMap<String, Arc<Wallet>>>> =
    LazyLock::new(|| RwLock::new(HashMap::new()));

/// Load (or construct) the wallet for `mint_url`, backed by `db_path`.
fn ensure_wallet(mint_url: &str, db_path: &str) -> Result<Arc<Wallet>> {
    if let Some(wallet) = WALLETS
        .read()
        .map_err(|e| anyhow!("wallet registry poisoned: {e}"))?
        .get(mint_url)
    {
        return Ok(Arc::clone(wallet));
    }

    let mut seed = [0u8; 64];
    getrandom::getrandom(&mut seed).map_err(|e| anyhow!("rng failure: {e}"))?;

    let database = WalletRedbDatabase::new(Path::new(db_path))
        .context("open wallet database (does the parent directory exist?)")?;
    let wallet = Wallet::new(
        mint_url,
        CurrencyUnit::Sat,
        Arc::new(database),
        seed,
        None,
    )
    .map_err(|e| anyhow!("wallet initialization failed: {e}"))?;

    let wallet = Arc::new(wallet);
    WALLETS
        .write()
        .map_err(|e| anyhow!("wallet registry poisoned: {e}"))?
        .insert(mint_url.to_string(), Arc::clone(&wallet));
    Ok(wallet)
}

/// Fetch mint metadata (NUT-06) and return it as a JSON string.
///
/// This is the "Sync with mint" first step: it refreshes the mint's advertised
/// capabilities, keysets and fee schedule.
pub fn mint_info(mint_url: String, db_path: String) -> Result<String> {
    let wallet = ensure_wallet(&mint_url, &db_path)?;
    let info = runtime()
        .block_on(wallet.load_mint_info())
        .map_err(|e| anyhow!("fetch mint info: {e}"))?;
    serde_json::to_string(&info).context("serialize mint info")
}

/// Return the wallet's spendable balance in satoshis.
pub fn wallet_balance(mint_url: String, db_path: String) -> Result<u64> {
    let wallet = ensure_wallet(&mint_url, &db_path)?;
    let amount = runtime()
        .block_on(wallet.total_balance())
        .map_err(|e| anyhow!("read balance: {e}"))?;
    Ok(u64::from(amount))
}

/// Create a NUT-04 mint quote and return its Lightning invoice + quote id.
///
/// The caller pays the returned `invoice`; once paid it calls [`mint_tokens`]
/// with `quote_id` to settle the deposit into ecash proofs.
///
/// Returns JSON: `{"quote_id": "...", "invoice": "..."}`.
pub fn receive_invoice(mint_url: String, db_path: String, amount_sats: u64) -> Result<String> {
    let wallet = ensure_wallet(&mint_url, &db_path)?;
    let amount = cashu::Amount::from(amount_sats);
    let quote = runtime()
        .block_on(wallet.mint_quote(
            PaymentMethod::BOLT11,
            Some(amount),
            Some("Satonero Cashu wallet deposit".to_string()),
            None,
        ))
        .map_err(|e| anyhow!("create mint quote: {e}"))?;

    let value = serde_json::json!({
        "quote_id": quote.id,
        "invoice": quote.request,
        "amount_sats": amount_sats,
    });
    serde_json::to_string(&value).context("serialize mint quote")
}

/// Settle a paid NUT-04 mint quote, returning the amount minted in satoshis.
pub fn mint_tokens(mint_url: String, db_path: String, quote_id: String) -> Result<u64> {
    let wallet = ensure_wallet(&mint_url, &db_path)?;
    let proofs = runtime()
        .block_on(wallet.mint(&quote_id, SplitTarget::None, None))
        .map_err(|e| anyhow!("mint tokens: {e}"))?;

    let minted: u64 = proofs.iter().map(|p| u64::from(p.amount)).sum();
    Ok(minted)
}

/// Receive an encoded Cashu token (NUT-00), returning the amount in satoshis.
pub fn receive_token(mint_url: String, db_path: String, token: String) -> Result<u64> {
    let wallet = ensure_wallet(&mint_url, &db_path)?;
    let amount = runtime()
        .block_on(wallet.receive(&token, cdk::wallet::ReceiveOptions::default()))
        .map_err(|e| anyhow!("receive token: {e}"))?;
    Ok(u64::from(amount))
}

/// Pay a Lightning invoice (NUT-05 melt), returning the payment preimage.
pub fn send_invoice(mint_url: String, db_path: String, bolt11: String) -> Result<String> {
    let wallet = ensure_wallet(&mint_url, &db_path)?;
    let quote = runtime()
        .block_on(wallet.melt_quote(PaymentMethod::BOLT11, &bolt11, None, None))
        .map_err(|e| anyhow!("create melt quote: {e}"))?;

    let prepared = runtime()
        .block_on(wallet.prepare_melt(&quote.id, HashMap::new()))
        .map_err(|e| anyhow!("prepare melt: {e}"))?;

    let finalized = runtime()
        .block_on(prepared.confirm())
        .map_err(|e| anyhow!("melt payment: {e}"))?;

    let value = serde_json::json!({
        "preimage": finalized.payment_proof(),
        "amount_sats": u64::from(finalized.amount()),
    });
    serde_json::to_string(&value).context("serialize melt result")
}

/// Synchronize the wallet with the mint.
///
/// Checks the spend state of every pending proof (NUT-07), then refreshes mint
/// metadata (NUT-06). Returns JSON:
/// `{"balance_sats": ..., "freed_sats": ..., "mint_name": "...", "mint_version": "..."}`.
pub fn sync_wallet(mint_url: String, db_path: String) -> Result<String> {
    let wallet = ensure_wallet(&mint_url, &db_path)?;

    let freed = runtime()
        .block_on(wallet.check_all_pending_proofs())
        .map_err(|e| anyhow!("check pending proofs: {e}"))?;

    let balance = runtime()
        .block_on(wallet.total_balance())
        .map_err(|e| anyhow!("read balance: {e}"))?;

    let info = runtime()
        .block_on(wallet.load_mint_info())
        .map_err(|e| anyhow!("refresh mint info: {e}"))?;

    let value = serde_json::json!({
        "balance_sats": u64::from(balance),
        "freed_sats": u64::from(freed),
        "mint_name": info.name,
        "mint_version": info.version,
    });
    serde_json::to_string(&value).context("serialize sync summary")
}

/// Parse a 33-byte compressed secp256k1 public key, accepting either the
/// compressed 66-hex form or a Nostr x-only 64-hex key (prepends `02`).
fn parse_pubkey_hex(hex: &str, role: &str) -> Result<cashu::PublicKey> {
    let trimmed = hex.trim();
    let normalized = match trimmed.len() {
        64 => format!("02{trimmed}"),
        66 => trimmed.to_string(),
        n => anyhow::bail!("{role} public key must be 64 or 66 hex chars, got {n}"),
    };
    cashu::PublicKey::from_hex(&normalized).with_context(|| format!("parse {role} public key"))
}

fn unix_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

async fn lock_wallet_proofs(
    wallet: &Wallet,
    mint_url: &str,
    amount_sats: u64,
    conditions: SpendingConditions,
) -> Result<String> {
    if amount_sats == 0 {
        anyhow::bail!("locked amount must be greater than zero");
    }
    let proofs = wallet
        .get_unspent_proofs()
        .await
        .map_err(|e| anyhow!("load wallet proofs: {e}"))?;
    let locked = wallet
        .swap(
            Some(cashu::Amount::from(amount_sats)),
            SplitTarget::default(),
            proofs,
            Some(conditions),
            false,
            false,
        )
        .await
        .map_err(|e| anyhow!("lock proofs at mint: {e}"))?
        .ok_or_else(|| anyhow!("mint returned no locked proofs"))?;
    let total: u64 = locked.iter().map(|p| u64::from(p.amount)).sum();
    if total != amount_sats {
        anyhow::bail!("locked output total {total} does not match requested {amount_sats}");
    }
    let mint = cdk::mint_url::MintUrl::from_str(mint_url)
        .with_context(|| format!("parse mint url {mint_url}"))?;
    let token = Token::new(mint, locked, None, CurrencyUnit::Sat);
    Ok(token.to_string())
}

/// Lock the seller's spendable proofs into the Cashu escrow token(s).
///
/// The escrow token is NUT-11 P2PK 2-of-3 over {buyer, seller, mostro} with
/// `refund = [seller]` and the seller-recovery locktime. When `fee_sats > 0`
/// a second P2PK token locked to Mostro with `refund = [seller]` and a longer
/// locktime is created for the seller-funded fee. Returns JSON:
/// `{"escrow_token":"...", "fee_token":"..." | null}`.
pub fn create_escrow_tokens(
    mint_url: String,
    db_path: String,
    amount_sats: u64,
    buyer_pubkey_hex: String,
    seller_pubkey_hex: String,
    mostro_pubkey_hex: String,
    locktime_days: u32,
    fee_sats: u64,
    fee_locktime_margin_hours: u64,
) -> Result<String> {
    let wallet = ensure_wallet(&mint_url, &db_path)?;
    let p_b = parse_pubkey_hex(&buyer_pubkey_hex, "buyer")?;
    let p_s = parse_pubkey_hex(&seller_pubkey_hex, "seller")?;
    let p_m = parse_pubkey_hex(&mostro_pubkey_hex, "mostro")?;
    if p_b == p_s || p_b == p_m || p_s == p_m {
        anyhow::bail!("buyer, seller and mostro public keys must be distinct");
    }
    let now = unix_now();
    let locktime = now + u64::from(locktime_days) * 86_400;

    let mut fee_token: Option<String> = None;
    if fee_sats > 0 {
        let fee_locktime = locktime + fee_locktime_margin_hours * 3_600;
        let fee_conditions = SpendingConditions::P2PKConditions {
            data: p_m,
            conditions: Some(Conditions {
                locktime: Some(fee_locktime),
                pubkeys: None,
                refund_keys: Some(vec![p_s]),
                num_sigs: Some(1),
                sig_flag: SigFlag::SigInputs,
                num_sigs_refund: None,
            }),
        };
        let token = runtime()
            .block_on(lock_wallet_proofs(
                &wallet,
                &mint_url,
                fee_sats,
                fee_conditions,
            ))
            .context("lock fee token")?;
        fee_token = Some(token);
    }

    let escrow_conditions = SpendingConditions::P2PKConditions {
        data: p_s,
        conditions: Some(Conditions {
            locktime: Some(locktime),
            pubkeys: Some(vec![p_b, p_m]),
            refund_keys: Some(vec![p_s]),
            num_sigs: Some(2),
            sig_flag: SigFlag::SigInputs,
            num_sigs_refund: None,
        }),
    };
    let escrow_token = runtime()
        .block_on(lock_wallet_proofs(
            &wallet,
            &mint_url,
            amount_sats,
            escrow_conditions,
        ))
        .context("lock escrow token")?;

    let value = serde_json::json!({
        "escrow_token": escrow_token,
        "fee_token": fee_token,
    });
    serde_json::to_string(&value).context("serialize escrow tokens")
}

/// Add delivered P2PK signatures (e.g. Mostro's `P_M` signatures) and an
/// optional local signer key to a locked Cashu token, then redeem (NUT-03
/// swap) it into the wallet. Returns the redeemed amount in sats.
///
/// `signer_secret_hex` is empty for the fee-refund case (the delivered P_M
/// signature alone satisfies the 1-of-1 fee lock). `signatures_json` is a JSON
/// array of `{"secret":"...","signature":"..."}` objects; pass `"[]"` when
/// redeeming via the seller refund path after locktime.
pub fn redeem_locked_token(
    mint_url: String,
    db_path: String,
    token_str: String,
    signer_secret_hex: String,
    signatures_json: String,
) -> Result<u64> {
    let wallet = ensure_wallet(&mint_url, &db_path)?;
    let keysets = runtime()
        .block_on(wallet.load_mint_keysets())
        .map_err(|e| anyhow!("load mint keysets: {e}"))?;
    let token = Token::from_str(token_str.trim()).context("parse Cashu token")?;
    let mint = token.mint_url().context("token mint url")?;
    let mut proofs = token.proofs(&keysets).context("decode token proofs")?;

    let raw_signatures: Vec<serde_json::Value> =
        serde_json::from_str(&signatures_json).context("parse delivered signatures")?;
    let mut delivered: Vec<(String, String)> = Vec::new();
    for value in &raw_signatures {
        let secret = value
            .get("secret")
            .and_then(|v| v.as_str())
            .ok_or_else(|| anyhow!("delivered signature missing secret"))?;
        let signature = value
            .get("signature")
            .and_then(|v| v.as_str())
            .ok_or_else(|| anyhow!("delivered signature missing signature"))?;
        delivered.push((secret.to_string(), signature.to_string()));
    }
    if delivered.is_empty() && signer_secret_hex.trim().is_empty() {
        anyhow::bail!("redeem requires delivered signatures or a signer key");
    }
    let signer = if signer_secret_hex.trim().is_empty() {
        None
    } else {
        Some(
            cashu::SecretKey::from_hex(signer_secret_hex.trim())
                .context("parse signer secret key")?,
        )
    };

    for proof in proofs.iter_mut() {
        let secret = proof.secret.to_string();
        let matching: Vec<String> = delivered
            .iter()
            .filter(|(s, _)| *s == secret)
            .map(|(_, signature)| signature.clone())
            .collect();
        if !matching.is_empty() {
            let mut witness = match proof.witness.take() {
                Some(w) => w,
                None => Witness::P2PKWitness(P2PKWitness::default()),
            };
            witness.add_signatures(matching);
            proof.witness = Some(witness);
        }
        if let Some(secret_key) = signer.clone() {
            proof
                .sign_p2pk(secret_key)
                .context("sign locked proof with local key")?;
        }
        proof
            .verify_p2pk()
            .context("locked proof signatures do not satisfy its P2PK conditions")?;
    }

    let updated = Token::new(mint, proofs, None, CurrencyUnit::Sat).to_string();
    let amount = runtime()
        .block_on(wallet.receive(&updated, ReceiveOptions::default()))
        .map_err(|e| anyhow!("redeem locked token at mint: {e}"))?;
    Ok(u64::from(amount))
}

/// Decode a Cashu token (CBOR/NUT-00) into the list of serialized proof JSON
/// strings it contains, so the Dart side can sign each proof (e.g. the
/// seller's P2PK release signature) without re-implementing the Cashu codec.
///
/// Returns a JSON array of proof JSON strings. The mint is contacted to load
/// its keysets, mirroring `redeem_locked_token`.
pub fn decode_token_proofs(
    mint_url: String,
    db_path: String,
    token_str: String,
) -> Result<String> {
    let wallet = ensure_wallet(&mint_url, &db_path)?;
    let keysets = runtime()
        .block_on(wallet.load_mint_keysets())
        .map_err(|e| anyhow!("load mint keysets: {e}"))?;
    let token = Token::from_str(token_str.trim()).context("parse Cashu token")?;
    let proofs = token.proofs(&keysets).context("decode token proofs")?;
    let mut out: Vec<String> = Vec::with_capacity(proofs.len());
    for proof in proofs {
        let json = serde_json::to_string(&proof).context("serialize proof")?;
        out.push(json);
    }
    serde_json::to_string(&out).context("serialize proof list")
}

