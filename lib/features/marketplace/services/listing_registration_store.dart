import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_api_client.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';

/// A listing whose ownership registration with the backend did not complete
/// at publish time.
///
/// Each pending entry is ALWAYS scoped to the owner pubkey that created it,
/// and it carries two distinct event ids:
///  * [originalEventId] — the ownership PROOF: the event id of the listing
///    event that was first published. It is immutable for the lifetime of
///    the entry and is what registration/retry sends to the backend.
///  * [latestEventId] — the event id of the most recent legitimate version
///    (after an edit). It is informational and never replaces the proof.
///
/// Retrying always reuses the exact same `listingId` + `originalEventId`
/// pair and is signed with the owner's own key, so:
///  * the backend verifies the same original event again,
///  * a retry can never create a duplicate listing or a new identity,
///  * a pending entry of user A is never touched by user B.
///
/// Entries survive app restarts (shared preferences) and are removed only
/// after the backend confirms the registration (or the backend permanently
/// refuses it for the signed-in owner).
class PendingListingRegistration {
  final String ownerPubkey;
  final String listingId;
  final String originalEventId;
  final String? latestEventId;

  const PendingListingRegistration({
    required this.ownerPubkey,
    required this.listingId,
    required this.originalEventId,
    this.latestEventId,
  });

  Map<String, dynamic> toJson() => {
        'owner_pubkey': ownerPubkey,
        'listing_id': listingId,
        'original_event_id': originalEventId,
        if (latestEventId != null) 'latest_event_id': latestEventId,
      };

  static PendingListingRegistration? fromJson(String raw) {
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final owner = (m['owner_pubkey'] ?? '').toString();
      final listing = (m['listing_id'] ?? '').toString();
      final original = (m['original_event_id'] ?? '').toString();
      final latest = m['latest_event_id']?.toString();
      if (owner.isEmpty || listing.isEmpty || original.isEmpty) return null;
      return PendingListingRegistration(
        ownerPubkey: owner,
        listingId: listing,
        originalEventId: original,
        latestEventId: latest == null || latest.isEmpty ? null : latest,
      );
    } catch (_) {
      return null;
    }
  }
}

class ListingRegistrationStore {
  static const String _prefix = 'marketplace_pending_ownership:';

  final SharedPreferencesAsync _prefs;

  ListingRegistrationStore(this._prefs);

  /// Storage key for one (owner, listing) pair. The owner pubkey is part of
  /// the key, so one user's pending entry can never collide with another's.
  String _key(String ownerPubkey, String listingId) =>
      '$_prefix${ownerPubkey.toLowerCase()}:$listingId';

  /// Marks [listingId] (owned by [ownerPubkey]) as waiting for registration.
  ///
  /// The first call pins the **original event id**; a later call for the same
  /// (owner, listing) — e.g. after an edit — never overwrites it, it only
  /// updates [latestEventId]. A different owner cannot touch this entry.
  Future<void> markPending({
    required String ownerPubkey,
    required String listingId,
    required String originalEventId,
    String? latestEventId,
  }) async {
    if (ownerPubkey.isEmpty || listingId.isEmpty || originalEventId.isEmpty) {
      return;
    }
    final key = _key(ownerPubkey, listingId);
    final existing = await _read(key);
    final pinnedOriginal = existing?.originalEventId ?? originalEventId;
    final entry = PendingListingRegistration(
      ownerPubkey: ownerPubkey.toLowerCase(),
      listingId: listingId,
      originalEventId: pinnedOriginal,
      latestEventId: latestEventId ?? existing?.latestEventId,
    );
    await _prefs.setString(key, jsonEncode(entry.toJson()));
  }

  /// Removes the pending entry for (owner, listing). Nothing is removed when
  /// the entry belongs to another owner: the key includes the owner pubkey so
  /// this call can only ever address the given owner's own entry.
  Future<void> clear(String ownerPubkey, String listingId) async {
    await _prefs.remove(_key(ownerPubkey, listingId));
  }

  Future<PendingListingRegistration?> _read(String key) async {
    final raw = await _prefs.getString(key);
    if (raw == null) return null;
    return PendingListingRegistration.fromJson(raw);
  }

