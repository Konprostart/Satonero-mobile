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
}
