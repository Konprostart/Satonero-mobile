import 'dart:convert';

import 'package:equatable/equatable.dart';

/// Marketplace carousel density: 1, 2 or 3 cards per row.
const List<int> kMarketplaceDensities = [1, 2, 3];

/// Categories offered when a listing is created. The list is intentionally
/// simple and ordered: it matches the agreed Marketplace taxonomy and can be
/// extended later without touching the listing schema (category is a string).
const List<String> kMarketplaceCategories = [
  'Physical Goods',
  'Digital Goods',
  'Electronics',
  'Vehicles',
  'Real Estate',
  'eSIM',
  'Phone Numbers',
  'Services',
  'Collectibles',
  'Other',
];

/// Maximum number of photos a listing may carry.
const int kMarketplaceMaxPhotos = 3;

/// Payment currency of a Marketplace listing. Bitcoin (sats) is the only
/// settlement currency; the fiat field is an informational display only.
const String kBtcCurrency = 'BTC';

/// Minimal listing model for the Satonero Marketplace.
///
/// Stored on Nostr as a NIP-15-style classified event (kind 30019). Photos are
/// URLs returned by the existing Blossom upload service — never inline base64,
/// so the Nostr event stays small.
class Listing extends Equatable {
  /// Stable listing identifier (the Nostr event id for published listings).
  final String id;

  final String title;
  final String description;
  final String category;

  /// Settlement currency of the listing. Always [kBtcCurrency] today.
  final String currency;

  /// Price in satoshis. This is the amount a buyer encloses in escrow.
  final int priceSats;

  /// Informational fiat equivalent (optional, display only).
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

  /// Whether this listing is an editable draft (not yet published).
  final bool isDraft;

  const Listing({
    required this.id,
    required this.title,
    required this.description,
    required this.category,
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
    this.isDraft = false,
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
    bool? isDraft,
  }) {
    return Listing(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      category: category ?? this.category,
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
      isDraft: isDraft ?? this.isDraft,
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
    final price = map['priceSats'];
    return Listing(
      id: (map['listingId'] ?? eventId ?? '').toString(),
      title: (map['title'] ?? '').toString(),
      description: (map['description'] ?? '').toString(),
      category: (map['category'] ?? 'Other').toString(),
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
      isDraft: false,
    );
  }

  factory Listing.fromJson(String source) =>
      Listing.fromContentMap(jsonDecode(source) as Map<String, dynamic>);

  @override
  List<Object?> get props => [id, title, priceSats, photoUrls, category];
}

/// Backwards-compatible sample listings (used by tests/previews only; the
/// live Marketplace screen no longer reads this list).
final List<Listing> kSampleListings = [
  const Listing(
    id: 'l-1001',
    title: 'USB-C OTG Adapter',
    description:
        'Compact USB-C male to USB-A female adapter. Works with phones and laptops.',
    category: 'Electronics',
    priceSats: 35000,
    fiatCode: 'USD',
    fiatAmount: 9.99,
    photoUrls: [
      'https://images.unsplash.com/photo-1589561253898-768105ca91a8?q=80&w=1200&auto=format&fit=crop',
    ],
    sellerName: 'tech.parts',
  ),
  const Listing(
    id: 'l-1002',
    title: 'Vintage Pokemon Card',
    description: 'Original holographic card in sleeve, collector condition.',
    category: 'Collectibles',
    priceSats: 730000,
    fiatCode: 'USD',
    fiatAmount: 185.0,
    photoUrls: [
      'https://images.unsplash.com/photo-1596492784531-6e6eb5ea9993?q=80&w=1200&auto=format&fit=crop',
    ],
    sellerName: 'retro.cards',
  ),
  const Listing(
    id: 'l-1003',
    title: 'eSIM - 10 GB / 30 days',
    description: 'Instant delivery via DM. Works on eSIM-capable phones.',
    category: 'eSIM',
    priceSats: 44000,
    fiatCode: 'USD',
    fiatAmount: 12.0,
    photoUrls: [
      'https://images.unsplash.com/photo-1511707171634-5f897ff02aa9?q=80&w=1200&auto=format&fit=crop',
    ],
    sellerName: 'esim.store',
  ),
];
