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
    const signedEvent = {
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

  test('registerListing surfaces a 409 as a non-forbidden PromotionApiException',
      () async {
    final client = PromotionApiClient('https://api.example',
        httpClient: MockClient((req) async {
      return http.Response('controlled verification required', 409);
    }));
    try {
      await client.registerListing(
          privateKey: priv, event: {'id': 'cd' * 32, 'kind': 30019});
      fail('expected PromotionApiException');
    } catch (e) {
      expect(e, isA<PromotionApiException>());
      expect((e as PromotionApiException).statusCode, 409);
      expect(e.isForbidden, isFalse);
    }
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
}
