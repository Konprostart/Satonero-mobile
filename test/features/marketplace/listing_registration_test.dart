import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_registration_store.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_api_client.dart';

/// F4: a failed ownership registration is stored (listing id + original event
/// id) and retried later with the exact same identifiers, so a retry can never
/// create a different listing identity or a duplicate listing.
void main() {
  const priv = '4b0c1d1c9d1f6a2c3e8b7c9a0d1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e';
  const listing = 'l-1';
  const eventId = 'cd' * 32;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('store keeps pending entries across instances (restart-safe)', () async {
    final prefs = SharedPreferencesAsync();
    final store = ListingRegistrationStore(prefs);
    await store.markPending(listing, eventId);

    // A new store (as after an app restart) sees the same pending entry.
    final restarted = ListingRegistrationStore(SharedPreferencesAsync());
    final pending = await restarted.pending();
    expect(pending, {listing: eventId});
    expect(await restarted.originalEventIdFor(listing), eventId);

    await restarted.clear(listing);
    expect(await ListingRegistrationStore(SharedPreferencesAsync()).pending(),
        isEmpty);
  });

  test('failed registration is stored and retried with the same event id',
      () async {
    final requests = <http.Request>[];
    var fail = true;
    final api = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      requests.add(req);
      if (req.url.path == '/marketplace/listings/register') {
        if (fail) return http.Response('relay unavailable', 503);
        return http.Response(
          jsonEncode({
            'listing_id': listing,
            'owner_pubkey': 'ab' * 32,
            'original_event_id': eventId,
            'registered_at': 1700000000,
            'created': true,
          }),
          200,
        );
      }
      return http.Response('nope', 404);
    }));
    final store = ListingRegistrationStore(SharedPreferencesAsync());
    final service = ListingRegistrationService(api, store);

    final first = await service.register(
        privateKey: priv, listingId: listing, originalEventId: eventId);
    expect(first, isFalse);
    // stored for retry with the exact same identifiers
    expect(await store.pending(), {listing: eventId});
    expect(requests.last.url.path, '/marketplace/listings/register');
    expect((jsonDecode(requests.last.body) as Map)['original_event_id'], eventId);

    // backend comes back: retry uses the SAME listing_id + original_event_id
    fail = false;
    final confirmed = await service.retryPending(priv);
    expect(confirmed, 1);
    expect(await store.pending(), isEmpty);
    final retryBody = jsonDecode(requests.last.body) as Map<String, dynamic>;
    expect(retryBody['listing_id'], listing);
    expect(retryBody['original_event_id'], eventId);
    // a retry does not create a new event: the only payload is the pair.
    expect(retryBody.keys.toSet(), {'listing_id', 'original_event_id'});
  });

  test('transport failure keeps the entry pending for the next retry',
      () async {
    final api = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      throw Exception('network down');
    }));
    final store = ListingRegistrationStore(SharedPreferencesAsync());
    final service = ListingRegistrationService(api, store);

    final ok = await service.register(
        privateKey: priv, listingId: listing, originalEventId: eventId);
    expect(ok, isFalse);
    expect(await store.pending(), {listing: eventId});

    // A retry while offline keeps the same entry (no new event id, no dup).
    expect(await service.retryPending(priv), 0);
    expect(await store.pending(), {listing: eventId});
  });

  test('a 403 registration is not retried endlessly', () async {
    var hits = 0;
    final api = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      hits++;
      return http.Response('listing is already owned by another pubkey', 403);
    }));
    final store = ListingRegistrationStore(SharedPreferencesAsync());
    await store.markPending(listing, eventId);
    final service = ListingRegistrationService(api, store);

    final confirmed = await service.retryPending(priv);
    expect(confirmed, 0);
    expect(hits, 1);
    // A permanent refusal drops the pending entry, so the next visit does not
    // hit the backend again.
    expect(await store.pending(), isEmpty);
    await service.retryPending(priv);
    expect(hits, 1);
  });
}
