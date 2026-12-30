import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_order_link_repository.dart';

/// Why an escrow prefill was refused. The escrow Add-Order screen must never
/// be opened with invented values, so the caller shows a clear message instead.
enum EscrowPrefillError {
  /// The listing id or the seller identity is missing/invalid.
  invalidListing,

  /// The listing has no positive sats price.
  noPrice,

  /// No usable fiat price: the listing has no captured fiat amount and no
  /// exchange rate is available to derive one.
  noFiatPrice,

  /// The viewer is the listing's own seller (no self-purchase).
  ownListing,

  /// Another listing was returned for the requested id (stale/forged data).
  listingMismatch,
}

class EscrowPrefillResult {
  final EscrowPrefill? prefill;
  final EscrowPrefillError? error;

  const EscrowPrefillResult.ok(EscrowPrefill this.prefill) : error = null;
  const EscrowPrefillResult.failed(EscrowPrefillError this.error)
      : prefill = null;

  bool get isOk => prefill != null;
}

/// Verified, displayable data for the "With Escrow" purchase of a listing.
///
/// These are the only values handed to the existing Mostro Add-Order screen
/// (via the route `extra`): the buyer sees them in the confirmation dialog,
/// the Add-Order screen prefills them and the user still has to confirm the
/// order there — nothing is submitted automatically.
class EscrowPrefill {
  /// Marketplace listing id (the `listingId` of the kind-30019 event).
  final String listingId;

  /// Author pubkey of the listing event (the seller).
  final String sellerPubkey;

  final String title;

  /// Fixed sats amount the buyer buys under escrow (the listing's price).
  final int priceSats;

  /// Fiat currency the buyer sends to the seller (ISO code, e.g. USD/EUR).
  final String fiatCode;

  /// Whole fiat units the buyer sends (Mostro fiat_amount is an integer).
  final int fiatAmount;

  const EscrowPrefill({
    required this.listingId,
    required this.sellerPubkey,
    required this.title,
    required this.priceSats,
    required this.fiatCode,
    required this.fiatAmount,
  });

  /// Route `extra` for `/add_order`: the existing Add-Order screen reads
  /// `orderType` and the optional `marketplaceListing` prefill map.
  Map<String, dynamic> toAddOrderExtra() => {
        'orderType': 'buy',
        'marketplaceListing': {
          'listingId': listingId,
          'sellerPubkey': sellerPubkey,
          'title': title,
          'priceSats': priceSats,
          'fiatCode': fiatCode,
          'fiatAmount': fiatAmount,
        },
      };
}

/// Builds the escrow prefill from the listing that was just re-fetched from
/// the relays (never from navigation `extra` alone).
///
/// `expectedListingId` is the id the user opened; `expectedSellerPubkey` (if
/// known) must match the event author. `buyerPubkey` is the signed-in user
/// (own-listing purchases are refused). When the listing carries no captured
/// fiat price, [exchangeRate] (fiat per BTC) and [fallbackFiatCode] are used
/// to derive it; without them the prefill is refused.
EscrowPrefillResult buildEscrowPrefill({
  required Listing listing,
  required String expectedListingId,
  String? expectedSellerPubkey,
  String? buyerPubkey,
  String? fallbackFiatCode,
  double? exchangeRate,
}) {
  final id = listing.id.trim();
  if (id.isEmpty || id != expectedListingId) {
    return const EscrowPrefillResult.failed(EscrowPrefillError.listingMismatch);
  }
  final seller = (listing.sellerPubkey ?? '').trim();
  if (seller.isEmpty) {
    return const EscrowPrefillResult.failed(EscrowPrefillError.invalidListing);
  }
  if (expectedSellerPubkey != null &&
      expectedSellerPubkey.trim().isNotEmpty &&
      seller.toLowerCase() != expectedSellerPubkey.trim().toLowerCase()) {
    return const EscrowPrefillResult.failed(EscrowPrefillError.listingMismatch);
  }
  if (buyerPubkey != null &&
      buyerPubkey.trim().isNotEmpty &&
      seller.toLowerCase() == buyerPubkey.trim().toLowerCase()) {
    return const EscrowPrefillResult.failed(EscrowPrefillError.ownListing);
  }
  if (listing.priceSats <= 0) {
    return const EscrowPrefillResult.failed(EscrowPrefillError.noPrice);
  }

  final title = listing.title.trim();

  // Fiat side: prefer the price captured when the listing was published,
  // otherwise derive it from the current rate (rounded to whole fiat units).
  String fiatCode = (listing.fiatCode ?? '').trim();
  int? fiatAmount;
  final captured = listing.fiatAmount;
  if (fiatCode.isNotEmpty && captured != null && captured > 0) {
    fiatAmount = captured.round();
  } else if (exchangeRate != null &&
      exchangeRate > 0 &&
      (fallbackFiatCode ?? '').trim().isNotEmpty) {
    fiatCode = fallbackFiatCode!.trim();
    fiatAmount = (listing.priceSats / 100000000 * exchangeRate).round();
  }
  if (fiatAmount == null || fiatAmount < 1) {
    return const EscrowPrefillResult.failed(EscrowPrefillError.noFiatPrice);
  }

  return EscrowPrefillResult.ok(EscrowPrefill(
    listingId: id,
    sellerPubkey: seller,
    title: title,
    priceSats: listing.priceSats,
    fiatCode: fiatCode,
    fiatAmount: fiatAmount,
  ));
}

