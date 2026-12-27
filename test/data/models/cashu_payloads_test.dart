import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/data/models/cashu_payloads.dart';
import 'package:satonero_mobile/data/models/enums/action.dart';
import 'package:satonero_mobile/data/models/payload.dart';

void main() {
  group('Cashu protocol payloads', () {
    test('cashu actions decode from the wire names', () {
      expect(Action.fromString('add-cashu-escrow'), Action.addCashuEscrow);
      expect(Action.fromString('cashu-escrow-locked'), Action.cashuEscrowLocked);
      expect(Action.fromString('cashu-pm-signature'), Action.cashuPmSignature);
    });

    test('CashuLockProof serializes and parses like mostro-core', () {
      const proof = CashuLockProof(
        token: 'cashuBtoken',
        mintUrl: 'https://mint.example.com',
        buyerPubkey: 'aa',
        sellerPubkey: 'bb',
        mostroPubkey: 'cc',
        feeToken: 'cashuBfee',
      );
      final wire = proof.toJson();
      expect(wire.keys, ['cashu_lock_proof']);
      final inner = wire['cashu_lock_proof'] as Map<String, dynamic>;
      expect(inner['fee_token'], 'cashuBfee');

      final parsed = Payload.fromJson(wire) as CashuLockProof;
      expect(parsed, proof);

      const noFee = CashuLockProof(
        token: 'cashuBtoken',
        mintUrl: 'https://mint.example.com',
        buyerPubkey: 'aa',
        sellerPubkey: 'bb',
        mostroPubkey: 'cc',
      );
      expect(
        (noFee.toJson()['cashu_lock_proof'] as Map<String, dynamic>)
            .containsKey('fee_token'),
        isFalse,
      );
    });

    test('CashuSignatures parses a list of P_M signatures', () {
      final parsed = Payload.fromJson({
        'cashu_signatures': [
          {'secret': 's1', 'signature': 'sig1'},
          {'secret': 's2', 'signature': 'sig2'},
        ],
      }) as CashuSignatures;
      expect(parsed.signatures.length, 2);
      expect(parsed.signatures.first.secret, 's1');
      expect(parsed.toJson().keys, ['cashu_signatures']);
    });
  });
}
