import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/models/listing_promotion.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';

class NostrServiceStub extends NostrService {
  NostrServiceStub();
}


/// Promotion rules: operator-signed promotions only, active/expiry filtering,
/// forged events rejected, slider hidden with no active promotions.
void main() {
  const operator = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  const attacker = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  final service = PromotionService(NostrServiceStub(), operator);

  NostrEvent promoEvent(String pubkey, List<Map<String, dynamic>> promos) {
    return NostrEvent(
      id: 'evt-1',
      kind: PromotionService.kindPromotion,
      content: jsonEncode(promos),
      sig: 'sig',
      pubkey: pubkey,
      createdAt: DateTime.utc(2026, 12, 30),
      tags: [
        ['d', PromotionService.dTag],
      ],
    );
  }

  Map<String, dynamic> promo({
    required String status,
    required DateTime expiresAt,
    String id = 'p-1',
    String listingId = 'l-1',
  }) {
    return {
      'type': PromotionService.promoType,
      'promotionId': id,
      'listingId': listingId,
      'seller': 'c' * 64,
      'paymentHash': 'hash',
      'amountSats': 5000,
      'durationDays': 7,
      'status': status,
      'startsAt': DateTime.utc(2026, 12, 29).toIso8601String(),
      'expiresAt': expiresAt.toIso8601String(),
    };
  }

  test('forged promotion event (wrong author) is rejected', () {
    final evt = promoEvent(attacker, []);
    expect(service.isValidPromotionEvent(evt), isFalse);
  });

  test('operator event with the promotions d-tag is accepted', () {
    final evt = promoEvent(operator, []);
    expect(service.isValidPromotionEvent(evt), isTrue);
  });

  test('event without the promotions d-tag is rejected', () {
    final evt = NostrEvent(
      id: 'evt-2',
      kind: PromotionService.kindPromotion,
      content: '[]',
      sig: 'sig',
      pubkey: operator,
      createdAt: DateTime.utc(2026, 12, 30),
      tags: [
        ['d', 'mostro-rates'],
      ],
    );
    expect(service.isValidPromotionEvent(evt), isFalse);
  });

  test('parses promotion objects and ignores unknown shapes', () {
    final parsed = service.parsePromotions(jsonEncode([
      promo(status: 'active', expiresAt: DateTime.utc(2027, 1, 5)),
      {'type': 'something_else', 'promotionId': 'x'},
    ]));
    expect(parsed.length, 1);
    expect(parsed.first.promotionId, 'p-1');
    expect(parsed.first.status, PromotionStatus.active);
    expect(parsed.first.amountSats, 5000);
  });

  test('only active, non-expired promotions are active now', () {
    final now = DateTime.utc(2026, 12, 30);
    ListingPromotion build(String status, DateTime expires) =>
        ListingPromotion.fromContentMap(promo(status: status, expiresAt: expires));

    expect(build('active', now.add(const Duration(days: 1))).isActiveAt(now), isTrue);
    expect(build('active', now.subtract(const Duration(days: 1))).isActiveAt(now), isFalse);
    expect(build('pending', now.add(const Duration(days: 1))).isActiveAt(now), isFalse);
    expect(build('paid', now.add(const Duration(days: 1))).isActiveAt(now), isFalse);
    expect(build('expired', now.add(const Duration(days: 1))).isActiveAt(now), isFalse);
    expect(build('cancelled', now.add(const Duration(days: 1))).isActiveAt(now), isFalse);
  });

  test('featured listings are empty when there are no active promotions', () {
    // Override the promotion source with an empty list so the test does not
    // touch Nostr/relays.
    final container = ProviderContainer(overrides: [
      promotionsProvider.overrideWith((ref) => _EmptyPromotions()),
    ]);
    addTearDown(container.dispose);
    expect(container.read(promotedListingIdsProvider), isEmpty);
    expect(container.read(featuredListingsProvider), isEmpty);
  });
}


/// Minimal notifier that returns no promotions (does not touch Nostr).
class _EmptyPromotions extends PromotionsNotifier {
  _EmptyPromotions() : super(PromotionService(NostrServiceStub(), ''));
}
