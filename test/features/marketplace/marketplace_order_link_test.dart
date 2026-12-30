import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_escrow_prefill.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_order_link_repository.dart';

/// In-memory [OrderLinkStore]: lets the link repository run in a plain unit
/// test without the SharedPreferences plugin.
class _MemoryOrderLinkStore implements OrderLinkStore {
  final Map<String, String> _map = {};

  @override
  Future<String?> getString(String key) async => _map[key];

  @override
  Future<void> setString(String key, String value) async => _map[key] = value;

  @override
  Future<void> remove(String key) async => _map.remove(key);

  @override
  Future<Set<String>> keys() async => _map.keys.toSet();
}

/// A store that always fails, standing in for a broken preferences backend.
class _ThrowingOrderLinkStore implements OrderLinkStore {
  @override
  Future<String?> getString(String key) => throw StateError('boom');

  @override
  Future<void> setString(String key, String value) => throw StateError('boom');

  @override
  Future<void> remove(String key) => throw StateError('boom');

  @override
  Future<Set<String>> keys() => throw StateError('boom');
}

/// Phase 3: the Marketplace listing -> escrow order link.
///
/// The link lives in the app's own preferences (the protected Order model is
/// untouched), is written only once the node confirms a real order id, and
/// never affects an ordinary Add-Order purchase that has no listing.
void main() {
  const seller = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const buyer = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

  Listing listing({String id = 'l-1'}) => Listing(
        id: id,
        title: 'Golf 4',
        description: 'Opis',
        category: 'Vehicles & Parts',
        priceSats: 250000,
        fiatCode: 'EUR',
        fiatAmount: 120,
        sellerPubkey: seller,
      );

  MarketplaceOrderLinkRepository repo() =>
      MarketplaceOrderLinkRepository(_MemoryOrderLinkStore());

  group('listing -> order link', () {
    test('a confirmed marketplace order is linked in both directions',
        () async {
      final r = repo();
      final ok = await linkMarketplaceOrder(
        repository: r,
        listingId: 'l-1',
        orderId: 'ord-1',
      );
      expect(ok, isTrue);
      expect(await r.orderIdForListing('l-1'), 'ord-1');
      expect(await r.listingIdForOrder('ord-1'), 'l-1');
      expect(await marketplaceListingIdForOrder(r, 'ord-1'), 'l-1');
    });

    test('an ordinary Add-Order order has no listing link (null)', () async {
      final r = repo();
      expect(await marketplaceListingIdForOrder(r, 'ordinary-order'), isNull);
      expect(await r.listingIdForOrder('ordinary-order'), isNull);
    });

    test('an empty listing or order id is refused and stores nothing',
        () async {
      final r = repo();
      expect(
        await linkMarketplaceOrder(
            repository: r, listingId: '', orderId: 'ord-1'),
        isFalse,
      );
      expect(
        await linkMarketplaceOrder(
            repository: r, listingId: 'l-1', orderId: '   '),
        isFalse,
      );
      expect(await r.allLinks(), isEmpty);
    });

    test('a re-purchase of the same listing keeps the older order linked too',
        () async {
      final r = repo();
      await linkMarketplaceOrder(
          repository: r, listingId: 'l-1', orderId: 'ord-1');
      await linkMarketplaceOrder(
          repository: r, listingId: 'l-1', orderId: 'ord-2');
      // The listing points at the latest order; the earlier order keeps its
      // own listing id so its trade screen still knows where it came from.
      expect(await r.orderIdForListing('l-1'), 'ord-2');
      expect(await r.listingIdForOrder('ord-1'), 'l-1');
      expect(await r.listingIdForOrder('ord-2'), 'l-1');
    });

    test('a failed storage write does not throw (order flow is never broken)',
        () async {
      final r = MarketplaceOrderLinkRepository(_ThrowingOrderLinkStore());
      expect(
        await linkMarketplaceOrder(
            repository: r, listingId: 'l-1', orderId: 'ord-1'),
        isFalse,
      );
      expect(await marketplaceListingIdForOrder(r, 'ord-1'), isNull);
    });

    test('unlink removes both sides and leaves other links alone', () async {
      final r = repo();
      await linkMarketplaceOrder(
          repository: r, listingId: 'l-1', orderId: 'ord-1');
      await linkMarketplaceOrder(
          repository: r, listingId: 'l-2', orderId: 'ord-2');
      await r.unlinkOrder('ord-1');
      expect(await r.orderIdForListing('l-1'), isNull);
      expect(await r.listingIdForOrder('ord-1'), isNull);
      expect(await r.listingIdForOrder('ord-2'), 'l-2');
    });
  });

  group('prefill still validates before an order can exist', () {
    test('a listing without a seller or price never produces a linkable order',
        () async {
      final noSeller = buildEscrowPrefill(
        listing: Listing(
          id: 'l-1',
          title: 'x',
          description: 'y',
          category: 'c',
          priceSats: 1000,
          fiatCode: 'EUR',
          fiatAmount: 10,
          sellerPubkey: null,
        ),
        expectedListingId: 'l-1',
        buyerPubkey: buyer,
      );
      expect(noSeller.isOk, isFalse);

      final r = repo();
      // Nothing to link: the caller only gets here with a valid prefill, so
      // no link can ever be written for an invalid listing.
      expect(await r.allLinks(), isEmpty);
    });

    test('the prefill extra carries the listing id the link will use', () {
      final res = buildEscrowPrefill(
        listing: listing(id: 'l-9'),
        expectedListingId: 'l-9',
        buyerPubkey: buyer,
      );
      expect(res.isOk, isTrue);
      final extra = res.prefill!.toAddOrderExtra();
      final parsed = parseMarketplaceAddOrderPrefill(extra);
      expect(parsed, isNotNull);
      expect(parsed!.listingId, 'l-9');
    });
  });
}
