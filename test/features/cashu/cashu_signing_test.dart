import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/data/models/cashu_payloads.dart';
import 'package:satonero_mobile/features/cashu/cashu_signing.dart';

void main() {
  group('Cashu seller signing helpers', () {
    test('extractAddedSignature returns the newly added signature', () {
      const original = '{"secret":"s1","witness":{"signatures":[]}}';
      const signed =
          '{"secret":"s1","witness":{"signatures":["sig1"]}}';
      expect(extractAddedSignature(original, signed), 'sig1');
    });

    test('extractAddedSignature returns null on garbage', () {
      expect(extractAddedSignature('nope', 'also nope'), isNull);
    });

    test('buildProofSignature builds a CashuProofSignature', () {
      const original = '{"secret":"s1","witness":{"signatures":[]}}';
      const signed =
          '{"secret":"s1","witness":{"signatures":["sig1"]}}';
      final sig = buildProofSignature(original, signed);
      expect(sig, isNotNull);
      expect(sig!.secret, 's1');
      expect(sig.signature, 'sig1');
    });

    test('tryDecodeProofJsonsFromToken decodes a JSON array of proof strings', () {
      final token = jsonEncode(['{"secret":"a"}', '{"secret":"b"}']);
      final decoded = tryDecodeProofJsonsFromToken(token);
      expect(decoded, hasLength(2));
    });

    test('tryDecodeProofJsonsFromToken returns null for non-JSON token', () {
      expect(tryDecodeProofJsonsFromToken('cashuAxyz'), isNull);
    });

    test('CashuSignatures round-trips through JSON', () {
      const sigs = CashuSignatures([
        CashuProofSignature(secret: 's1', signature: 'sig1'),
      ]);
      final parsed = CashuSignatures.fromJson(
        (sigs.toJson()['cashu_signatures'] as List),
      );
      expect(parsed, sigs);
    });
  });
}
