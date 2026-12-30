import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/features/marketplace/models/seller_reputation.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_api_client.dart';

/// Public, backend-verified reputation of one seller (keyed by identity
/// pubkey). The aggregate is read from the Marketplace backend; when the
/// backend is unavailable or the seller has no verified ratings, a zeroed
/// [SellerReputation] is returned so the UI shows "no verified ratings"
/// rather than inventing a score.
final sellerReputationProvider =
    FutureProvider.family<SellerReputation, String>((ref, pubkey) async {
  final api = ref.watch(promotionApiClientProvider);
  final json = await api.fetchSellerReputation(pubkey);
  if (json == null) return SellerReputation.empty(pubkey);
  return SellerReputation.fromJson(json);
});

/// What happened when a buyer tried to rate a seller.
enum SellerRatingOutcome {
  /// The backend verified the order and stored the rating.
  recorded,

  /// This rater already rated this order (backend 409).
  alreadyRated,

  /// The order is not completed (backend 422) or does not exist (404).
  orderNotEligible,

  /// The caller is not a participant of the order (backend 403).
  notParticipant,

  /// Rate limited (backend 429).
  rateLimited,

  /// The caller's own keys are not ready locally.
  noKeys,

  /// The rating is outside 1..5.
  invalidRating,

  /// The backend is not configured / unreachable or failed.
  unavailable,
}

/// A verified rating submission anchored to a completed Satonero Order.
///
/// The backend, not this client, decides whether the rater may rate: it checks
/// the order exists and is completed and that the rater participated. This
/// wrapper only validates the obvious local inputs (1..5 rating, non-empty
/// order id) and maps the backend's answer to a clear outcome for the UI.
class SellerRatingService {
  final PromotionApiClient _api;

  SellerRatingService(this._api);

  Future<SellerRatingOutcome> submit({
    required String privateKey,
    required String orderId,
    required int rating,
  }) async {
    if (privateKey.isEmpty) return SellerRatingOutcome.noKeys;
    if (validSellerRating(rating) == null) {
      return SellerRatingOutcome.invalidRating;
    }
    final id = orderId.trim();
    if (id.isEmpty) return SellerRatingOutcome.orderNotEligible;
    if (!_api.isConfigured) return SellerRatingOutcome.unavailable;

    try {
      await _api.submitSellerRating(
        privateKey: privateKey,
        orderId: id,
        rating: rating,
      );
      return SellerRatingOutcome.recorded;
    } on PromotionApiException catch (e) {
      switch (e.statusCode) {
        case 403:
          return SellerRatingOutcome.notParticipant;
        case 404:
        case 422:
          // 422 = the order exists and the caller is a participant, but it is
          // not completed yet. 404 = no such order. Both mean "cannot rate".
          return SellerRatingOutcome.orderNotEligible;
        case 409:
          // 409 = this rater already rated this order (one per order/rater).
          return SellerRatingOutcome.alreadyRated;
        case 429:
          return SellerRatingOutcome.rateLimited;
        default:
          return SellerRatingOutcome.unavailable;
      }
    } catch (_) {
      return SellerRatingOutcome.unavailable;
    }
  }
}

final sellerRatingServiceProvider = Provider<SellerRatingService>((ref) {
  return SellerRatingService(ref.watch(promotionApiClientProvider));
});
