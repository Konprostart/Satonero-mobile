import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_registration_store.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_api_client.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';

/// Ownership registration: the SIGNED kind-30019 event is the ownership proof;
/// pending entries are scoped to the owner pubkey, keep the original signed
/// event immutable (edits only update the latest event id), survive restarts,
/// and only the signed-in owner can retry or clear them.
void main() {
  // Two different users (valid 32-byte secp256k1 private keys).
  const privA = '4b0c1d1c9d1f6a2c3e8b7c9a0d1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e';
  const privB = '5a1d2e3f4a5b6c7d8e9f0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0c1d';
  const listing = 'l-1';
  final originalEventId = 'cd' * 32;
  final editedEventId = 'ef' * 32;

  Map<String, dynamic> signedEvent(String id) => {
        'id': id,
        'pubkey': 'ab' * 32,
        'created_at': 1700000000,
        'kind': 30019,
        'tags': [
          ['d', 'satonero-marketplace:$listing'],
        ],
        'content':
            '{"type":"satonero_marketplace_listing","listingId":"$listing"}',
        'sig': 'aa' * 64,
      };

  final originalEvent = signedEvent(originalEventId);
  final editedEvent = signedEvent(editedEventId);

  late String pubA;
  late String pubB;

  setUpAll(() {
    pubA = NostrUtils.derivePublicKey(privA).toLowerCase();
    pubB = NostrUtils.derivePublicKey(privB).toLowerCase();
  });

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  PromotionApiClient apiWith(
      Future<http.Response> Function(http.Request req) handler) {
    return PromotionApiClient('https://api.example',
        httpClient: MockClient(handler));
  }

  test('pending entry survives a restart and carries the signed original event',
      () async {
    final store = ListingRegistrationStore(SharedPreferencesAsync());
    await store.markPending(
      ownerPubkey: pubA,
      listingId: listing,
      originalEventId: originalEventId,
      originalEvent: originalEvent,
    );

    // A new store (as after an app restart) sees the same pending entry.
    final restarted = ListingRegistrationStore(SharedPreferencesAsync());
    final entries = await restarted.pendingFor(pubA);
    expect(entries, hasLength(1));
    expect(entries.first.ownerPubkey, pubA);
    expect(entries.first.listingId, listing);
    expect(entries.first.originalEventId, originalEventId);
    expect(entries.first.originalEvent['id'], originalEventId);
    expect(entries.first.originalEvent['sig'], originalEvent['sig']);
  });

  // ── N3: pending entries are bound to the owner pubkey ────────────────────

  test('N3: user B cannot see, retry or delete user A pending registration',
      () async {
    final store = ListingRegistrationStore(SharedPreferencesAsync());
    await store.markPending(
      ownerPubkey: pubA,
      listingId: listing,
      originalEventId: originalEventId,
      originalEvent: originalEvent,
    );

    // What B sees: only B's own entries (none).
    expect(await store.pendingFor(pubB), isEmpty);
    // B's clear() addresses B's own key only; A's entry is untouched.
    await store.clear(pubB, listing);
    expect((await store.pendingFor(pubA)).single.originalEventId, originalEventId);

    // B's retry sends nothing: no request is made with B's key for A's listing.
    final requests = <http.Request>[];
    final api = apiWith((req) async {
      requests.add(req);
      return http.Response('forbidden', 403);
    });
    final service = ListingRegistrationService(api, store);
    expect(await service.retryPending(privB), 0);
    expect(requests, isEmpty);
    // A's pending entry is still there.
    expect((await store.pendingFor(pubA)).single.originalEventId, originalEventId);
  });

  test('N3: user A returns and completes the pending registration', () async {
    final store = ListingRegistrationStore(SharedPreferencesAsync());
    await store.markPending(
      ownerPubkey: pubA,
      listingId: listing,
      originalEventId: originalEventId,
      originalEvent: originalEvent,
    );

    final api = apiWith((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final sentEvent = body['event'] as Map<String, dynamic>;
      expect(sentEvent['id'], originalEventId);
      return http.Response(
        jsonEncode({
          'listing_id': listing,
          'owner_pubkey': pubA,
          'original_event_id': originalEventId,
          'registered_at': 1700000000,
          'created': true,
        }),
        200,
      );
    });
    final service = ListingRegistrationService(api, store);
    await service.retryPending(privB);
    expect((await store.pendingFor(pubA)).single.originalEventId, originalEventId);

    // A comes back: its entry is still there and the retry confirms it.
    expect(await service.retryPending(privA), 1);
    expect(await store.pendingFor(pubA), isEmpty);
  });

  test('N3: a 403 for an owner-owned entry drops only that owner entry',
      () async {
    final store = ListingRegistrationStore(SharedPreferencesAsync());
    await store.markPending(
      ownerPubkey: pubA,
      listingId: 'a-1',
      originalEventId: originalEventId,
      originalEvent: originalEvent,
    );
    await store.markPending(
      ownerPubkey: pubB,
      listingId: 'b-1',
      originalEventId: originalEventId,
      originalEvent: originalEvent,
    );

    var hits = 0;
    final api = apiWith((req) async {
      hits++;
      return http.Response('listing is already owned by another pubkey', 403);
    });
    final service = ListingRegistrationService(api, store);
    expect(await service.retryPending(privA), 0);
    // A's entry (sent by A) is dropped after the permanent refusal…
    expect(await store.pendingFor(pubA), isEmpty);
    // …while B's entry is untouched: A's retry never sends or clears it.
    expect((await store.pendingFor(pubB)).single.listingId, 'b-1');
    expect(hits, 1);
    // A second retry by A sends nothing more.
    await service.retryPending(privA);
    expect(hits, 1);
  });

  // ── N4: original signed event is immutable, latest is separate ───────────

  test('N4: an edit keeps the ORIGINAL signed event as the proof', () async {
    final store = ListingRegistrationStore(SharedPreferencesAsync());
    await store.markPending(
      ownerPubkey: pubA,
      listingId: listing,
      originalEventId: originalEventId,
      originalEvent: originalEvent,
    );
    // The user edits the listing: a new signed event is published and marked
    // as latest, but the original signed event must stay.
    await store.markPending(
      ownerPubkey: pubA,
      listingId: listing,
      originalEventId: editedEventId,
      originalEvent: editedEvent,
      latestEventId: editedEventId,
    );
    final entry = await store.entryFor(pubA, listing);
    expect(entry!.originalEventId, originalEventId);
    expect(entry.originalEvent['id'], originalEventId);
    expect(entry.latestEventId, editedEventId);

    // Retry re-sends the ORIGINAL signed event.
    late Map<String, dynamic> sentEvent;
    final api = apiWith((req) async {
      sentEvent =
          (jsonDecode(req.body) as Map<String, dynamic>)['event'] as Map<String, dynamic>;
      return http.Response(jsonEncode({'created': true}), 200);
    });
    final service = ListingRegistrationService(api, store);
    expect(await service.retryPending(privA), 1);
    expect(sentEvent['id'], originalEventId);
    expect(await store.pendingFor(pubA), isEmpty);
  });

  test('N4: registration sends the signed event as proof', () async {
    late Map<String, dynamic> sentEvent;
    final api = apiWith((req) async {
      sentEvent =
          (jsonDecode(req.body) as Map<String, dynamic>)['event'] as Map<String, dynamic>;
      return http.Response(jsonEncode({'created': true}), 200);
    });
    final store = ListingRegistrationStore(SharedPreferencesAsync());
    final service = ListingRegistrationService(api, store);
    final ok = await service.register(
      privateKey: privA,
      ownerPubkey: pubA,
      listingId: listing,
      originalEventId: originalEventId,
      originalEvent: originalEvent,
      latestEventId: originalEventId,
    );
    expect(ok, isTrue);
    expect(sentEvent['id'], originalEventId);
    expect(sentEvent['kind'], 30019);
    expect(sentEvent['sig'], originalEvent['sig']);
    // nothing pending after a confirmed registration
    expect(await store.pendingFor(pubA), isEmpty);
  });

  // ── retry with the exact same signed event / failure handling ─────────────

  test('failed registration is stored and retried with the same signed event',
      () async {
    final requests = <http.Request>[];
    var fail = true;
    final api = apiWith((req) async {
      requests.add(req);
      if (fail) return http.Response('relay unavailable', 503);
      return http.Response(
        jsonEncode({
          'listing_id': listing,
          'owner_pubkey': pubA,
          'original_event_id': originalEventId,
          'created': true,
        }),
        200,
      );
    });
    final store = ListingRegistrationStore(SharedPreferencesAsync());
    final service = ListingRegistrationService(api, store);

    final first = await service.register(
      privateKey: privA,
      ownerPubkey: pubA,
      listingId: listing,
      originalEventId: originalEventId,
      originalEvent: originalEvent,
    );
    expect(first, isFalse);
    expect((await store.pendingFor(pubA)).single.originalEventId, originalEventId);

    fail = false;
    expect(await service.retryPending(privA), 1);
    expect(await store.pendingFor(pubA), isEmpty);
    final retryEvent = (jsonDecode(requests.last.body) as Map<String, dynamic>)['event']
        as Map<String, dynamic>;
    expect(retryEvent['id'], originalEventId);
    expect(retryEvent['sig'], originalEvent['sig']);
  });

  test('transport failure keeps the entry pending for the next retry',
      () async {
    final api = apiWith((req) async {
      throw Exception('network down');
    });
    final store = ListingRegistrationStore(SharedPreferencesAsync());
    final service = ListingRegistrationService(api, store);

    final ok = await service.register(
      privateKey: privA,
      ownerPubkey: pubA,
      listingId: listing,
      originalEventId: originalEventId,
      originalEvent: originalEvent,
    );
    expect(ok, isFalse);
    expect((await store.pendingFor(pubA)).single.originalEventId, originalEventId);
    expect(await service.retryPending(privA), 0);
    expect((await store.pendingFor(pubA)).single.originalEventId, originalEventId);
  });

  test('concurrent retry requests do not duplicate or lose the entry',
      () async {
    final store = ListingRegistrationStore(SharedPreferencesAsync());
    await store.markPending(
      ownerPubkey: pubA,
      listingId: listing,
      originalEventId: originalEventId,
      originalEvent: originalEvent,
    );
    var hits = 0;
    final api = apiWith((req) async {
      hits++;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return http.Response(jsonEncode({'created': true}), 200);
    });
    final service = ListingRegistrationService(api, store);
    // Two screens (marketplace + promote) trigger a retry at the same time.
    final results = await Future.wait([
      service.retryPending(privA),
      service.retryPending(privA),
    ]);
    expect(results.fold<int>(0, (a, b) => a + b) >= 1, isTrue);
    // The entry is gone afterwards; a later retry sends nothing.
    expect(await store.pendingFor(pubA), isEmpty);
    final before = hits;
    await service.retryPending(privA);
    expect(hits, before);
  });
}
