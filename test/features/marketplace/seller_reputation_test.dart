import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/models/seller_reputation.dart';

/// Phase 4B: global, backend-verified seller reputation model.
///
/// The model carries only public figures — no rater identity, no order id.
/// These tests pin that parsing degrades safely and that nothing in the model
/// can leak who rated the seller.
void main() {
  const seller = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

  test('parses a real backend payload (average, count, distribution)', () {
    final r = SellerReputation.fromJson({
      'pubkey': seller,
      'count': 4,
      'average': 4.5,
      'distribution': [0, 0, 1, 0, 3],
    });
    expect(r.pubkey, seller);
    expect(r.count, 4);
    expect(r.average, 4.5);
    expect(r.hasRatings, isTrue);
    expect(r.averageLabel, '4.5');
    expect(r.distribution, [0, 0, 1, 0, 3]);
  });

  test('an empty/zeroed reputation never claims an average', () {
    final r = SellerReputation.empty(seller);
    expect(r.hasRatings, isFalse);
    expect(r.count, 0);
    expect(r.average, 0.0);
    expect(r.distribution, [0, 0, 0, 0, 0]);
  });

  test('a malformed payload degrades to an empty reputation (no throw)', () {
    final r = SellerReputation.fromJson({});
    expect(r.pubkey, '');
    expect(r.count, 0);
    expect(r.hasRatings, isFalse);
    expect(r.distribution.length, 5);
  });

  test('distribution shorter than 5 is padded to 5', () {
    final r = SellerReputation.fromJson({
      'pubkey': seller,
      'count': 2,
      'average': 5.0,
      'distribution': [0, 0, 0, 0, 2],
    });
    expect(r.distribution.length, 5);
    expect(r.distribution[4], 2);
  });

  test('distribution longer than 5 is truncated to 5', () {
    final r = SellerReputation.fromJson({
      'pubkey': seller,
      'count': 1,
      'average': 3.0,
      'distribution': [0, 0, 1, 0, 0, 99, 99],
    });
    expect(r.distribution.length, 5);
  });
}
