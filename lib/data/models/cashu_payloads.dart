import 'package:satonero_mobile/data/models/payload.dart';

/// Seller's Cashu 2-of-3 escrow lock submitted on `add-cashu-escrow`.
///
/// Mirrors `mostro_core::message::CashuLockProof`: the escrow token, the mint
/// it lives on, the three parties' public keys and an optional fee token
/// locked to Mostro.
class CashuLockProof implements Payload {
  const CashuLockProof({
    required this.token,
    required this.mintUrl,
    required this.buyerPubkey,
    required this.sellerPubkey,
    required this.mostroPubkey,
    this.feeToken,
  });

  final String token;
  final String mintUrl;
  final String buyerPubkey;
  final String sellerPubkey;
  final String mostroPubkey;
  final String? feeToken;

  factory CashuLockProof.fromJson(Map<String, dynamic> json) {
    String need(String key) {
      final v = json[key];
      if (v is! String || v.isEmpty) {
        throw FormatException('Invalid CashuLockProof field: $key');
      }
      return v;
    }

    final fee = json['fee_token'];
    return CashuLockProof(
      token: need('token'),
      mintUrl: need('mint_url'),
      buyerPubkey: need('buyer_pubkey'),
      sellerPubkey: need('seller_pubkey'),
      mostroPubkey: need('mostro_pubkey'),
      feeToken: fee is String && fee.isNotEmpty ? fee : null,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
        type: {
          'token': token,
          'mint_url': mintUrl,
          'buyer_pubkey': buyerPubkey,
          'seller_pubkey': sellerPubkey,
          'mostro_pubkey': mostroPubkey,
          if (feeToken != null) 'fee_token': feeToken,
        },
      };

  @override
  String get type => 'cashu_lock_proof';

  @override
  bool operator ==(Object other) =>
      other is CashuLockProof &&
      other.token == token &&
      other.mintUrl == mintUrl &&
      other.buyerPubkey == buyerPubkey &&
      other.sellerPubkey == sellerPubkey &&
      other.mostroPubkey == mostroPubkey &&
      other.feeToken == feeToken;

  @override
  int get hashCode => Object.hash(
      token, mintUrl, buyerPubkey, sellerPubkey, mostroPubkey, feeToken);

  @override
  String toString() => 'CashuLockProof(mintUrl: $mintUrl)';
}

/// One Mostro `P_M` NUT-11 signature, keyed by the proof secret it signs.
class CashuProofSignature {
  const CashuProofSignature({required this.secret, required this.signature});

  final String secret;
  final String signature;

  factory CashuProofSignature.fromJson(Map<String, dynamic> json) {
    final secret = json['secret'];
    final signature = json['signature'];
    if (secret is! String || signature is! String) {
      throw const FormatException('Invalid CashuProofSignature');
    }
    return CashuProofSignature(secret: secret, signature: signature);
  }

  Map<String, dynamic> toJson() => {'secret': secret, 'signature': signature};

  @override
  bool operator ==(Object other) =>
      other is CashuProofSignature &&
      other.secret == secret &&
      other.signature == signature;

  @override
  int get hashCode => Object.hash(secret, signature);
}

/// Mostro's `P_M` signatures delivered on `cashu-pm-signature`.
class CashuSignatures implements Payload {
  const CashuSignatures(this.signatures);

  final List<CashuProofSignature> signatures;

  factory CashuSignatures.fromJson(List<dynamic> json) => CashuSignatures(
        json
            .whereType<Map<String, dynamic>>()
            .map(CashuProofSignature.fromJson)
            .toList(growable: false),
      );

  @override
  Map<String, dynamic> toJson() => {
        type: signatures.map((s) => s.toJson()).toList(growable: false),
      };

  @override
  String get type => 'cashu_signatures';

  @override
  bool operator ==(Object other) {
    if (other is! CashuSignatures ||
        other.signatures.length != signatures.length) {
      return false;
    }
    for (var i = 0; i < signatures.length; i++) {
      if (signatures[i] != other.signatures[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(signatures);
}
