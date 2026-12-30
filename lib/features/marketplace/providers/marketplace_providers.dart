import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/listing_promotion.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_service.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_categories.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';

/// Grid density: 1, 2 or 3 cards per row, persisted across restarts.
class GridDensityNotifier extends StateNotifier<int> {
  static const String key = 'marketplace_grid_density';
  final SharedPreferencesAsync _prefs;

  GridDensityNotifier(this._prefs) : super(3) {
    _load();
  }

  Future<void> _load() async {
    try {
      final value = await _prefs.getInt(key) ?? 3;
      if (value != state) state = value.clamp(1, 3);
    } catch (_) {
      // keep default
    }
  }

  Future<void> setDensity(int value) async {
    final v = value.clamp(1, 3);
    state = v;
    try {
      await _prefs.setInt(key, v);
    } catch (_) {
      // keep in-memory value
    }
  }
}

final gridDensityProvider =
    StateNotifierProvider<GridDensityNotifier, int>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return GridDensityNotifier(prefs);
});

/// Live listings state: fetches kind 30019 events, then keeps listening for
/// new ones. Falls back to an empty list with an error message when Nostr is
/// not available.
class ListingsNotifier extends StateNotifier<ListingsState> {
  final ListingService _service;
  final SharedPreferencesAsync _prefs;
  StreamSubscription<Listing>? _sub;
  bool _refreshing = false;

  /// Own listings published from this device are cached locally so they stay
  /// available after a restart even when the relays are unreachable.
  static const String _ownListingsKey = 'marketplace_own_listings';

  ListingsNotifier(this._service, this._prefs) : super(const ListingsState()) {
    _loadOwnListings();
    refresh();
  }

  /// Ids published/edited from this device; only these are cached locally.
  final Set<String> _ownIds = {};

  Future<void> _loadOwnListings() async {
    try {
      final raw = await _prefs.getStringList(_ownListingsKey) ?? const [];
      final own = <Listing>[];
      for (final s in raw) {
        try {
          final l = Listing.fromCacheJson(s);
          own.add(l);
          _ownIds.add(l.id);
        } catch (_) {
          // ignore a corrupt entry
        }
      }
      if (own.isEmpty || !mounted) return;
      state = state.copyWith(listings: _merge(state.listings, own));
    } catch (e) {
      logger.w('Marketplace: could not read cached listings: $e');
    }
  }

  Future<void> _persistOwnListings() async {
    try {
      final own = state.listings
          .where((l) => _ownIds.contains(l.id))
          .map((l) => l.toCacheJson())
          .toList();
      // Keep the cache bounded.
      final bounded = own.length > 100 ? own.sublist(0, 100) : own;
      await _prefs.setStringList(_ownListingsKey, bounded);
    } catch (e) {
      logger.w('Marketplace: could not cache listings: $e');
    }
  }

  Future<void> refresh() async {
    if (!mounted || _refreshing) return;
    _refreshing = true;
    state = state.copyWith(loading: state.listings.isEmpty, clearError: true);
    try {
      final fetched = await _service.fetchListings().timeout(
            const Duration(seconds: 20),
          );
      if (!mounted) return;
      final merged = _merge(state.listings, fetched);
      state = state.copyWith(
        listings: merged,
        loading: false,
        loaded: true,
      );
      _listen();
    } catch (e) {
      logger.w('Marketplace: failed to fetch listings: $e');
      if (!mounted) return;
      // Keep whatever we already have (including listings published from this
      // device) and still open the live subscription.
      state = state.copyWith(
        loading: false,
        loaded: true,
        error: state.listings.isEmpty
            ? 'Could not load listings. Check your relay connection.'
            : null,
      );
      _listen();
    } finally {
      _refreshing = false;
    }
  }

  void _listen() {
    _sub ??= _service.watchListings().listen(
      (listing) {
        if (!mounted) return;
        state = state.copyWith(listings: _merge(state.listings, [listing]));
      },
      onError: (e) {
        logger.w('Marketplace: listing subscription error: $e');
      },
    );
  }

