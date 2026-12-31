import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_api_client.dart';

/// Promotion API client: NIP-98 auth header and backend response parsing.
void main() {
  const priv = '4b0c1d1c9d1f6a2c3e8b7c9a0d1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e';

  test('createInvoice sends a NIP-98 header and parses the response', () async {
    late http.Request captured;
    final client = PromotionApiClient('https://api.example', httpClient: MockClient((req) async {
      captured = req;
      return http.Response(
        jsonEncode({
          'promotion_id': 'p-1',
          'invoice': 'lnbc1000n1...',
          'payment_hash': 'ab' * 32,
          'amount_sats': 1000,
          'duration_days': 7,
          'expires_at': 1700000000,
        }),
        200,
      );
    }));

    final json = await client.createInvoice(
      privateKey: priv,
      listingId: 'l-1',
      days: 7,
    );

    expect(json['promotion_id'], 'p-1');
    expect(json['invoice'], 'lnbc1000n1...');
    expect(captured.url.path, '/marketplace/promotions/invoice');
    expect(captured.headers['Authorization'], startsWith('Nostr '));
    final decoded = jsonDecode(utf8.decode(base64Decode(
        captured.headers['Authorization']!.substring('Nostr '.length)))) as Map<String, dynamic>;
    expect(decoded['kind'], 27235);
    final tags = (decoded['tags'] as List).cast<List>();
    expect(tags.any((t) => t[0] == 'u' && t[1] == 'https://api.example/marketplace/promotions/invoice'), isTrue);
    expect(tags.any((t) => t[0] == 'method' && t[1] == 'POST'), isTrue);
    expect(tags.any((t) => t[0] == 'expiration'), isTrue);
    expect(jsonEncode(decoded['content']), jsonEncode(''));
  });

  test('non-200 createInvoice throws', () async {
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((_) async => http.Response('bad', 400)));
    expect(
      () => client.createInvoice(privateKey: priv, listingId: 'l-1', days: 1),
      throwsException,
    );
  });

  test('fetchStatus returns null on error and parses on 200', () async {
    final client = PromotionApiClient('https://api.example', httpClient: MockClient((req) async {
      if (req.url.path.endsWith('/status/p-1')) {
        return http.Response(jsonEncode({'promotion_id': 'p-1', 'status': 'active'}), 200);
      }
      return http.Response('nope', 404);
    }));
    final ok = await client.fetchStatus('p-1');
    expect(ok?['status'], 'active');
    expect(await client.fetchStatus('missing'), isNull);
  });

  test('isConfigured is false for an empty base URL', () {
    expect(PromotionApiClient('').isConfigured, isFalse);
    expect(PromotionApiClient('https://api.example').isConfigured, isTrue);
  });

  test('fetchPackages returns the backend-provided prices', () async {
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      expect(req.url.path, '/marketplace/promotions/packages');
      return http.Response(
        jsonEncode([
          {'days': 1, 'price_sats': 2000},
          {'days': 7, 'price_sats': 10000},
          {'days': 30, 'price_sats': 30000},
        ]),
        200,
      );
    }));
    final list = await client.fetchPackages();
    expect(list.length, 3);
    expect(list.map((e) => e['days']).toList(), [1, 7, 30]);
    expect(list.map((e) => e['price_sats']).toList(), [2000, 10000, 30000]);
  });

  test('registerListing sends the signed listing event with NIP-98 auth',
      () async {
    late http.Request captured;
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      captured = req;
      return http.Response(
        jsonEncode({
          'listing_id': 'l-1',
          'owner_pubkey': 'ab' * 32,
          'original_event_id': 'cd' * 32,
          'registered_at': 1700000000,
          'created': true,
        }),
        200,
      );
    }));
    final signedEvent = {
      'id': 'cd' * 32,
      'pubkey': 'ab' * 32,
      'created_at': 1700000000,
      'kind': 30019,
      'tags': [
        ['d', 'satonero-marketplace:l-1'],
      ],
      'content': '{"type":"satonero_marketplace_listing","listingId":"l-1"}',
      'sig': 'aa' * 64,
    };

    final json = await client.registerListing(
      privateKey: priv,
      event: signedEvent,
    );

    expect(json['created'], isTrue);
    expect(captured.url.path, '/marketplace/listings/register');
    expect(captured.method, 'POST');
    expect(captured.headers['Authorization'], startsWith('Nostr '));
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    // The body carries the SIGNED event — the ownership proof — not a bare id.
    expect(body.keys.toSet(), {'event'});
    final sentEvent = body['event'] as Map<String, dynamic>;
    expect(sentEvent['id'], 'cd' * 32);
    expect(sentEvent['kind'], 30019);
    expect(sentEvent['sig'], 'aa' * 64);
    // The client never claims an owner pubkey: NIP-98 auth is the identity.
    expect(body.containsKey('owner_pubkey'), isFalse);
    final decoded = jsonDecode(utf8.decode(base64Decode(
        captured.headers['Authorization']!.substring('Nostr '.length)))) as Map<String, dynamic>;
    expect(decoded['kind'], 27235);
    final tags = (decoded['tags'] as List).cast<List>();
    expect(
        tags.any((t) =>
            t[0] == 'u' && t[1] == 'https://api.example/marketplace/listings/register'),
        isTrue);
    expect(tags.any((t) => t[0] == 'method' && t[1] == 'POST'), isTrue);
  });

  test('registerListing throws when the backend refuses registration', () async {
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      return http.Response('listing is already owned by another pubkey', 403);
    }));
    await expectLater(
      client.registerListing(
          privateKey: priv, event: {'id': 'cd' * 32, 'kind': 30019}),
      throwsA(isA<Exception>()),
    );
  });

  test('claimExistingListing sends the signed event with NIP-98 auth', () async {
    late http.Request captured;
    final client = PromotionApiClient('https://api.example', httpClient: MockClient((req) async {
      captured = req;
      return http.Response(
        jsonEncode({
          'listing_id': 'l-1',
          'owner_pubkey': 'aa' * 32,
          'original_event_id': 'bb' * 32,
          'registered_at': 1700000000,
          'created': true,
        }),
        200,
      );
    }));

    final event = {
      'id': 'bb' * 32,
      'pubkey': 'aa' * 32,
      'created_at': 1700000000,
      'kind': 30019,
      'tags': [
        ['d', 'satonero-marketplace:l-1'],
      ],
      'content': '{}',
      'sig': 'cc' * 64,
    };

    final json = await client.claimExistingListing(
      privateKey: priv,
      event: event,
    );

    expect(json['listing_id'], 'l-1');
    expect(json['created'], true);
    expect(captured.url.path, '/marketplace/listings/claim-existing');
    // The body carries ONLY the signed event: never an owner/seller pubkey.
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body.keys, contains('event'));
    expect(body.containsKey('owner_pubkey'), isFalse);
    expect(body.containsKey('seller_pubkey'), isFalse);
    expect(body.keys.length, 1);
    // NIP-98 auth header, signed for the exact URL.
    expect(captured.headers['Authorization'], startsWith('Nostr '));
    final decoded = jsonDecode(utf8.decode(base64Decode(
        captured.headers['Authorization']!.substring('Nostr '.length)))) as Map<String, dynamic>;
    expect(decoded['kind'], 27235);
    final tags = (decoded['tags'] as List).cast<List>();
    expect(tags.any((t) =>
        t[0] == 'u' && t[1] == 'https://api.example/marketplace/listings/claim-existing'), isTrue);
    expect(tags.any((t) => t[0] == 'method' && t[1] == 'POST'), isTrue);
  });

  test('claimExistingListing throws when another owner already holds the listing', () async {
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((_) async => http.Response('already owned', 403)));
    await expectLater(
      client.claimExistingListing(
        privateKey: priv,
        event: {'id': 'x', 'kind': 30019},
      ),
      throwsA(isA<PromotionApiException>().having((e) => e.statusCode, 'statusCode', 403)),
    );
  });

  test('claimListingId gets a server-issued listing id with NIP-98 auth',
      () async {
    late http.Request captured;
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      captured = req;
      return http.Response(
        jsonEncode({
          'listing_id': '9a7e1d3c-1111-4a2b-8c3d-000000000001',
          'owner_pubkey': 'ab' * 32,
          'claimed_at': 1700000000,
        }),
        200,
      );
    }));
    final listingId = await client.claimListingId(privateKey: priv);
    expect(listingId, '9a7e1d3c-1111-4a2b-8c3d-000000000001');
    expect(captured.url.path, '/marketplace/listings/claim');
    expect(captured.method, 'POST');
    expect(captured.headers['Authorization'], startsWith('Nostr '));
    final decoded = jsonDecode(utf8.decode(base64Decode(
        captured.headers['Authorization']!.substring('Nostr '.length)))) as Map<String, dynamic>;
    expect(decoded['kind'], 27235);
    final tags = (decoded['tags'] as List).cast<List>();
    expect(
        tags.any((t) =>
            t[0] == 'u' && t[1] == 'https://api.example/marketplace/listings/claim'),
        isTrue);
    expect(tags.any((t) => t[0] == 'method' && t[1] == 'POST'), isTrue);
  });

  test('claimListingId throws when the backend refuses or returns no id',
      () async {
    final refused = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async => http.Response('nope', 429)));
    await expectLater(refused.claimListingId(privateKey: priv),
        throwsA(isA<PromotionApiException>()));
    final empty = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async => http.Response('{}', 200)));
    await expectLater(
        empty.claimListingId(privateKey: priv), throwsA(isA<Exception>()));
  });

  test('trailing slash in the base URL is normalised for signing', () async {
    late http.Request captured;
    final client = PromotionApiClient('https://api.example///',
        httpClient: MockClient((req) async {
      captured = req;
      return http.Response(
        jsonEncode({
          'promotion_id': 'p-2',
          'invoice': 'lnbc...',
          'payment_hash': 'h',
          'amount_sats': 2000,
          'duration_days': 1,
        }),
        200,
      );
    }));
    await client.createInvoice(privateKey: priv, listingId: 'l-1', days: 1);
    expect(captured.url.toString(),
        'https://api.example/marketplace/promotions/invoice');
    final decoded = jsonDecode(utf8.decode(base64Decode(
        captured.headers['Authorization']!.substring('Nostr '.length)))) as Map<String, dynamic>;
    final tags = (decoded['tags'] as List).cast<List>();
    expect(
        tags.any((t) =>
            t[0] == 'u' &&
            t[1] == 'https://api.example/marketplace/promotions/invoice'),
        isTrue);
  });

  test('createInvoice surfaces a 403 as a typed PromotionApiException', () async {
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      return http.Response(
          'authenticated user is not the registered owner of this listing', 403);
    }));
    try {
      await client.createInvoice(privateKey: priv, listingId: 'l-1', days: 1);
      fail('expected PromotionApiException');
    } catch (e) {
      expect(e, isA<PromotionApiException>());
      final ex = e as PromotionApiException;
      expect(ex.statusCode, 403);
      expect(ex.isForbidden, isTrue);
      // The backend's internal message is not leaked into the exception text
      // the UI would show.
      expect(ex.toString().contains('authenticated user'), isFalse);
    }
  });

  test('createInvoice keeps non-403 failures distinguishable', () async {
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      return http.Response('bad request', 400);
    }));
    try {
      await client.createInvoice(privateKey: priv, listingId: 'l-1', days: 1);
      fail('expected PromotionApiException');
    } catch (e) {
      expect(e, isA<PromotionApiException>());
      expect((e as PromotionApiException).isForbidden, isFalse);
    }
  });

  // ── Phase 4A: Report Listing ────────────────────────────────────────────

  test('submitReport sends a NIP-98 header and only the listing data', () async {
    late http.Request captured;
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      captured = req;
      return http.Response(
          jsonEncode({'report_id': 'r-1', 'status': 'recorded'}), 200);
    }));

    final json = await client.submitReport(
      privateKey: priv,
      listingId: 'l-1',
      reason: 'scam_fraud',
      explanation: 'asks to pay outside the app',
    );

    expect(json['report_id'], 'r-1');
    expect(json['status'], 'recorded');
    expect(captured.url.path, '/marketplace/listings/report');
    expect(captured.method, 'POST');
    expect(captured.headers['Authorization'], startsWith('Nostr '));

    final decoded = jsonDecode(utf8.decode(base64Decode(
        captured.headers['Authorization']!.substring('Nostr '.length))))
        as Map<String, dynamic>;
    expect(decoded['kind'], 27235);
    final tags = (decoded['tags'] as List).cast<List>();
    expect(
        tags.any((t) =>
            t[0] == 'u' &&
            t[1] == 'https://api.example/marketplace/listings/report'),
        isTrue);
    expect(tags.any((t) => t[0] == 'method' && t[1] == 'POST'), isTrue);

    // Body carries only the listing id, reason and explanation — the reporter's
    // pubkey is identified by the NIP-98 signature, never a body field.
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['listing_id'], 'l-1');
    expect(body['reason'], 'scam_fraud');
    expect(body['explanation'], 'asks to pay outside the app');
    expect(body.containsKey('pubkey'), isFalse);
    expect(body.containsKey('reporter'), isFalse);
    expect(body.containsKey('reporter_pubkey'), isFalse);
  });

  test('submitReport omits an empty explanation', () async {
    late http.Request captured;
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      captured = req;
      return http.Response(
          jsonEncode({'report_id': 'r-2', 'status': 'recorded'}), 200);
    }));

    await client.submitReport(
        privateKey: priv, listingId: 'l-1', reason: 'spam');

    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body.containsKey('explanation'), isFalse);
  });

  test('submitReport surfaces 409 duplicate and 429 rate limit as typed errors',
      () async {
    final dup = PromotionApiClient('https://api.example',
        httpClient: MockClient((_) async => http.Response('duplicate', 409)));
    try {
      await dup.submitReport(
          privateKey: priv, listingId: 'l-1', reason: 'spam');
      fail('expected PromotionApiException');
    } catch (e) {
      expect(e, isA<PromotionApiException>());
      expect((e as PromotionApiException).statusCode, 409);
    }

    final limited = PromotionApiClient('https://api.example',
        httpClient: MockClient((_) async => http.Response('slow down', 429)));
    try {
      await limited.submitReport(
          privateKey: priv, listingId: 'l-1', reason: 'spam');
      fail('expected PromotionApiException');
    } catch (e) {
      expect(e, isA<PromotionApiException>());
      expect((e as PromotionApiException).statusCode, 429);
    }
  });

  test('submitReport never reports success on a backend failure', () async {
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((_) async => http.Response('boom', 500)));
    expect(
      () => client.submitReport(
          privateKey: priv, listingId: 'l-1', reason: 'other'),
      throwsException,
    );
  });

  // ── Phase 4B: global seller reputation ─────────────────────────────────

  test('fetchSellerReputation reads the public aggregate without auth',
      () async {
    late http.Request captured;
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      captured = req;
      return http.Response(
          jsonEncode({
            'pubkey': 'a' * 64,
            'count': 3,
            'average': 4.666,
            'distribution': [0, 0, 0, 1, 2],
          }),
          200);
    }));

    final json = await client.fetchSellerReputation('a' * 64);
    expect(json, isNotNull);
    expect(json!['count'], 3);
    expect(json['distribution'], [0, 0, 0, 1, 2]);
    expect(captured.url.path, '/marketplace/reputation/${'a' * 64}');
    // Public read: no Authorization header, no reporter identity.
    expect(captured.headers.containsKey('Authorization'), isFalse);
  });

  test('fetchSellerReputation returns null on backend failure/unconfigured',
      () async {
    final failing = PromotionApiClient('https://api.example',
        httpClient: MockClient((_) async => http.Response('nope', 500)));
    expect(await failing.fetchSellerReputation('a' * 64), isNull);

    final unconfigured = PromotionApiClient('');
    expect(await unconfigured.fetchSellerReputation('a' * 64), isNull);
  });

  test('submitSellerRating sends NIP-98 auth and only order id + rating',
      () async {
    late http.Request captured;
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      captured = req;
      return http.Response(
          jsonEncode({
            'rating_id': 'r-1',
            'order_id': 'ord-1',
            'status': 'recorded',
          }),
          200);
    }));

    final json = await client.submitSellerRating(
        privateKey: priv, orderId: 'ord-1', rating: 5);
    expect(json['status'], 'recorded');
    expect(captured.url.path, '/marketplace/listings/rate');
    expect(captured.headers['Authorization'], startsWith('Nostr '));

    final decoded = jsonDecode(utf8.decode(base64Decode(
        captured.headers['Authorization']!.substring('Nostr '.length))))
        as Map<String, dynamic>;
    final tags = (decoded['tags'] as List).cast<List>();
    expect(
        tags.any((t) =>
            t[0] == 'u' &&
            t[1] == 'https://api.example/marketplace/listings/rate'),
        isTrue);

    // Never sends a ratee pubkey: the backend derives the counterparty.
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['order_id'], 'ord-1');
    expect(body['rating'], 5);
    expect(body.containsKey('pubkey'), isFalse);
    expect(body.containsKey('ratee'), isFalse);
  });

  test('submitSellerRating surfaces 403/404/409/422/429 as typed errors', () async {
    for (final code in [403, 404, 409, 422, 429]) {
      final client = PromotionApiClient('https://api.example',
          httpClient: MockClient((_) async => http.Response('no', code)));
      try {
        await client.submitSellerRating(
            privateKey: priv, orderId: 'ord-1', rating: 5);
        fail('expected PromotionApiException for $code');
      } catch (e) {
        expect(e, isA<PromotionApiException>());
        expect((e as PromotionApiException).statusCode, code);
      }
    }
  });
}
