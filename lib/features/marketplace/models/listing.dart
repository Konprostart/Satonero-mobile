import 'dart:convert';

import 'package:equatable/equatable.dart';

/// Marketplace carousel density: 1, 2 or 3 cards per row.
const List<int> kMarketplaceDensities = [1, 2, 3];

/// Maximum number of photos a listing may carry.
const int kMarketplaceMaxPhotos = 10;

/// Payment currency of a Marketplace listing. Bitcoin (sats) is the only
/// settlement currency; the fiat field is an informational display only.
const String kBtcCurrency = 'BTC';

/// A Marketplace listing (physical or digital goods / services).
///
/// Stored on Nostr as a NIP-15-style classified event (kind 30019, tagged
/// `satonero-marketplace`). Photos are URLs returned by the existing Blossom
/// upload service — never inline base64, so the Nostr event stays small.
class Listing extends Equatable {
  /// Stable listing identifier (the Nostr event id for published listings).
  final String id;

  final String title;
  final String description;

  /// Main category label from `kMarketplaceTaxonomy`.
  final String category;

  /// Optional subcategory label belonging to [category].
  final String? subcategory;

  /// Category-specific extra fields (label -> value), e.g. Condition/Brand.
  final Map<String, String> attributes;

  /// Settlement currency of the listing. Always [kBtcCurrency] today.
  final String currency;

  /// Price in satoshis. This is the amount a buyer encloses in escrow.
  final int priceSats;

  /// Informational fiat equivalent captured at publish time (optional).
  final String? fiatCode;
  final double? fiatAmount;

  /// Up to [kMarketplaceMaxPhotos] image URLs.
  final List<String> photoUrls;

  /// Optional location and reference URL.
  final String? location;
  final String? url;

  /// Seller identity.
  final String? sellerPubkey;
  final String? sellerName;

  final DateTime? createdAt;

  const Listing({
    required this.id,
    required this.title,
    required this.description,
    required this.category,
    this.subcategory,
    this.attributes = const {},
    this.currency = kBtcCurrency,
    required this.priceSats,
    this.fiatCode,
    this.fiatAmount,
    this.photoUrls = const [],
    this.location,
    this.url,
    this.sellerPubkey,
    this.sellerName,
    this.createdAt,
  });

  bool get hasPhotos => photoUrls.isNotEmpty;
  String get coverUrl => photoUrls.isNotEmpty ? photoUrls.first : '';

  /// Alias used by the card/gallery widgets.
  List<String> get photos => photoUrls;

  Listing copyWith({
    String? id,
    String? title,
    String? description,
    String? category,
    String? subcategory,
    Map<String, String>? attributes,
    String? currency,
    int? priceSats,
    String? fiatCode,
    double? fiatAmount,
    List<String>? photoUrls,
    String? location,
    String? url,
    String? sellerPubkey,
    String? sellerName,
    DateTime? createdAt,
  }) {
    return Listing(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      category: category ?? this.category,
      subcategory: subcategory ?? this.subcategory,
      attributes: attributes ?? this.attributes,
      currency: currency ?? this.currency,
      priceSats: priceSats ?? this.priceSats,
      fiatCode: fiatCode ?? this.fiatCode,
      fiatAmount: fiatAmount ?? this.fiatAmount,
      photoUrls: photoUrls ?? this.photoUrls,
      location: location ?? this.location,
      url: url ?? this.url,
      sellerPubkey: sellerPubkey ?? this.sellerPubkey,
      sellerName: sellerName ?? this.sellerName,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  /// Content map stored in the Nostr event (kept compact; photos are URLs).
  Map<String, dynamic> toContentMap() => {
        'type': 'satonero_marketplace_listing',
        'v': 1,
        'listingId': id,
        'title': title,
        'description': description,
        'category': category,
        if (subcategory != null) 'subcategory': subcategory,
        if (attributes.isNotEmpty) 'attrs': attributes,
        'currency': currency,
        'priceSats': priceSats,
        if (fiatCode != null) 'fiatCode': fiatCode,
        if (fiatAmount != null) 'fiatAmount': fiatAmount,
        if (photoUrls.isNotEmpty) 'photos': photoUrls,
        if (location != null) 'location': location,
        if (url != null) 'url': url,
        if (sellerName != null) 'sellerName': sellerName,
      };

  String toJson() => jsonEncode(toContentMap());

  /// Local-cache JSON: the Nostr content map **plus** the author key, so a
  /// listing reloaded from the device cache keeps the same ownership as the
  /// relay copy (the content itself never carries the author — the event
  /// `pubkey` does).
  String toCacheJson() => jsonEncode({
        ...toContentMap(),
        if (sellerPubkey != null) 'sellerPubkey': sellerPubkey,
        if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
      });

  /// Reads a listing written by [toCacheJson].
  factory Listing.fromCacheJson(String source) {
    final map = jsonDecode(source) as Map<String, dynamic>;
    return Listing.fromContentMap(
      map,
      sellerPubkey: map['sellerPubkey']?.toString(),
      createdAt: DateTime.tryParse(map['createdAt']?.toString() ?? ''),
    );
  }

  factory Listing.fromContentMap(
    Map<String, dynamic> map, {
    String? eventId,
    String? sellerPubkey,
    DateTime? createdAt,
  }) {
    final photos = <String>[];
    final rawPhotos = map['photos'];
    if (rawPhotos is List) {
      for (final p in rawPhotos) {
        if (p is String && p.trim().isNotEmpty) photos.add(p.trim());
        if (photos.length >= kMarketplaceMaxPhotos) break;
      }
    }

    final attrs = <String, String>{};
    final rawAttrs = map['attrs'];
    if (rawAttrs is Map) {
      rawAttrs.forEach((k, v) {
        final value = v?.toString().trim() ?? '';
        if (value.isNotEmpty) attrs[k.toString()] = value;
      });
    }

    final price = map['priceSats'];
    return Listing(
      id: (map['listingId'] ?? eventId ?? '').toString(),
      title: (map['title'] ?? '').toString(),
      description: (map['description'] ?? '').toString(),
      category: (map['category'] ?? 'Other').toString(),
      subcategory: map['subcategory']?.toString(),
      attributes: attrs,
      currency: (map['currency'] ?? kBtcCurrency).toString(),
      priceSats: price is int ? price : int.tryParse('$price') ?? 0,
      fiatCode: map['fiatCode']?.toString(),
      fiatAmount: (map['fiatAmount'] as num?)?.toDouble(),
      photoUrls: photos,
      location: map['location']?.toString(),
      url: map['url']?.toString(),
      sellerPubkey: sellerPubkey,
      sellerName: map['sellerName']?.toString(),
      createdAt: createdAt,
    );
  }

  factory Listing.fromJson(String source) =>
      Listing.fromContentMap(jsonDecode(source) as Map<String, dynamic>);
  @override
  List<Object?> get props => [id, title, priceSats, photoUrls, category];
}
