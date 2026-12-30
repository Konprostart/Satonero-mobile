import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';

/// Minimal key/value store the link repository writes through.
///
/// It exists so the repository's behaviour can be tested with an in-memory map
/// (no SharedPreferences plugin needed) and so the production code keeps using
/// the app's own preferences through [PrefsOrderLinkStore].
abstract class OrderLinkStore {
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);
  Future<void> remove(String key);
  Future<Set<String>> keys();
}

/// Production store: the app's SharedPreferences (the same prefs the app
/// already uses for its other durable settings).
class PrefsOrderLinkStore implements OrderLinkStore {
  final SharedPreferencesAsync _prefs;

  PrefsOrderLinkStore(this._prefs);

  @override
  Future<String?> getString(String key) => _prefs.getString(key);

  @override
  Future<void> setString(String key, String value) =>
      _prefs.setString(key, value);

  @override
  Future<void> remove(String key) => _prefs.remove(key);

  @override
  Future<Set<String>> keys() => _prefs.getKeys();
}

/// Durable link between a Marketplace listing and the Mostro order that was
/// opened from it.
///
/// The protected Order model carries no listing id, so the link lives in the
/// app's own preferences: `listingId -> orderId` plus the reverse map for the
/// trade screens. Keys survive restarts; if the prefs are wiped the link is
/// lost, which is the accepted trade-off of not touching the protocol.
class MarketplaceOrderLinkRepository {
  static const String _listingPrefix = 'marketplace_listing_order:';
  static const String _orderPrefix = 'marketplace_order_listing:';

  final OrderLinkStore _store;

  MarketplaceOrderLinkRepository(this._store);

  /// Links [listingId] to [orderId] in both directions.
  ///
  /// The same listing may be bought more than once over time; linking again
  /// replaces only the listing side, the previous order keeps its own
  /// `orderId -> listingId` entry so the trade screen still knows its listing.
  Future<void> link({required String listingId, required String orderId}) async {
    await _store.setString('$_listingPrefix$listingId', orderId);
    await _store.setString('$_orderPrefix$orderId', listingId);
  }

  Future<String?> orderIdForListing(String listingId) =>
      _store.getString('$_listingPrefix$listingId');

  Future<String?> listingIdForOrder(String orderId) =>
      _store.getString('$_orderPrefix$orderId');

  Future<Map<String, String>> allLinks() async {
    final result = <String, String>{};
    final keys = await _store.keys();
    for (final k in keys) {
      if (k.startsWith(_orderPrefix)) {
        final listingId = await _store.getString(k);
        final orderId = k.substring(_orderPrefix.length);
        if (listingId != null) result[orderId] = listingId;
      }
    }
    return result;
  }

  Future<void> unlinkOrder(String orderId) async {
    final listingId = await listingIdForOrder(orderId);
    if (listingId != null) {
      await _store.remove('$_listingPrefix$listingId');
    }
    await _store.remove('$_orderPrefix$orderId');
  }
}

final marketplaceOrderLinkRepositoryProvider =
    Provider<MarketplaceOrderLinkRepository>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return MarketplaceOrderLinkRepository(PrefsOrderLinkStore(prefs));
});