/// The validated prefill that the existing Add-Order screen reads from its
/// route `extra['marketplaceListing']` (see [EscrowPrefill.toAddOrderExtra]).
class MarketplaceAddOrderPrefill {
  final String listingId;
  final int priceSats;
  final String fiatCode;
  final int fiatAmount;

  const MarketplaceAddOrderPrefill({
    required this.listingId,
    required this.priceSats,
    required this.fiatCode,
    required this.fiatAmount,
  });
}

/// Parses the route `extra` of an Add-Order opened from a Marketplace listing.
///
/// Returns null (the ordinary Add-Order form, untouched) when the extra is
/// absent or does not have the exact expected shape: a malformed prefill must
/// never half-fill the order form.
MarketplaceAddOrderPrefill? parseMarketplaceAddOrderPrefill(Object? extras) {
  if (extras is! Map) return null;
  final mp = extras['marketplaceListing'];
  if (mp is! Map) return null;
  final listingId = mp['listingId'];
  final priceSats = mp['priceSats'];
  final fiatCode = mp['fiatCode'];
  final fiatAmount = mp['fiatAmount'];
  if (listingId is! String || listingId.isEmpty) return null;
  if (priceSats is! int || priceSats <= 0) return null;
  if (fiatCode is! String || fiatCode.isEmpty) return null;
  if (fiatAmount is! int || fiatAmount <= 0) return null;
  return MarketplaceAddOrderPrefill(
    listingId: listingId,
    priceSats: priceSats,
    fiatCode: fiatCode,
    fiatAmount: fiatAmount,
  );
}

/// Records the durable link `listingId -> orderId` once the escrow order was
/// really created for a Marketplace listing.
///
/// The protected Order model carries no listing id, so the link lives in the
/// app's own preferences (see [MarketplaceOrderLinkRepository]). Only a
/// confirmed order (a real `orderId` assigned by the node) is linked: a
/// failed/abandoned create must not leave a link behind.
///
/// Returns true when the link was stored, false when there was nothing valid
/// to link. Never throws: a storage failure must not break the order flow.
Future<bool> linkMarketplaceOrder({
  required MarketplaceOrderLinkRepository repository,
  required String listingId,
  required String orderId,
}) async {
  final l = listingId.trim();
  final o = orderId.trim();
  if (l.isEmpty || o.isEmpty) return false;
  try {
    await repository.link(listingId: l, orderId: o);
    return true;
  } catch (_) {
    return false;
  }
}

/// The listing id a Marketplace escrow order was created from, if any.
///
/// Ordinary Add-Order purchases have no link and return null; the caller then
/// shows the ordinary trade screens unchanged.
Future<String?> marketplaceListingIdForOrder(
  MarketplaceOrderLinkRepository repository,
  String orderId,
) async {
  final o = orderId.trim();
  if (o.isEmpty) return null;
  try {
    return await repository.listingIdForOrder(o);
  } catch (_) {
    return null;
  }
}

/// Riverpod-facing wrapper: links the order using the app's link repository.
/// Kept separate from [linkMarketplaceOrder] so the pure helper stays testable
/// without a ProviderContainer.
Future<bool> linkMarketplaceOrderFromRef(
  Ref ref, {
  required String listingId,
  required String orderId,
}) {
  return linkMarketplaceOrder(
    repository: ref.read(marketplaceOrderLinkRepositoryProvider),
    listingId: listingId,
    orderId: orderId,
  );
}
