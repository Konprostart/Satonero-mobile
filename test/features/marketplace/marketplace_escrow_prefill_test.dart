import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_escrow_prefill.dart';

/// Escrow prefill validation for a Marketplace listing: only verified,
/// complete data is handed to the existing Add-Order form; anything missing
/// or mismatching is refused (no invented values).
void main() {
  const seller = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const buyer = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

  Listing listing({
    String id = 'l-1',
    int priceSats = 250000,
    String? fiatCode = 'EUR',
    double? fiatAmount = 120,
    String? sellerPubkey = seller,
    String title = 'Golf 4',
  }) =>
      Listing(
        id: id,
        title: title,
        description: 'Opis',
        category: 'Vehicles & Parts',
        priceSats: priceSats,
        fiatCode: fiatCode,
        fiatAmount: fiatAmount,
        sellerPubkey: sellerPubkey,
      );

  test('valid listing builds the escrow prefill (captured fiat price)', () {
    final r = buildEscrowPrefill(
      listing: listing(),
      expectedListingId: 'l-1',
      expectedSellerPubkey: seller,
      buyerPubkey: buyer,
    );
    expect(r.isOk, isTrue);
    final p = r.prefill!;
    expect(p.listingId, 'l-1');
    expect(p.sellerPubkey, seller);
    expect(p.priceSats, 250000);
    expect(p.fiatCode, 'EUR');
    expect(p.fiatAmount, 120);
    expect(p.title, 'Golf 4');
  });

  test('prefill converts to the Add-Order extra map (buy order, listing)',
      () {
    final p = buildEscrowPrefill(
      listing: listing(),
      expectedListingId: 'l-1',
      expectedSellerPubkey: seller,
      buyerPubkey: buyer,
    ).prefill!;
    final extra = p.toAddOrderExtra();
    expect(extra['orderType'], 'buy');
    final mp = extra['marketplaceListing'] as Map<String, dynamic>;
    expect(mp['listingId'], 'l-1');
    expect(mp['sellerPubkey'], seller);
    expect(mp['priceSats'], 250000);
    expect(mp['fiatCode'], 'EUR');
    expect(mp['fiatAmount'], 120);
  });

  test('no captured fiat price: derived from the exchange rate (rounded)', () {
    final r = buildEscrowPrefill(
      listing: listing(fiatCode: null, fiatAmount: null, priceSats: 250000),
      expectedListingId: 'l-1',
      expectedSellerPubkey: seller,
      buyerPubkey: buyer,
      fallbackFiatCode: 'EUR',
      exchangeRate: 80000, // EUR per BTC -> 250000/1e8*80000 = 200
    );
    expect(r.isOk, isTrue);
    expect(r.prefill!.fiatCode, 'EUR');
    expect(r.prefill!.fiatAmount, 200);
  });

  test('no fiat price and no rate: refused (no invented amounts)', () {
    final r = buildEscrowPrefill(
      listing: listing(fiatCode: null, fiatAmount: null),
      expectedListingId: 'l-1',
      expectedSellerPubkey: seller,
      buyerPubkey: buyer,
    );
    expect(r.isOk, isFalse);
    expect(r.error, EscrowPrefillError.noFiatPrice);
  });

  test('rounding to zero whole fiat units is refused', () {
    final r = buildEscrowPrefill(
      listing: listing(fiatCode: null, fiatAmount: null, priceSats: 100),
      expectedListingId: 'l-1',
      expectedSellerPubkey: seller,
      buyerPubkey: buyer,
      fallbackFiatCode: 'EUR',
      exchangeRate: 10000, // 100 sats -> ~0.01 EUR -> rounds to 0
    );
    expect(r.isOk, isFalse);
    expect(r.error, EscrowPrefillError.noFiatPrice);
  });

  test('missing or non-positive sats price is refused', () {
    expect(
      buildEscrowPrefill(
        listing: listing(priceSats: 0),
        expectedListingId: 'l-1',
        expectedSellerPubkey: seller,
        buyerPubkey: buyer,
      ).error,
      EscrowPrefillError.noPrice,
    );
    expect(
      buildEscrowPrefill(
        listing: listing(priceSats: -5),
        expectedListingId: 'l-1',
        expectedSellerPubkey: seller,
        buyerPubkey: buyer,
      ).error,
      EscrowPrefillError.noPrice,
    );
  });

  test('missing seller pubkey is refused', () {
    final r = buildEscrowPrefill(
      listing: listing(sellerPubkey: null),
      expectedListingId: 'l-1',
      buyerPubkey: buyer,
    );
    expect(r.isOk, isFalse);
    expect(r.error, EscrowPrefillError.invalidListing);
  });

  test('a different listing or different seller is refused (stale extra)', () {
    expect(
      buildEscrowPrefill(
        listing: listing(id: 'other'),
        expectedListingId: 'l-1',
        expectedSellerPubkey: seller,
        buyerPubkey: buyer,
      ).error,
      EscrowPrefillError.listingMismatch,
    );
    expect(
      buildEscrowPrefill(
        listing: listing(sellerPubkey: buyer),
        expectedListingId: 'l-1',
        expectedSellerPubkey: seller,
        buyerPubkey: buyer,
      ).error,
      EscrowPrefillError.listingMismatch,
    );
  });

  test("the buyer cannot escrow-buy their own listing", () {
    final r = buildEscrowPrefill(
      listing: listing(sellerPubkey: buyer),
      expectedListingId: 'l-1',
      buyerPubkey: buyer,
    );
    expect(r.isOk, isFalse);
    expect(r.error, EscrowPrefillError.ownListing);
  });

  test('seller comparison is case-insensitive', () {
    final r = buildEscrowPrefill(
      listing: listing(sellerPubkey: seller.toUpperCase()),
      expectedListingId: 'l-1',
      expectedSellerPubkey: seller,
      buyerPubkey: buyer,
    );
    expect(r.isOk, isTrue);
  });

  group('Add-Order route extra parsing', () {
    Map<String, dynamic> validExtra() => {
          'orderType': 'buy',
          'marketplaceListing': {
            'listingId': 'l-1',
            'sellerPubkey': seller,
            'title': 'Golf 4',
            'priceSats': 250000,
            'fiatCode': 'EUR',
            'fiatAmount': 120,
          },
        };

    test('a valid marketplace extra is parsed for the prefill', () {
      final p = parseMarketplaceAddOrderPrefill(validExtra());
      expect(p, isNotNull);
      expect(p!.listingId, 'l-1');
      expect(p.priceSats, 250000);
      expect(p.fiatCode, 'EUR');
      expect(p.fiatAmount, 120);
    });

    test('an ordinary AddOrder extra (no marketplaceListing) yields null', () {
      expect(parseMarketplaceAddOrderPrefill(null), isNull);
      expect(parseMarketplaceAddOrderPrefill({'orderType': 'buy'}), isNull);
      expect(parseMarketplaceAddOrderPrefill(<String, dynamic>{}), isNull);
    });

    test('malformed or incomplete prefill is refused (no half-filled form)',
        () {
      Map<String, dynamic> withMp(Map<String, dynamic> mp) => {
            'orderType': 'buy',
            'marketplaceListing': mp,
          };
      expect(parseMarketplaceAddOrderPrefill('not a map'), isNull);
      expect(parseMarketplaceAddOrderPrefill({'marketplaceListing': 'x'}), isNull);
      expect(parseMarketplaceAddOrderPrefill(withMp({'listingId': 'l-1'})), isNull);
      expect(
          parseMarketplaceAddOrderPrefill(withMp({
            'listingId': '',
            'priceSats': 1,
            'fiatCode': 'EUR',
            'fiatAmount': 1,
          })),
          isNull);
      expect(
          parseMarketplaceAddOrderPrefill(withMp({
            'listingId': 'l-1',
            'priceSats': 0,
            'fiatCode': 'EUR',
            'fiatAmount': 1,
          })),
          isNull);
      expect(
          parseMarketplaceAddOrderPrefill(withMp({
            'listingId': 'l-1',
            'priceSats': 10,
            'fiatCode': '',
            'fiatAmount': 1,
          })),
          isNull);
      expect(
          parseMarketplaceAddOrderPrefill(withMp({
            'listingId': 'l-1',
            'priceSats': 10,
            'fiatCode': 'EUR',
            'fiatAmount': 0,
          })),
          isNull);
      expect(
          parseMarketplaceAddOrderPrefill(withMp({
            'listingId': 'l-1',
            'priceSats': '10', // wrong type
            'fiatCode': 'EUR',
            'fiatAmount': 1,
          })),
          isNull);
    });
  });
}
