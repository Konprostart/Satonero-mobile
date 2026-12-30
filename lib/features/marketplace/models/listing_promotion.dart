import 'package:equatable/equatable.dart';

/// Lifecycle of a paid listing promotion.
enum PromotionStatus { pending, paid, active, expired, cancelled }

PromotionStatus promotionStatusFromString(String? raw) {
  switch ((raw ?? '').toLowerCase()) {
    case 'paid':
      return PromotionStatus.paid;
    case 'active':
      return PromotionStatus.active;
    case 'expired':
      return PromotionStatus.expired;
    case 'cancelled':
    case 'canceled':
      return PromotionStatus.cancelled;
    case 'pending':
    default:
      return PromotionStatus.pending;
  }
}

/// A paid (or awaiting payment) Marketplace listing promotion.
///
/// The authoritative record lives on the backend; the app only mirrors what the
/// backend published (Nostr event signed by the operator key, kind 30078 with
/// d-tag `satonero-promotions`). A promotion is shown in the slider only while
/// [status] is [PromotionStatus.active] and [expiresAt] is in the future.
class ListingPromotion extends Equatable {
  final String promotionId;
  final String listingId;
  final String sellerPubkey;
  final String paymentHash;
  final String? invoice;
  final int amountSats;
  final int durationDays;
  final PromotionStatus status;
  final DateTime? createdAt;
  final DateTime? paidAt;
  final DateTime? startsAt;
  final DateTime? expiresAt;

  const ListingPromotion({
    required this.promotionId,
    required this.listingId,
    required this.sellerPubkey,
    this.paymentHash = '',
    this.invoice,
    this.amountSats = 0,
    this.durationDays = 0,
    this.status = PromotionStatus.pending,
    this.createdAt,
    this.paidAt,
    this.startsAt,
    this.expiresAt,
  });

  /// Whether this promotion should be shown in the featured slider now.
  bool isActiveAt(DateTime now) =>
      status == PromotionStatus.active &&
      expiresAt != null &&
      expiresAt!.isAfter(now) &&
      (startsAt == null || !startsAt!.isAfter(now));

  Map<String, dynamic> toContentMap() => {
        'type': 'satonero_listing_promotion',
        'v': 1,
        'promotionId': promotionId,
        'listingId': listingId,
        'seller': sellerPubkey,
        'paymentHash': paymentHash,
        if (invoice != null) 'invoice': invoice,
        'amountSats': amountSats,
        'durationDays': durationDays,
        'status': status.name,
        if (createdAt != null) 'createdAt': createdAt!.toUtc().toIso8601String(),
        if (paidAt != null) 'paidAt': paidAt!.toUtc().toIso8601String(),
        if (startsAt != null)
          'startsAt': startsAt!.toUtc().toIso8601String(),
        if (expiresAt != null)
          'expiresAt': expiresAt!.toUtc().toIso8601String(),
      };

  factory ListingPromotion.fromContentMap(Map<String, dynamic> map) {
    DateTime? date(String key) => DateTime.tryParse(map[key]?.toString() ?? '');
    return ListingPromotion(
      promotionId: (map['promotionId'] ?? '').toString(),
      listingId: (map['listingId'] ?? '').toString(),
      sellerPubkey: (map['seller'] ?? map['sellerPubkey'] ?? '').toString(),
      paymentHash: (map['paymentHash'] ?? '').toString(),
      invoice: map['invoice']?.toString(),
      amountSats: (map['amountSats'] as num?)?.toInt() ?? 0,
      durationDays: (map['durationDays'] as num?)?.toInt() ?? 0,
      status: promotionStatusFromString(map['status']?.toString()),
      createdAt: date('createdAt'),
      paidAt: date('paidAt'),
      startsAt: date('startsAt'),
      expiresAt: date('expiresAt'),
    );
  }

  @override
  List<Object?> get props => [promotionId, listingId, status, expiresAt];
}

/// A promotion duration/price option, as priced by the backend.
class PromotionPackage {
  final int days;
  final int priceSats;

  const PromotionPackage({required this.days, required this.priceSats});
}
