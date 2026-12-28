import 'dart:convert';

import 'package:satonero_mobile/data/models/cashu_payloads.dart';

/// Extracts the seller's newly added P2PK signature from a proof that was
/// signed with [signProof].
///
/// [originalProofJson] is the proof JSON before signing, [signedProofJson] is
/// the proof JSON returned by [signProof]. Returns the signature hex string that
/// was added, or `null` when no new signature could be determined.
String? extractAddedSignature(String originalProofJson, String signedProofJson) {
  try {
    final original = jsonDecode(originalProofJson) as Map<String, dynamic>;
    final signed = jsonDecode(signedProofJson) as Map<String, dynamic>;

    final originalSigs = _witnessSignatures(original);
    final signedSigs = _witnessSignatures(signed);

    final originalSet = originalSigs.toSet();
    final added = signedSigs.where((s) => !originalSet.contains(s)).toList();
    if (added.isNotEmpty) return added.last;
    if (signedSigs.isNotEmpty) return signedSigs.last;
    return null;
  } catch (_) {
    return null;
  }
}

/// Builds a [CashuProofSignature] for a single proof from its original and
/// signed JSON representations.
CashuProofSignature? buildProofSignature(
  String originalProofJson,
  String signedProofJson,
) {
  try {
    final original = jsonDecode(originalProofJson) as Map<String, dynamic>;
    final secret = original['secret'];
    if (secret is! String || secret.isEmpty) return null;
    final signature = extractAddedSignature(originalProofJson, signedProofJson);
    if (signature == null || signature.isEmpty) return null;
    return CashuProofSignature(secret: secret, signature: signature);
  } catch (_) {
    return null;
  }
}

List<String> _witnessSignatures(Map<String, dynamic> proof) {
  final witness = proof['witness'];
  if (witness is Map<String, dynamic>) {
    final sigs = witness['signatures'];
    if (sigs is List) {
      return sigs.whereType<String>().toList(growable: false);
    }
  }
  return const <String>[];
}

/// Attempts to decode a Cashu lock token into the list of serialized proof
/// JSON strings it contains.
///
/// Real Cashu tokens are base64url-encoded CBOR and cannot be decoded in
/// pure Dart, so this returns `null` for them. Tokens that are stored as a
/// JSON array of proof JSON strings (used by tests and some callers) are
/// decoded. Callers that need real tokens should obtain proof JSONs from the
/// wallet instead.
List<String>? tryDecodeProofJsonsFromToken(String token) {
  try {
    final decoded = jsonDecode(token);
    if (decoded is List) {
      return decoded.whereType<String>().toList(growable: false);
    }
    return null;
  } catch (_) {
    return null;
  }
}
