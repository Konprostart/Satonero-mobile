import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';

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

  final SharedPreferencesAsync _prefs;

  MarketplaceOrderLinkRepository(this._prefs);

  Future<void> link({required String listingId, required String orderId}) async {
    await _prefs.setString('$_listingPrefix$listingId', orderId);
    await _prefs.setString('$_orderPrefix$orderId', listingId);
  }

  Future<String?> orderIdForListing(String listingId) =>
      _prefs.getString('$_listingPrefix$listingId');

  Future<String?> listingIdForOrder(String orderId) =>
      _prefs.getString('$_orderPrefix$orderId');

  Future<Map<String, String>> allLinks() async {
    final result = <String, String>{};
    final keys = await _prefs.getKeys();
    for (final k in keys) {
      if (k.startsWith(_orderPrefix)) {
        final listingId = await _prefs.getString(k);
        final orderId = k.substring(_orderPrefix.length);
        if (listingId != null) result[orderId] = listingId;
      }
    }
    return result;
  }

  Future<void> unlinkOrder(String orderId) async {
    final listingId = await listingIdForOrder(orderId);
    if (listingId != null) {
      await _prefs.remove('$_listingPrefix$listingId');
    }
    await _prefs.remove('$_orderPrefix$orderId');
  }
}

final marketplaceOrderLinkRepositoryProvider =
    Provider<MarketplaceOrderLinkRepository>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return MarketplaceOrderLinkRepository(prefs);
});
