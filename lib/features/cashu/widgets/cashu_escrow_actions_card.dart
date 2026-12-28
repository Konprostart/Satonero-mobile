import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/data/models.dart';
import 'package:satonero_mobile/data/models/enums/action.dart' as actions;
import 'package:satonero_mobile/data/models/enums/role.dart';
import 'package:satonero_mobile/data/models/enums/status.dart';
import 'package:satonero_mobile/features/cashu/cashu_mint_provider.dart';
import 'package:satonero_mobile/features/cashu/wallet/cashu_wallet_api.dart';
import 'package:satonero_mobile/features/cashu/wallet/cashu_wallet_controller.dart';
import 'package:satonero_mobile/features/order/models/order_state.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/shared/providers/mostro_storage_provider.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';

/// Cashu escrow controls for a trade: seller locks the funds after the order is
/// taken, then later redeems/reclaims the locked tokens with delivered P_M
/// signatures or the seller locktime refund path.
class CashuEscrowActionsCard extends ConsumerStatefulWidget {
  const CashuEscrowActionsCard({
    super.key,
    required this.orderId,
    required this.order,
    required this.tradeState,
  });

  final String orderId;
  final Order order;
  final OrderState tradeState;

  @override
  ConsumerState<CashuEscrowActionsCard> createState() =>
      _CashuEscrowActionsCardState();
}

