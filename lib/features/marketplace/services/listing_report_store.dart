import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';

/// Local record that this device already reported a listing.
///
/// The authoritative duplicate protection lives on the backend (one report per
/// authenticated pubkey per listing). This local copy exists only so the UI
/// can say "you already reported this" without a round-trip and so an offline
/// double tap cannot fire two requests. Nothing here is shared with other
/// users; the reported seller never sees it.
class ListingReportStore {
  static const String _keyPrefix = 'marketplace_listing_reported:';

  final SharedPreferencesAsync _prefs;

  ListingReportStore(this._prefs);

  /// True when this device already recorded a successful report for [listingId].
  Future<bool> hasReported(String listingId) async {
    final id = listingId.trim();
    if (id.isEmpty) return false;
    try {
      return (await _prefs.getBool('$_keyPrefix$id')) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Remembers a successful report. Best-effort: a storage failure must not
  /// make a report that the backend accepted look like it failed.
  Future<void> markReported(String listingId) async {
    final id = listingId.trim();
    if (id.isEmpty) return;
    try {
      await _prefs.setBool('$_keyPrefix$id', true);
    } catch (_) {
      // ignore
    }
  }
}

final listingReportStoreProvider = Provider<ListingReportStore>((ref) {
  return ListingReportStore(ref.watch(sharedPreferencesProvider));
});