  /// Pending entries for [ownerPubkey] only (never another user's).
  Future<List<PendingListingRegistration>> pendingFor(String ownerPubkey) async {
    final owner = ownerPubkey.toLowerCase();
    final prefix = '$_prefix$owner:';
    final out = <PendingListingRegistration>[];
    final keys = await _prefs.getKeys();
    for (final k in keys) {
      if (!k.startsWith(prefix)) continue;
      final raw = await _prefs.getString(k);
      if (raw == null) continue;
      final e = PendingListingRegistration.fromJson(raw);
      if (e != null && e.ownerPubkey.toLowerCase() == owner) out.add(e);
    }
    return out;
  }

  /// All pending entries (every owner). Used only for diagnostics.
  Future<List<PendingListingRegistration>> allPending() async {
    final out = <PendingListingRegistration>[];
    final keys = await _prefs.getKeys();
    for (final k in keys) {
      if (!k.startsWith(_prefix)) continue;
      final raw = await _prefs.getString(k);
      if (raw == null) continue;
      final e = PendingListingRegistration.fromJson(raw);
      if (e != null) out.add(e);
    }
    return out;
  }

  /// Pending entry for one listing owned by [ownerPubkey].
  Future<PendingListingRegistration?> entryFor(
      String ownerPubkey, String listingId) {
    return _read(_key(ownerPubkey, listingId));
  }
}

/// Registers listing ownership with the backend and retries pending ones.
class ListingRegistrationService {
  final PromotionApiClient _api;
  final ListingRegistrationStore _store;

  ListingRegistrationService(this._api, this._store);

  /// Registers [listingId] with the ownership PROOF [originalEventId] and the
  /// optional current version [latestEventId].
  ///
  /// On success the pending entry is cleared; on failure it is stored for a
  /// later retry with the SAME original event id (never a new listing id or
  /// a new proof). Returns true when confirmed.
  Future<bool> register({
    required String privateKey,
    required String ownerPubkey,
    required String listingId,
    required String originalEventId,
    String? latestEventId,
  }) async {
    try {
      await _api.registerListing(
        privateKey: privateKey,
        listingId: listingId,
        originalEventId: originalEventId,
        latestEventId: latestEventId,
      );
      await _store.clear(ownerPubkey, listingId);
      return true;
    } catch (e) {
      logger.w('Marketplace: ownership registration failed: $e');
      await _store.markPending(
        ownerPubkey: ownerPubkey,
        listingId: listingId,
        originalEventId: originalEventId,
        latestEventId: latestEventId,
      );
      return false;
    }
  }

  /// Tries every pending registration of the signed-in [privateKey] again.
  ///
  /// Only entries whose owner equals the pubkey derived from [privateKey]
  /// are processed: a different signed-in user can never send, change or
  /// delete another user's pending registration. Each retry sends the SAME
  /// listing id + original event id stored in the entry.
  Future<int> retryPending(String privateKey) async {
    if (!_api.isConfigured) return 0;
    final String ownerPubkey;
    try {
      ownerPubkey = NostrUtils.derivePublicKey(privateKey).toLowerCase();
    } catch (e) {
      logger.w('Marketplace: cannot derive pubkey for retry: $e');
      return 0;
    }
    var confirmed = 0;
    final pending = await _store.pendingFor(ownerPubkey);
    for (final entry in pending) {
      try {
        await _api.registerListing(
          privateKey: privateKey,
          listingId: entry.listingId,
          originalEventId: entry.originalEventId,
          latestEventId: entry.latestEventId,
        );
        await _store.clear(ownerPubkey, entry.listingId);
        confirmed++;
      } catch (e) {
        // Only an entry that belongs to the signed-in owner (guaranteed by
        // `pendingFor`) may be dropped on a permanent refusal (403). A
        // transport/relay error stays pending for the next attempt.
        if (e is PromotionApiException && e.isForbidden) {
          logger.w(
              'Marketplace: ownership retry refused (403) for ${entry.listingId}');
          await _store.clear(ownerPubkey, entry.listingId);
          continue;
        }
        logger.w(
            'Marketplace: ownership retry failed for ${entry.listingId}: $e');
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
