import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/listing_promotion.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _NostrStub extends NostrService {}

Listing listing(String id) => Listing(
      id: id,
      title: 'Listing $id',
      description: 'opis',
      category: 'Other',
      priceSats: 1000,
      sellerPubkey: 'a' * 64,
    );

ListingPromotion promo({
  required String id,
  required String listingId,
  required String status,
  required DateTime expiresAt,
}) =>
    ListingPromotion.fromContentMap({
      'type': PromotionService.promoType,
      'promotionId': id,
      'listingId': listingId,
      'seller': 'a' * 64,
      'paymentHash': 'hash-$id',
      'amountSats': 5000,
      'durationDays': 7,
      'status': status,
      'startsAt': DateTime.now().subtract(const Duration(days: 1)).toIso8601String(),
      'expiresAt': expiresAt.toIso8601String(),
    });

/// Featured slider data source: only active, non-expired paid promotions show
/// in [featuredListingsProvider]; a plain (non-promoted) listing never does.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  ProviderContainer container({
    required List<Listing> listings,
    required List<ListingPromotion> promotions,
  }) {
    final c = ProviderContainer(overrides: [
      listingsStateProvider.overrideWith((ref) {
        final n = _FakeListings(
          ListingService(_NostrStub()),
          SharedPreferencesAsync(),
        );
        for (final l in listings) {
          n.upsertLocal(l);
        }
        return n;
      }),
      promotionsProvider.overrideWith((ref) => _FakePromotions(promotions)),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  final inFuture = DateTime.now().add(const Duration(days: 3));
  final past = DateTime.now().subtract(const Duration(days: 1));

  test('no active promotions -> featured list is empty (slider hidden)', () {
    final c = container(
      listings: [listing('l-1')],
      promotions: [
        promo(id: 'p-1', listingId: 'l-1', status: 'expired', expiresAt: inFuture),
        promo(id: 'p-2', listingId: 'l-1', status: 'pending', expiresAt: inFuture),
      ],
    );
    expect(c.read(promotedListingIdsProvider), isEmpty);
    expect(c.read(featuredListingsProvider), isEmpty);
  });

  test('one active promotion -> one featured listing', () {
    final c = container(
      listings: [listing('l-1'), listing('l-2')],
      promotions: [
        promo(id: 'p-1', listingId: 'l-1', status: 'active', expiresAt: inFuture),
      ],
    );
    expect(c.read(promotedListingIdsProvider), {'l-1'});
    expect(c.read(featuredListingsProvider).map((l) => l.id).toList(), ['l-1']);
  });

  test('two and three active promotions -> all featured listings', () {
    final c2 = container(
      listings: [listing('l-1'), listing('l-2'), listing('l-3')],
      promotions: [
        promo(id: 'p-1', listingId: 'l-1', status: 'active', expiresAt: inFuture),
        promo(id: 'p-2', listingId: 'l-2', status: 'active', expiresAt: inFuture),
      ],
    );
    expect(c2.read(featuredListingsProvider).map((l) => l.id).toSet(),
        {'l-1', 'l-2'});

    final c3 = container(
      listings: [listing('l-1'), listing('l-2'), listing('l-3'), listing('l-4')],
      promotions: [
        promo(id: 'p-1', listingId: 'l-1', status: 'active', expiresAt: inFuture),
        promo(id: 'p-2', listingId: 'l-2', status: 'active', expiresAt: inFuture),
        promo(id: 'p-3', listingId: 'l-3', status: 'active', expiresAt: inFuture),
      ],
    );
    expect(c3.read(featuredListingsProvider).map((l) => l.id).toSet(),
        {'l-1', 'l-2', 'l-3'});
  });

  test('a plain non-promoted listing never appears in the featured list', () {
    final c = container(
      listings: [listing('l-1'), listing('l-2')],
      promotions: [
        promo(id: 'p-1', listingId: 'l-1', status: 'active', expiresAt: inFuture),
      ],
    );
    final ids = c.read(featuredListingsProvider).map((l) => l.id).toList();
    expect(ids, ['l-1']);
    expect(ids.contains('l-2'), isFalse);
  });

  test('an expired promotion drops the listing from the featured list', () {
    final c = container(
      listings: [listing('l-1')],
      promotions: [
        promo(id: 'p-1', listingId: 'l-1', status: 'active', expiresAt: past),
      ],
    );
    expect(c.read(featuredListingsProvider), isEmpty);
  });
}

class _FakePromotions extends PromotionsNotifier {
  _FakePromotions(List<ListingPromotion> initial)
      : super(PromotionService(_NostrStub(), '')) {
    state = initial;
  }

  @override
  Future<void> refresh() async {}
}

class _FakeListings extends ListingsNotifier {
  _FakeListings(super.service, super.prefs) {
    state = const ListingsState();
  }

  @override
  Future<void> refresh() async {}

  @override
  void dispose() {
    super.dispose();
  }
}
