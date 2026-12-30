import 'dart:async';
import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/features/marketplace/models/listing_promotion.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';
import 'package:satonero_mobile/shared/providers.dart';

/// Marketplace listing promotions (paid featured listings).
///
/// Separation of duties:
///  * the **backend** (the Satonero node) creates the Lightning invoice, watches
///    it on LND and signs the promotion state;
///  * the **app** only reads operator-signed promotion events (Nostr kind 30078,
///    d-tag `satonero-promotions`, authored by the configured Mostro/operator
///    pubkey) and pays the invoice with the user's NWC wallet.
///
/// The app never marks a promotion as paid by itself: [isValidPromotionEvent]
/// accepts only events signed by the operator key, and the status shown is
/// exactly the one the operator published.
class PromotionService {
  static const int kindPromotion = 30078;
  static const String dTag = 'satonero-promotions';
  static const String promoType = 'satonero_listing_promotion';

  /// Promotion packages as currently configured by the operator. These are
  /// display hints only — the backend returns the authoritative price with the
  /// invoice.
  static const List<PromotionPackage> defaultPackages = [
    PromotionPackage(days: 1, priceSats: 1000),
    PromotionPackage(days: 7, priceSats: 5000),
    PromotionPackage(days: 30, priceSats: 15000),
  ];

  final NostrService _nostr;
  final String _operatorPubkey;

  PromotionService(this._nostr, this._operatorPubkey);

  bool get isConfigured => _operatorPubkey.isNotEmpty;

  /// Fetches the promotions event published by the operator (kind 30078,
  /// d-tag `satonero-promotions`) and returns its active promotions.
  Future<List<ListingPromotion>> fetchPromotions() async {
    if (!isConfigured) return const [];
    try {
      final filter = NostrFilter(
        kinds: [kindPromotion],
        authors: [_operatorPubkey],
        limit: 5,
        additionalFilters: {
          '#d': [dTag],
        },
      );
      final events = await _nostr.fetchEvents(filter);
      if (events.isEmpty) return const [];
      final newest = events.reduce((a, b) =>
          ((a.createdAt ?? DateTime(0)).isAfter(b.createdAt ?? DateTime(0)))
              ? a
              : b);
      if (!isValidPromotionEvent(newest)) return const [];
      return parsePromotions(newest.content ?? '');
    } catch (e) {
      logger.w('PromotionService: fetch failed: $e');
      return const [];
    }
  }

  /// Live subscription for promotions events published by the operator.
  Stream<List<ListingPromotion>> watchPromotions() {
    if (!isConfigured) return const Stream.empty();
    final filter = NostrFilter(
      kinds: [kindPromotion],
      authors: [_operatorPubkey],
      additionalFilters: {
        '#d': [dTag],
      },
    );
    return _nostr.subscribeToEvents(NostrRequest(filters: [filter])).map((e) {
      if (!isValidPromotionEvent(e)) return const <ListingPromotion>[];
      return parsePromotions(e.content ?? '');
    });
  }

  /// An event is trusted only when authored by the configured operator pubkey
  /// and carrying the promotion d-tag. A user-forged event can therefore never
  /// mark a listing as featured.
  bool isValidPromotionEvent(NostrEvent event) {
    if (event.kind != kindPromotion) return false;
    if ((event.pubkey ?? '').toLowerCase() != _operatorPubkey.toLowerCase()) {
      return false;
    }
    final tags = event.tags ?? [];
    for (final t in tags) {
      if (t.length >= 2 && t[0] == 'd' && t[1] == dTag) return true;
    }
    return false;
  }

  /// Parses the operator event content (JSON list of promotion objects or an
  /// object with `promotions` list).
  List<ListingPromotion> parsePromotions(String content) {
    try {
      final decoded = jsonDecode(content);
      final List raw;
      if (decoded is List) {
        raw = decoded;
      } else if (decoded is Map && decoded['promotions'] is List) {
        raw = decoded['promotions'] as List;
      } else {
        return const [];
      }
      final out = <ListingPromotion>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        if ((map['type'] ?? promoType) != promoType) continue;
        final p = ListingPromotion.fromContentMap(map);
        if (p.promotionId.isEmpty || p.listingId.isEmpty) continue;
        out.add(p);
      }
      return out;
    } catch (e) {
      logger.w('PromotionService: parse failed: $e');
      return const [];
    }
  }
}

final promotionServiceProvider = Provider<PromotionService>((ref) {
  final nostr = ref.watch(nostrServiceProvider);
  final operator = ref.watch(settingsProvider).mostroPublicKey;
  return PromotionService(nostr, operator);
});
