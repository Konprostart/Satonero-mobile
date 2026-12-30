import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/models/listing_report.dart';

/// Phase 4A: Report Listing validation and draft model.
///
/// Everything is validated client-side before a request is made, so an invalid
/// listing id, an over-long explanation or a self-report is refused locally
/// with a precise error instead of producing a fake success.
void main() {
  const listingId = '9a7e1d3c-1111-4a2b-8c3d-000000000002';
  const seller = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const reporter = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

  group('report reason categories', () {
    test('the six expected categories exist with stable wire values', () {
      expect(ListingReportReason.values.length, 6);
      expect(ListingReportReason.values.map((r) => r.wireValue).toList(), [
        'scam_fraud',
        'fake_misleading',
        'prohibited_item',
        'harassment_abusive',
        'spam',
        'other',
      ]);
    });

    test('wire values round-trip and unknown ones are refused', () {
      expect(ListingReportReason.fromWire('scam_fraud'),
          ListingReportReason.scamFraud);
      expect(ListingReportReason.fromWire('other'),
          ListingReportReason.other);
      expect(ListingReportReason.fromWire('nope'), isNull);
      expect(ListingReportReason.fromWire(null), isNull);
      expect(ListingReportReason.fromWire(''), isNull);
    });
  });

  group('listing id validation', () {
    test('accepts a server-issued uuid listing id', () {
      expect(isValidListingIdForReport(listingId), isTrue);
    });

    test('refuses an empty, uppercase, padded or over-long id', () {
      expect(isValidListingIdForReport(''), isFalse);
      expect(isValidListingIdForReport('  '), isFalse);
      expect(isValidListingIdForReport('ID'), isFalse);
      expect(isValidListingIdForReport('UPPER-case'), isFalse);
      expect(isValidListingIdForReport(' id'), isFalse);
      expect(isValidListingIdForReport('id '), isFalse);
      expect(isValidListingIdForReport('a' * 65), isFalse);
      expect(isValidListingIdForReport('a/b'), isFalse);
      expect(isValidListingIdForReport('a b'), isFalse);
    });
  });

  group('buildListingReport', () {
    test('a valid report is accepted and the explanation is trimmed', () {
      final v = buildListingReport(
        listingId: listingId,
        reason: ListingReportReason.scamFraud,
        rawExplanation: '  Please pay outside the app  ',
        reporterPubkey: reporter,
        sellerPubkey: seller,
      );
      expect(v.isOk, isTrue);
      expect(v.report!.listingId, listingId);
      expect(v.report!.reason, ListingReportReason.scamFraud);
      expect(v.report!.explanation, 'Please pay outside the app');
    });

    test('the explanation is optional (empty or whitespace only is fine)', () {
      final v = buildListingReport(
        listingId: listingId,
        reason: ListingReportReason.spam,
        rawExplanation: '   ',
        reporterPubkey: reporter,
      );
      expect(v.isOk, isTrue);
      expect(v.report!.explanation, '');
      expect(v.report!.hasExplanation, isFalse);
    });

    test('an invalid listing id is refused', () {
      final v = buildListingReport(
        listingId: 'BAD ID',
        reason: ListingReportReason.other,
        reporterPubkey: reporter,
      );
      expect(v.isOk, isFalse);
      expect(v.error, ListingReportError.invalidListingId);
    });

    test('a missing listing id is refused', () {
      final v = buildListingReport(
        listingId: '   ',
        reason: ListingReportReason.other,
        reporterPubkey: reporter,
      );
      expect(v.isOk, isFalse);
      expect(v.error, ListingReportError.invalidListingId);
    });

    test('an over-long explanation is refused (not truncated)', () {
      final v = buildListingReport(
        listingId: listingId,
        reason: ListingReportReason.fakeOrMisleading,
        rawExplanation: 'x' * (kListingReportMaxExplanationChars + 1),
        reporterPubkey: reporter,
      );
      expect(v.isOk, isFalse);
      expect(v.error, ListingReportError.explanationTooLong);
    });

    test('an explanation exactly at the limit is accepted', () {
      final v = buildListingReport(
        listingId: listingId,
        reason: ListingReportReason.fakeOrMisleading,
        rawExplanation: 'x' * kListingReportMaxExplanationChars,
        reporterPubkey: reporter,
      );
      expect(v.isOk, isTrue);
    });

    test('the seller cannot report their own listing (case-insensitive)', () {
      final v = buildListingReport(
        listingId: listingId,
        reason: ListingReportReason.other,
        reporterPubkey: seller.toUpperCase(),
        sellerPubkey: seller,
      );
      expect(v.isOk, isFalse);
      expect(v.error, ListingReportError.ownListing);
    });

    test('a reporter different from the seller is accepted', () {
      final v = buildListingReport(
        listingId: listingId,
        reason: ListingReportReason.harassmentAbusive,
        reporterPubkey: reporter,
        sellerPubkey: seller,
      );
      expect(v.isOk, isTrue);
    });
  });
}