class _CashuEscrowActionsCardState
    extends ConsumerState<CashuEscrowActionsCard> {
  bool _busy = false;
  String? _message;

  @override
  Widget build(BuildContext context) {
    final mintUrl = widget.order.cashuMintUrl;
    if (mintUrl == null) return const SizedBox.shrink();

    final session = ref.watch(sessionProvider(widget.orderId));
    final wallet = ref.watch(cashuWalletProvider);
    final info = ref.watch(nodeEscrowInfoProvider).valueOrNull;
    final history =
        ref.watch(mostroMessageHistoryProvider(widget.orderId)).valueOrNull ??
            const <MostroMessage>[];

    CashuLockProof? lock;
    for (final msg in history) {
      final p = msg.getPayload<CashuLockProof>();
      if (msg.action == actions.Action.addCashuEscrow && p != null && p.mintUrl == mintUrl) {
        lock = p;
      }
    }
    final delivered = <CashuProofSignature>[];
    for (final msg in history) {
      final p = msg.getPayload<CashuSignatures>();
      if (msg.action == actions.Action.cashuPmSignature && p != null) {
        delivered.addAll(p.signatures);
      }
    }

    final colors = AppTheme.colors(context);
    final isSeller = session?.role == Role.seller;
    final canLock = isSeller &&
        lock == null &&
        widget.tradeState.status == Status.waitingPayment;

    if (canLock) {
      final balance = wallet.valueOrNull?.balance ?? BigInt.zero;
      return _card(
        context,
        colors,
        title: 'Cashu escrow',
        body: 'Lock ${widget.order.amount} sats from your Cashu wallet on $mintUrl.\n'
            'Wallet balance: $balance sats.\n'
            'The locktime floor is ${info?.escrowLocktimeDays ?? 3} days (+1 day safety margin).',
        children: [
          FilledButton(
            onPressed: _busy ? null : _lockEscrow,
            child: Text(_busy ? 'Locking…' : 'Lock Cashu escrow'),
          ),
        ],
      );
    }

    if (lock == null) return const SizedBox.shrink();
    final colors2 = AppTheme.colors(context);
    final status = widget.tradeState.status;
    final showActionStatus = status == Status.settledHoldInvoice ||
        status == Status.success ||
        status == Status.canceled ||
        status == Status.canceledByAdmin ||
        status == Status.cooperativelyCanceled ||
        status == Status.dispute;
    if (!showActionStatus) return const SizedBox.shrink();

    final isBuyer = !isSeller;

    // Buyer side: redeem the locked token with delivered seller signatures.
    if (isBuyer) {
      String statusText;
      if (delivered.isEmpty) {
        statusText = 'Waiting for seller signatures…';
      } else {
        statusText = 'Seller signatures received (${delivered.length}).';
      }
      return _card(
        context,
        colors2,
        title: 'Cashu escrow',
        body: 'Locked on $mintUrl. $statusText\n'
            '${status == Status.settledHoldInvoice ? 'Seller released the escrow; waiting for mint spend confirmation.\n' : ''}'
            '${status == Status.success ? 'Trade completed (backend confirmed).\n' : ''}'
            'Status: ${status.value}',
        children: [
          if (delivered.isNotEmpty) ...[
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => _redeem(lock!, delivered, signerSecret: true),
              child: Text(_busy ? 'Redeeming…' : 'Redeem escrow'),
            ),
          ],
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_message!),
            ),
        ],
      );
    }

    // Seller side: refund paths.
    return _card(
      context,
      colors2,
      title: 'Cashu escrow actions',
      body: 'Locked on $mintUrl. Delivered signatures: ${delivered.length}.\n'
          '${status == Status.settledHoldInvoice ? 'Released; waiting for mint spend confirmation.\n' : ''}'
          '${status == Status.success ? 'Trade completed (backend confirmed).\n' : ''}'
          'Status: ${status.value}',
      children: [
        if (delivered.isNotEmpty) ...[
          FilledButton(
            onPressed: _busy
                ? null
                : () => _redeem(lock!, delivered, signerSecret: true),
            child: Text(_busy ? 'Redeeming…' : 'Redeem escrow'),
          ),
          if (lock.feeToken != null)
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _redeemFee(lock!, delivered),
              child: const Text('Redeem fee refund'),
            ),
        ],
        if (status != Status.success)
          OutlinedButton(
            onPressed: _busy ? null : () => _refundAfterLocktime(lock!),
            child: const Text('Refund escrow after locktime'),
          ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_message!),
          ),
      ],
    );
  }

  Widget _card(
    BuildContext context,
    dynamic colors, {
    required String title,
    required String body,
    required List<Widget> children,
  }) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.cardBackground,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.textPrimary.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: TextStyle(color: colors.textSecondary, fontSize: 13),
          ),
          if (_message != null) ...[
            const SizedBox(height: 8),
            Text(
              _message!,
              style: TextStyle(color: colors.textPrimary, fontSize: 13),
            ),
          ],
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  Future<void> _lockEscrow() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final order = widget.order;
      final session = ref.read(sessionProvider(widget.orderId));
      final settings = ref.read(settingsProvider);
      final info = ref.read(nodeEscrowInfoProvider).valueOrNull;
      final buyer = order.buyerTradePubkey;
      final seller = order.sellerTradePubkey ?? session?.tradeKey.public;
      final mostro = settings.mostroPublicKey;
      if (buyer == null || buyer.isEmpty || seller == null || seller.isEmpty) {
        throw const CashuWalletException(
            'missing_keys', 'Buyer/seller trade keys are not available.');
      }
      if (mostro.isEmpty) {
        throw const CashuWalletException(
            'missing_keys', 'Mostro public key is not configured.');
      }
      if (order.amount <= 0) {
        throw const CashuWalletException(
            'invalid_amount', 'This order has no sat amount to lock.');
      }
      final days = (info?.escrowLocktimeDays ?? 3) + 1;
      final tokens = await ref
          .read(cashuWalletProvider.notifier)
          .createEscrowTokens(
            mintUrl: order.cashuMintUrl!,
            keys: P2pkEscrowKeys(
              buyerPublicKey: buyer,
              sellerPublicKey: seller,
              escrowPublicKey: mostro,
            ),
            amountSats: order.amount,
            locktimeDays: days,
            feeSats: 0,
            feeLocktimeMarginHours: 24,
          );
      final proof = CashuLockProof(
        token: tokens.escrowToken,
        mintUrl: order.cashuMintUrl!,
        buyerPubkey: buyer,
        sellerPubkey: seller,
        mostroPubkey: mostro,
        feeToken: tokens.feeToken,
      );
      await ref
          .read(orderNotifierProvider(widget.orderId).notifier)
          .lockCashuEscrow(proof);
      if (mounted) {
        setState(() => _message = 'Escrow lock submitted to Mostro.');
      }
    } on CashuWalletException catch (e) {
      if (mounted) setState(() => _message = 'Lock failed: ${e.message}');
    } catch (e) {
      if (mounted) setState(() => _message = 'Lock failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _redeem(
      CashuLockProof lock, List<CashuProofSignature> signatures,
      {required bool signerSecret}) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (signatures.isNotEmpty) {
        setState(() => _message = 'Validating signatures…');
      }
      final secret = signerSecret
          ? (ref.read(sessionProvider(widget.orderId))?.tradeKey.private ?? '')
          : '';
      final amount = await ref
          .read(cashuWalletProvider.notifier)
          .redeemLockedToken(
            mintUrl: lock.mintUrl,
            token: lock.token,
            signerSecretKeyHex: secret,
            signatures: signatures,
          );
      if (mounted) setState(() => _message = 'Redeemed $amount sats.');
    } on CashuWalletException catch (e) {
      if (mounted) setState(() => _message = 'Redeem failed: ${e.message}');
    } catch (e) {
      if (mounted) setState(() => _message = 'Redeem failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _redeemFee(
      CashuLockProof lock, List<CashuProofSignature> signatures) async {
    final fee = lock.feeToken;
    if (fee == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final amount = await ref
          .read(cashuWalletProvider.notifier)
          .redeemLockedToken(
            mintUrl: lock.mintUrl,
            token: fee,
            signerSecretKeyHex: '',
            signatures: signatures,
          );
      if (mounted) setState(() => _message = 'Fee refunded: $amount sats.');
    } on CashuWalletException catch (e) {
      if (mounted) setState(() => _message = 'Fee refund failed: ${e.message}');
    } catch (e) {
      if (mounted) setState(() => _message = 'Fee refund failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refundAfterLocktime(CashuLockProof lock) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final secret =
          ref.read(sessionProvider(widget.orderId))?.tradeKey.private ?? '';
      final amount = await ref
          .read(cashuWalletProvider.notifier)
          .redeemLockedToken(
            mintUrl: lock.mintUrl,
            token: lock.token,
            signerSecretKeyHex: secret,
            signatures: const [],
          );
      if (mounted) {
        setState(() => _message = 'Refunded $amount sats after locktime.');
      }
    } on CashuWalletException catch (e) {
      if (mounted) setState(() => _message = 'Refund failed: ${e.message}');
    } catch (e) {
      if (mounted) setState(() => _message = 'Refund failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
