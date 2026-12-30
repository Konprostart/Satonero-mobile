import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_api_client.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';

/// Durable record of listings whose ownership registration with the backend
/// did not complete at publish time.
///
/// Each pending entry stores the listing id -> the **original event id** of
/// the kind-30019 event that was published. Retrying always reuses the exact
/// same pair, so:
///  * the backend verifies the same original event again (same listing_id,
///    same original_event_id),
///  * a retry can never create a duplicate listing or a new identity.
///
/// The entry is removed only after the backend confirms the registration.
/// It survives app restarts because it is stored in shared preferences.
class ListingRegistrationStore {
  static const String _prefix = 'marketplace_pending_ownership:';

  final SharedPreferencesAsync _prefs;

  ListingRegistrationStore(this._prefs);

  /// Mark [listingId] as waiting for ownership registration.
  Future<void> markPending(String listingId, String originalEventId) async {
    if (listingId.isEmpty || originalEventId.isEmpty) return;
    await _prefs.setString('$_prefix$listingId', originalEventId);
  }

  /// Remove a listing from the pending set (registration confirmed).
  Future<void> clear(String listingId) async {
    await _prefs.remove('$_prefix$listingId');
  }

  /// Pending entries: listing id -> original event id.
  Future<Map<String, String>> pending() async {
    final out = <String, String>{};
    final keys = await _prefs.getKeys();
    for (final k in keys) {
      if (!k.startsWith(_prefix)) continue;
      final listingId = k.substring(_prefix.length);
      final eventId = await _prefs.getString(k);
      if (eventId != null && eventId.isNotEmpty) out[listingId] = eventId;
    }
    return out;
  }

  Future<String?> originalEventIdFor(String listingId) =>
      _prefs.getString('$_prefix$listingId');
}

/// Registers listing ownership with the backend and retries pending ones.
class ListingRegistrationService {
  final PromotionApiClient _api;
  final ListingRegistrationStore _store;

  ListingRegistrationService(this._api, this._store);

  /// Registers [listingId] with [originalEventId]. On success the pending
  /// entry is cleared; on failure it is stored for a later retry (never a
  /// new listing id or a new event id). Returns true when confirmed.
  Future<bool> register({
    required String privateKey,
    required String listingId,
    required String originalEventId,
  }) async {
    try {
      await _api.registerListing(
        privateKey: privateKey,
        listingId: listingId,
        originalEventId: originalEventId,
      );
      await _store.clear(listingId);
      return true;
    } catch (e) {
      logger.w('Marketplace: ownership registration failed: $e');
      await _store.markPending(listingId, originalEventId);
      return false;
    }
  }

  /// Tries every pending registration again, with the same listing id and
  /// original event id. Returns how many were confirmed.
  Future<int> retryPending(String privateKey) async {
    if (!_api.isConfigured) return 0;
    var confirmed = 0;
    final pending = await _store.pending();
    for (final entry in pending.entries) {
      try {
        await _api.registerListing(
          privateKey: privateKey,
          listingId: entry.key,
          originalEventId: entry.value,
        );
        await _store.clear(entry.key);
        confirmed++;
      } catch (e) {
        // A 403 means the backend refuses this registration for good (another
        // owner, competing claim, ...): retrying cannot change that, so drop
        // the entry instead of retrying it on every visit. Transport/relay
        // errors stay pending and are tried again next time.
        if (e is PromotionApiException && e.isForbidden) {
          logger.w(
              'Marketplace: ownership retry refused (403) for ${entry.key}');
          await _store.clear(entry.key);
          continue;
        }
        logger.w('Marketplace: ownership retry failed for ${entry.key}: $e');
      }
    }
    return confirmed;
  }
}

final listingRegistrationStoreProvider =
    Provider<ListingRegistrationStore>((ref) {
  return ListingRegistrationStore(ref.watch(sharedPreferencesProvider));
});

final listingRegistrationServiceProvider =
    Provider<ListingRegistrationService>((ref) {
  return ListingRegistrationService(
    ref.watch(promotionApiClientProvider),
    ref.watch(listingRegistrationStoreProvider),
  );
});
