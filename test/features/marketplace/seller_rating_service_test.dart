import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_api_client.dart';
import 'package:satonero_mobile/features/marketplace/services/seller_reputation_service.dart';

/// Phase 4B: backend-authoritative seller rating submission outcomes.
///
/// The backend decides whether a rating is allowed (order completed, rater a
/// participant, one rating per order per participant). The service maps each
/// backend answer to a clear outcome; the client never invents a success or a
/// ratee pubkey.
void main() {
  const priv = '4b0c1d1c9d1f6a2c3e8b7c9a0d1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e';
  const orderId = '9a7e1d3c-1111-4a2b-8c3d-000000000002';

  SellerRatingService serviceWith(http.Client client) =>
      SellerRatingService(
          PromotionApiClient('https://api.example', httpClient: client));

  test('a completed order with the rater a participant records the rating',
      () async {
    late http.Request captured;
    final service = serviceWith(MockClient((req) async {
      captured = req;
      return http.Response(
          '{"rating_id":"r-1","order_id":"$orderId","status":"recorded"}', 200);
    }));

    final outcome = await service.submit(
        privateKey: priv, orderId: orderId, rating: 5);
    expect(outcome, SellerRatingOutcome.recorded);
    expect(captured.url.path, '/marketplace/listings/rate');
    expect(captured.headers['Authorization'], startsWith('Nostr '));

    // Body carries only the order id and the rating — never a ratee pubkey.
    final body = captured.body;
    expect(body.contains('"order_id"'), isTrue);
    expect(body.contains('"rating":5'), isTrue);
    expect(body.contains('pubkey'), isFalse);
  });

  test('403 (not a participant) is reported as notParticipant', () async {
    final service = serviceWith(MockClient(
        (_) async => http.Response('not a participant of this order', 403)));
    expect(
        await service.submit(privateKey: priv, orderId: orderId, rating: 4),
        SellerRatingOutcome.notParticipant);
  });

  test('404 (order not found) is reported as orderNotEligible', () async {
    final service =
        serviceWith(MockClient((_) async => http.Response('order not found', 404)));
    expect(
        await service.submit(privateKey: priv, orderId: orderId, rating: 4),
        SellerRatingOutcome.orderNotEligible);
  });

  test('422 (order not completed yet) is reported as orderNotEligible',
      () async {
    final service = serviceWith(
        MockClient((_) async => http.Response('order is not completed', 422)));
    expect(
        await service.submit(privateKey: priv, orderId: orderId, rating: 4),
        SellerRatingOutcome.orderNotEligible);
  });

  test('409 (this rater already rated this order) is reported as alreadyRated',
      () async {
    final service = serviceWith(
        MockClient((_) async => http.Response('you already rated this order', 409)));
    expect(
        await service.submit(privateKey: priv, orderId: orderId, rating: 4),
        SellerRatingOutcome.alreadyRated);
  });

  test('429 (rate limited) is reported as rateLimited', () async {
    final service =
        serviceWith(MockClient((_) async => http.Response('slow down', 429)));
    expect(
        await service.submit(privateKey: priv, orderId: orderId, rating: 4),
        SellerRatingOutcome.rateLimited);
  });

  test('500 (server error) never becomes a success', () async {
    final service =
        serviceWith(MockClient((_) async => http.Response('boom', 500)));
    expect(
        await service.submit(privateKey: priv, orderId: orderId, rating: 4),
        SellerRatingOutcome.unavailable);
  });

  test('a rating outside 1..5 is refused locally before any request', () async {
    var called = false;
    final service = serviceWith(MockClient((_) async {
      called = true;
      return http.Response('{}', 200);
    }));
    expect(await service.submit(privateKey: priv, orderId: orderId, rating: 0),
        SellerRatingOutcome.invalidRating);
    expect(await service.submit(privateKey: priv, orderId: orderId, rating: 6),
        SellerRatingOutcome.invalidRating);
    expect(called, isFalse);
  });

  test('missing keys or an empty order id is refused locally', () async {
    var called = false;
    final service = serviceWith(MockClient((_) async {
      called = true;
      return http.Response('{}', 200);
    }));
    expect(await service.submit(privateKey: '', orderId: orderId, rating: 5),
        SellerRatingOutcome.noKeys);
    expect(
        await service.submit(privateKey: priv, orderId: '  ', rating: 5),
        SellerRatingOutcome.orderNotEligible);
    expect(called, isFalse);
  });

  test('an unconfigured backend reports unavailable (no fake success)',
      () async {
    final service = SellerRatingService(PromotionApiClient(''));
    expect(
        await service.submit(privateKey: priv, orderId: orderId, rating: 5),
        SellerRatingOutcome.unavailable);
  });
}
