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

  /// Registers the ownership of [listingId] on the backend registry.
  ///
  /// [originalEventId] is the immutable ownership PROOF: the event id of the
  /// listing event published when the listing was created (or, for a legacy
  /// listing, its original event). [latestEventId] is optional and carries
  /// the event id of the most recent legitimate version (after an edit); it
  /// is recorded as the listing's latest verified version and never replaces
  /// the proof. The backend (NIP-98 authenticated as the owner) fetches those
  /// exact events, verifies signature/kind/d-tag/listingId/author and stores
  /// the ownership permanently. Ownership is create-once: a repeat by the same
  /// owner is idempotent; another owner is refused with 403.
  Future<Map<String, dynamic>> registerListing({
    required String privateKey,
    required String listingId,
    required String originalEventId,
    String? latestEventId,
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
          body: jsonEncode({
            'listing_id': listingId,
            'original_event_id': originalEventId,
            if (latestEventId != null && latestEventId.isNotEmpty)
              'latest_event_id': latestEventId,
          }),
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
