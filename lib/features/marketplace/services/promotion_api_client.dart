import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';

/// Error thrown by [PromotionApiClient] when the backend rejects a request.
///
/// [statusCode] lets the UI tell apart an ownership/policy refusal (403) from
/// a transport or server failure, without exposing the backend's internal
/// message to the user.
class PromotionApiException implements Exception {
  final int statusCode;
  final String message;

  const PromotionApiException(this.statusCode, this.message);

  /// The backend refused the request because the caller is not the registered
  /// owner of the listing (or the listing is not registered at all).
  bool get isForbidden => statusCode == 403;

  @override
  String toString() => 'PromotionApiException($statusCode): $message';
}

/// HTTP client for the operator's Marketplace promotion endpoints
/// (the isolated backend started by `[marketplace_promotions].enabled = true`).
///
/// Every mutating request is authenticated with NIP-98: a signed kind-27235
/// event carrying `u` (request URL), `method` and `expiration` tags, sent as
/// `Authorization: Nostr <base64(event json)>`. The backend verifies the
/// signature and uses the event's pubkey as the seller — the client cannot
/// claim someone else's listing or another price.
class PromotionApiClient {
  final String baseUrl;
  final http.Client _http;

  PromotionApiClient(String baseUrl, {http.Client? httpClient})
      : baseUrl = _canonicalBaseUrl(baseUrl),
        _http = httpClient ?? http.Client();

