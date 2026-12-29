import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';

/// The device cache must keep the listing author so a listing created on one
/// device resolves to the same ownership after a restart, exactly like the
/// relay copy (whose owner is the event `pubkey`).
void main() {
  group('Listing cache keeps seller identity', () {
    const seller = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

    final listing = Listing(
      id: 'l-1',
      title: 'Nike Air',
      description: 'Size 42',
      category: 'Physical Goods',
      priceSats: 150000,
      photoUrls: const ['https://cdn.example/a.jpg'],
      sellerPubkey: seller,
      sellerName: 'sneaker.shop',
      createdAt: DateTime.utc(2026, 12, 29, 12),
    );

    test('toCacheJson -> fromCacheJson keeps sellerPubkey', () {
      final restored = Listing.fromCacheJson(listing.toCacheJson());
      expect(restored.sellerPubkey, seller);
      expect(restored.sellerName, 'sneaker.shop');
      expect(restored.id, 'l-1');
      expect(restored.priceSats, 150000);
      expect(restored.photoUrls, ['https://cdn.example/a.jpg']);
      expect(restored.category, 'Physical Goods');
    });

    test('published content map does not carry the author key', () {
      final content = jsonDecode(listing.toCacheJson()) as Map<String, dynamic>;
      // The event content itself stays author-less: the Nostr event pubkey is
      // the authority for ownership.
      final published = listing.toContentMap();
      expect(published.containsKey('sellerPubkey'), isFalse);
      // ...while the cache copy does carry it.
      expect(content['sellerPubkey'], seller);
      expect(published['sellerName'], 'sneaker.shop');
    });

    test('relay copy and cached copy agree on ownership', () {
      // Relay copy: built from the event content + the event pubkey.
      final relayCopy = Listing.fromContentMap(
        jsonDecode(listing.toCacheJson()) as Map<String, dynamic>,
        eventId: 'l-1',
        sellerPubkey: seller,
        createdAt: listing.createdAt,
      );
      final cachedCopy = Listing.fromCacheJson(listing.toCacheJson());
      expect(relayCopy.sellerPubkey, cachedCopy.sellerPubkey);
      expect(relayCopy.sellerPubkey, seller);
    });

    test('a cache entry without seller still parses (legacy entries)', () {
      final legacy = Listing.fromJson(listing.toJson());
      expect(legacy.sellerPubkey, isNull);
      expect(legacy.title, 'Nike Air');
    });
  });
}