  /// Add or replace a listing locally (publish, edit, or a live event).
  void upsertLocal(Listing listing) {
    if (!mounted) return;
    _ownIds.add(listing.id);
    state = state.copyWith(
      listings: [
        listing,
        ...state.listings.where((l) => l.id != listing.id),
      ],
    );
    _persistOwnListings();
  }

  /// Remove a listing locally after a successful delete.
  void removeLocal(String listingId) {
    if (!mounted) return;
    _ownIds.remove(listingId);
    state = state.copyWith(
      listings: state.listings.where((l) => l.id != listingId).toList(),
    );
    _persistOwnListings();
  }

  List<Listing> _merge(List<Listing> current, List<Listing> incoming) {
    final byId = <String, Listing>{for (final l in current) l.id: l};
    for (final l in incoming) {
      final existing = byId[l.id];
      if (existing == null ||
          (l.createdAt ?? DateTime(0)).isAfter(existing.createdAt ?? DateTime(0)) ||
          // A copy that knows its author (relay event) always beats a cached
          // copy that lost the author key.
          (existing.sellerPubkey == null && l.sellerPubkey != null)) {
        byId[l.id] = l;
      }
    }
    final merged = byId.values.toList()
      ..sort((a, b) =>
          (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
    return merged;
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

class ListingsState {
  final List<Listing> listings;
  final bool loading;
  final bool loaded;
  final String? error;

  const ListingsState({
    this.listings = const [],
    this.loading = false,
    this.loaded = false,
    this.error,
  });

  ListingsState copyWith({
    List<Listing>? listings,
    bool? loading,
    bool? loaded,
    String? error,
    bool clearError = false,
  }) {
    return ListingsState(
      listings: listings ?? this.listings,
      loading: loading ?? this.loading,
      loaded: loaded ?? this.loaded,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

final listingsStateProvider =
    StateNotifierProvider<ListingsNotifier, ListingsState>((ref) {
  final service = ref.watch(listingServiceProvider);
  final prefs = ref.watch(sharedPreferencesProvider);
  return ListingsNotifier(service, prefs);
});

/// Search + category filter over the loaded listings.
final listingQueryProvider = StateProvider<String>((ref) => '');
final listingCategoryFilterProvider = StateProvider<String?>((ref) => null);

/// Fiat currency used for the informational "≈ fiat" display. Reads the
/// user's default fiat from Settings; falls back to USD.
final marketplaceFiatCodeProvider = Provider<String>((ref) {
  final code = ref.watch(settingsProvider).defaultFiatCode;
  return (code == null || code.isEmpty) ? 'USD' : code;
});

/// Attribute filters applied on top of the category filter. Keys are canonical
/// attribute keys from `marketplace_categories.dart` (e.g. `make`,
/// `fuel_type`, `platform`); values are the canonical option values or the
/// typed text. Only meaningful when the listing carries that attribute.
final listingAttributeFiltersProvider =
    StateProvider<Map<String, String>>((ref) => const {});

/// Numeric range filter on the listing price, in sats. Null = no bound.
final listingPriceMinProvider = StateProvider<int?>((ref) => null);
final listingPriceMaxProvider = StateProvider<int?>((ref) => null);

/// Numeric range filters on a numeric attribute (e.g. `year`, `mileage`).
final listingAttrMinProvider =
    StateProvider<Map<String, int>>((ref) => const {});
final listingAttrMaxProvider =
    StateProvider<Map<String, int>>((ref) => const {});

/// Clears every listing filter (category, query, attributes, ranges).
final clearListingFiltersProvider = Provider<void Function()>((ref) {
  return () {
    ref.read(listingQueryProvider.notifier).state = '';
    ref.read(listingCategoryFilterProvider.notifier).state = null;
    ref.read(listingAttributeFiltersProvider.notifier).state = const {};
    ref.read(listingPriceMinProvider.notifier).state = null;
    ref.read(listingPriceMaxProvider.notifier).state = null;
    ref.read(listingAttrMinProvider.notifier).state = const {};
    ref.read(listingAttrMaxProvider.notifier).state = const {};
  };
});

/// Promotions published by the operator node (signed Nostr event, kind 30078
/// d-tag `satonero-promotions`). Only events authored by the configured
/// operator pubkey are trusted (see [PromotionService.isValidPromotionEvent]).
class PromotionsNotifier extends StateNotifier<List<ListingPromotion>> {
  final PromotionService _service;
  StreamSubscription<List<ListingPromotion>>? _sub;

  PromotionsNotifier(this._service) : super(const []) {
    _start();
  }

  Future<void> _start() async {
    await refresh();
    try {
      _sub = _service.watchPromotions().listen((list) {
        if (!mounted) return;
        state = _merge(list);
      }, onError: (Object e) {
        logger.w('Promotions subscription error: $e');
      });
    } catch (e) {
      logger.w('Promotions subscription not started: $e');
    }
  }

  Future<void> refresh() async {
    final list = await _service.fetchPromotions();
    if (!mounted) return;
    state = _merge(list);
  }

  List<ListingPromotion> _merge(List<ListingPromotion> incoming) {
    final byId = <String, ListingPromotion>{for (final p in state) p.promotionId: p};
    for (final p in incoming) {
      byId[p.promotionId] = p;
    }
    return byId.values.toList(growable: false);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final promotionsProvider =
    StateNotifierProvider<PromotionsNotifier, List<ListingPromotion>>((ref) {
  return PromotionsNotifier(ref.watch(promotionServiceProvider));
});

/// IDs of listings with a currently active paid promotion (status active and
/// not expired). Pending, cancelled, expired and unknown promotions never
/// appear here.
final promotedListingIdsProvider = Provider<Set<String>>((ref) {
  final promotions = ref.watch(promotionsProvider);
  final now = DateTime.now();
  return {
    for (final p in promotions)
      if (p.isActiveAt(now)) p.listingId,
  };
});

/// Featured (paid) listings shown in the horizontal slider above the grid.
/// Empty when there is no active paid promotion, so the slider hides itself.
final featuredListingsProvider = Provider<List<Listing>>((ref) {
  final listings = ref.watch(listingsStateProvider).listings;
  final promotedIds = ref.watch(promotedListingIdsProvider);
  if (promotedIds.isEmpty) return const [];
  return listings
      .where((l) => promotedIds.contains(l.id))
      .toList(growable: false);
});

int? _parseInt(String? raw) => int.tryParse((raw ?? '').replaceAll(' ', ''));

final filteredListingsProvider = Provider<List<Listing>>((ref) {
  final listings = ref.watch(listingsStateProvider).listings;
  final query = ref.watch(listingQueryProvider).trim().toLowerCase();
  final category = ref.watch(listingCategoryFilterProvider);
  final attrFilters = ref.watch(listingAttributeFiltersProvider);
  final priceMin = ref.watch(listingPriceMinProvider);
  final priceMax = ref.watch(listingPriceMaxProvider);
  final attrMin = ref.watch(listingAttrMinProvider);
  final attrMax = ref.watch(listingAttrMaxProvider);

  return listings.where((l) {
    if (category != null && normalizeMainCategory(l.category) != category) {
      return false;
    }
    if (priceMin != null && l.priceSats < priceMin) return false;
    if (priceMax != null && l.priceSats > priceMax) return false;
    for (final entry in attrFilters.entries) {
      final want = entry.value.trim().toLowerCase();
      if (want.isEmpty) continue;
      final have = (l.attributes[entry.key] ?? '').toLowerCase();
      if (have != want) return false;
    }
    for (final entry in attrMin.entries) {
      final min = entry.value;
      final have = _parseInt(l.attributes[entry.key]);
      if (have == null || have < min) return false;
    }
    for (final entry in attrMax.entries) {
      final max = entry.value;
      final have = _parseInt(l.attributes[entry.key]);
      if (have == null || have > max) return false;
    }
    if (query.isEmpty) return true;
    // Search also covers the attribute values (make, model, platform, code…).
    return l.title.toLowerCase().contains(query) ||
        l.description.toLowerCase().contains(query) ||
        l.category.toLowerCase().contains(query) ||
        (l.subcategory?.toLowerCase().contains(query) ?? false) ||
        l.attributes.values.any((v) => v.toLowerCase().contains(query));
  }).toList();
});