  /// Normalises the configured base URL the same way the backend's canonical
  /// public URL is built (no trailing slash), so the signed NIP-98 `u` tag
  /// always equals `public_base_url + request path` byte for byte.
  static String _canonicalBaseUrl(String raw) {
    var value = raw.trim();
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  bool get isConfigured => baseUrl.isNotEmpty;

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  /// Signs a NIP-98 header for a request.
  String _authHeader({
    required String method,
    required Uri url,
    required String privateKey,
  }) {
    final expiration = DateTime.now()
            .add(const Duration(minutes: 2))
            .millisecondsSinceEpoch ~/
        1000;
    final event = NostrUtils.createEvent(
      kind: 27235,
      content: '',
      privateKey: privateKey,
      tags: [
        ['u', url.toString()],
        ['method', method],
        ['expiration', expiration.toString()],
      ],
    );
    final encoded = base64Encode(utf8.encode(jsonEncode(event.toMap())));
    return 'Nostr $encoded';
  }

  /// Creates (or reuses) a promotion invoice for [listingId] and [days].
  /// Returns the JSON body with `promotion_id`, `invoice`, `payment_hash`,
  /// `amount_sats`, `duration_days`, `expires_at`.
  Future<Map<String, dynamic>> createInvoice({
    required String privateKey,
    required String listingId,
    required int days,
  }) async {
    final url = _uri('/marketplace/promotions/invoice');
    final response = await _http
        .post(
          url,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': _authHeader(
              method: 'POST',
              url: url,
              privateKey: privateKey,
            ),
          },
          body: jsonEncode({
            'listing_id': listingId,
            'duration_days': days,
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      logger.w('PromotionApi: invoice failed ${response.statusCode}: ${response.body}');
      throw PromotionApiException(
          response.statusCode, 'promotion invoice failed');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  /// Claims a fresh, server-issued listing id bound to the signed-in pubkey.
  ///
  /// The Marketplace server owns the listing identity: a listing id is
  /// registrable only by the pubkey it was issued to. The app calls this
  /// FIRST (NIP-98 authenticated), receives the listing id, signs the
  /// kind-30019 listing event with it, publishes it, and then calls
  /// [registerListing] with the signed event. A listing id the server never
  /// issued can never be registered, and a copy of someone else's id can
  /// never be registered by the copier.
  Future<String> claimListingId({required String privateKey}) async {
    final url = _uri('/marketplace/listings/claim');
    final response = await _http
        .post(
          url,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': _authHeader(
              method: 'POST',
              url: url,
              privateKey: privateKey,
            ),
          },
          body: '{}',
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      logger.w('PromotionApi: listing claim failed ${response.statusCode}: ${response.body}');
      throw PromotionApiException(
          response.statusCode, 'listing claim failed');
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final listingId = (json['listing_id'] ?? '').toString();
    if (listingId.isEmpty) {
      throw PromotionApiException(500, 'listing claim returned no listing id');
    }
    return listingId;
  }

  /// Registers ownership of a listing that was ALREADY published on Nostr
  /// without any Marketplace API involvement (the ordinary, Nostr-native
  /// listing: local UUIDv4 id, signed kind-30019 event, relay publish).
  ///
  /// This is the "lazy" path used by the Promote flow: the owner publishes
  /// first (free, no server), and only when buying a promotion proves
  /// ownership here by presenting the SIGNED event they already published.
  ///
  /// [event] is the serialized signed kind-30019 event (`id`, `pubkey`,
  /// `created_at`, `kind`, `tags`, `content`, `sig`) — the ownership proof.
  /// The backend verifies the event cryptographically (signature + id, kind
  /// 30019, d-tag, content.listingId, author == the NIP-98 pubkey) and
  /// records `listing_ownership` once. No server-issued claim is required.
  ///
  /// Idempotent for the same owner (a repeat returns 200 with `created:
  /// false`); a different owner presenting the same listing id gets 403.
  /// Throws [PromotionApiException] on any non-200 response.
  Future<Map<String, dynamic>> claimExistingListing({
    required String privateKey,
    required Map<String, dynamic> event,
  }) async {
    final url = _uri('/marketplace/listings/claim-existing');
    final response = await _http
        .post(
          url,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': _authHeader(
              method: 'POST',
              url: url,
              privateKey: privateKey,
            ),
          },
          body: jsonEncode({'event': event}),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      logger.w('PromotionApi: claim-existing failed '
          '${response.statusCode}: ${response.body}');
      throw PromotionApiException(
          response.statusCode, 'claim existing listing failed');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  /// Registers the ownership of a listing on the backend registry by
  /// presenting the SIGNED kind-30019 listing event.
  ///
  /// [event] is the serialized signed Nostr event (id, pubkey, created_at,
  /// kind, tags, content, sig) - the ownership proof. The backend (NIP-98
  /// authenticated as the owner) verifies the event cryptographically
  /// (signature + id, kind 30019, d-tag, listingId, author == the NIP-98
  /// pubkey), checks the listing id was claimed by this pubkey
  /// (`claimListingId`) and records `listing_ownership` once. Ownership is
  /// create-once: a repeat by the same owner is idempotent; another owner is
  /// refused with 403. The relay is never consulted.
  Future<Map<String, dynamic>> registerListing({
    required String privateKey,
    required Map<String, dynamic> event,
  }) async {
    final url = _uri('/marketplace/listings/register');
    final response = await _http
        .post(
          url,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': _authHeader(
              method: 'POST',
              url: url,
              privateKey: privateKey,
            ),
          },
          body: jsonEncode({'event': event}),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      logger.w('PromotionApi: listing registration failed '
          '${response.statusCode}: ${response.body}');
      throw PromotionApiException(
          response.statusCode, 'listing registration failed');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  /// Reports a Marketplace listing to the operator's moderation queue.
  ///
  /// NIP-98 authenticated: the backend identifies the reporter by the signed
  /// event's pubkey, so the client cannot claim to be someone else and the
  /// reporter's key never appears in the request body. The backend answers
  /// 200 `{ "report_id": "...", "status": "recorded" }` when the report was
  /// stored, 409 when this pubkey already reported this listing, and 429 when
  /// rate limited.
  ///
  /// The body carries only the listing id, the reason category and the
  /// optional explanation — never the reporter's identity.
  Future<Map<String, dynamic>> submitReport({
    required String privateKey,
    required String listingId,
    required String reason,
    String explanation = '',
  }) async {
    final url = _uri('/marketplace/listings/report');
    final response = await _http
        .post(
          url,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': _authHeader(
              method: 'POST',
              url: url,
              privateKey: privateKey,
            ),
          },
          body: jsonEncode({
            'listing_id': listingId,
            'reason': reason,
            if (explanation.isNotEmpty) 'explanation': explanation,
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      logger.w('PromotionApi: listing report failed '
          '${response.statusCode}: ${response.body}');
      throw PromotionApiException(
          response.statusCode, 'listing report failed');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  /// Public read of a seller's global, backend-verified reputation.
  ///
  /// No authentication: the aggregate is public (average, count, distribution)
  /// and never includes a rater's identity or an order id. Returns null when
  /// the backend is unreachable or the payload cannot be read — the caller
  /// shows "no verified ratings" rather than inventing a score.
  Future<Map<String, dynamic>?> fetchSellerReputation(String pubkey) async {
    if (!isConfigured || pubkey.trim().isEmpty) return null;
    try {
      final response = await _http
          .get(_uri('/marketplace/reputation/${Uri.encodeComponent(pubkey.trim())}'))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final json = jsonDecode(response.body);
      return json is Map<String, dynamic> ? json : null;
    } catch (e) {
      logger.w('PromotionApi: reputation fetch failed: $e');
      return null;
    }
  }

  /// Submits a rating anchored to a completed Satonero Order.
  ///
  /// NIP-98 authenticated: the backend identifies the rater by the signed
  /// event's pubkey and independently verifies the order exists, is completed
  /// and that the rater is a participant — the body carries only the order id
  /// and the 1..5 rating, never a pubkey.
  ///
  /// The backend answers 200 `{rating_id, order_id, status: "recorded"}`,
  /// 409 when this rater already rated this order, 422 when the order is not
  /// completed yet, 403 when the caller is not a participant, and 404 when
  /// the order does not exist.
  Future<Map<String, dynamic>> submitSellerRating({
    required String privateKey,
    required String orderId,
    required int rating,
  }) async {
    final url = _uri('/marketplace/listings/rate');
    final response = await _http
        .post(
          url,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': _authHeader(
              method: 'POST',
              url: url,
              privateKey: privateKey,
            ),
          },
          body: jsonEncode({
            'order_id': orderId,
            'rating': rating,
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      logger.w('PromotionApi: seller rating failed '
          '${response.statusCode}: ${response.body}');
      throw PromotionApiException(
          response.statusCode, 'seller rating failed');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  /// Fetches status of a promotion (pending / active / expired / cancelled).
  Future<Map<String, dynamic>?> fetchStatus(String promotionId) async {
    try {
      final response = await _http
          .get(_uri('/marketplace/promotions/status/$promotionId'))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      return jsonDecode(response.body) as Map<String, dynamic>;
    } catch (e) {
      logger.w('PromotionApi: status failed: $e');
      return null;
    }
  }

  /// Package prices as configured by the backend (`days`, `price_sats`).
  Future<List<Map<String, dynamic>>> fetchPackages() async {
    try {
      final response = await _http
          .get(_uri('/marketplace/promotions/packages'))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return const [];
      final list = jsonDecode(response.body);
      if (list is List) {
        return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }
}

final promotionApiClientProvider = Provider<PromotionApiClient>((ref) {
  return PromotionApiClient(Config.promotionsApiUrl);
});
