import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';

/// One seller review left from this device after a completed purchase.
class MarketplaceRating extends Equatable {
  final String sellerPubkey;
  final String listingId;
  final int serviceScore; // 1 (bad) .. 3 (good)
  final int productScore; // 1 (bad) .. 3 (good)
  final String comment;
  final DateTime createdAt;
  final String? orderId;

  const MarketplaceRating({
    required this.sellerPubkey,
    required this.listingId,
    required this.serviceScore,
    required this.productScore,
    required this.comment,
    required this.createdAt,
    this.orderId,
  });

  double get average => (serviceScore + productScore) / 2;

  Map<String, dynamic> toJson() => {
        'seller': sellerPubkey,
        'listing': listingId,
        'service': serviceScore,
        'product': productScore,
        'comment': comment,
        'createdAt': createdAt.toIso8601String(),
        if (orderId != null) 'orderId': orderId,
      };

  factory MarketplaceRating.fromJson(Map<String, dynamic> j) => MarketplaceRating(
        sellerPubkey: (j['seller'] ?? '').toString(),
        listingId: (j['listing'] ?? '').toString(),
        serviceScore: (j['service'] as num?)?.toInt() ?? 0,
        productScore: (j['product'] as num?)?.toInt() ?? 0,
        comment: (j['comment'] ?? '').toString(),
        createdAt:
            DateTime.tryParse((j['createdAt'] ?? '').toString()) ?? DateTime.now(),
        orderId: j['orderId']?.toString(),
      );

  @override
  List<Object?> get props => [sellerPubkey, listingId, createdAt];
}

/// Local store for Marketplace seller reviews.
///
/// The Mostro rating submitted with [submitRating] carries only a 1..5 score,
/// so the per-purchase details the dialog collects (two dimensions + comment)
/// are kept here on the device.
class MarketplaceRatingStore {
  static const String _key = 'marketplace_seller_ratings';

  final SharedPreferencesAsync _prefs;

  MarketplaceRatingStore(this._prefs);

  Future<List<MarketplaceRating>> all() async {
    try {
      final raw = await _prefs.getStringList(_key) ?? const [];
      final out = <MarketplaceRating>[];
      for (final s in raw) {
        try {
          out.add(MarketplaceRating.fromJson(
              jsonDecode(s) as Map<String, dynamic>));
        } catch (_) {
          // ignore corrupt entry
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<List<MarketplaceRating>> forSeller(String sellerPubkey) async {
    final list = await all();
    return list.where((r) => r.sellerPubkey == sellerPubkey).toList();
  }

  /// True when this device already rated [orderId] (one rating per purchase).
  Future<bool> hasRatedOrder(String orderId) async {
    final list = await all();
    return list.any((r) => r.orderId == orderId);
  }

  Future<void> add(MarketplaceRating rating) async {
    final list = await all();
    if (rating.orderId != null &&
        list.any((r) => r.orderId == rating.orderId)) {
      return;
    }
    list.add(rating);
    final bounded = list.length > 200 ? list.sublist(list.length - 200) : list;
    await _prefs.setStringList(_key, bounded.map((r) => jsonEncode(r.toJson())).toList());
  }
}

final marketplaceRatingStoreProvider = Provider<MarketplaceRatingStore>((ref) {
  return MarketplaceRatingStore(ref.watch(sharedPreferencesProvider));
});

/// Reviews shown in the Seller Reputation section for one seller.
final sellerRatingsProvider =
    FutureProvider.family<List<MarketplaceRating>, String>((ref, seller) {
  return ref.watch(marketplaceRatingStoreProvider).forSeller(seller);
});
