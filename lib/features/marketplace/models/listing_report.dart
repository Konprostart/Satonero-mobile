/// Reason categories a buyer can pick when reporting a Marketplace listing.
///
/// The wire value (the `reason` sent to the backend) is deliberately stable
/// and language-independent; the UI localises a label per enum value.
enum ListingReportReason {
  scamFraud('scam_fraud'),
  fakeOrMisleading('fake_misleading'),
  prohibitedItem('prohibited_item'),
  harassmentAbusive('harassment_abusive'),
  spam('spam'),
  other('other');

  /// Stable value stored by the backend and sent over the wire.
  final String wireValue;

  const ListingReportReason(this.wireValue);

  static ListingReportReason? fromWire(String? value) {
    for (final r in ListingReportReason.values) {
      if (r.wireValue == value) return r;
    }
    return null;
  }
}

/// Maximum length of the optional free-text explanation, in characters.
const int kListingReportMaxExplanationChars = 500;

/// Minimum usable listing id length. The backend accepts ids up to 64 chars
/// from the charset below; an id outside it could never name a real listing.
const int kListingReportMaxListingIdLength = 64;

/// Curated listing ids are server-issued (uuid v4) or the hex event id of an
/// older relay-published listing, so the accepted alphabet is small.
final RegExp _listingIdPattern = RegExp(r'^[a-z0-9_-]+$');

/// True when [listingId] is a syntactically valid Marketplace listing id.
///
/// Mirrors the backend's `valid_listing_id`: non-empty, at most 64 chars,
/// lowercase ascii letters / digits / `-` / `_` only. Anything else is refused
/// before any request is made, so a report can never be addressed to an id
/// that does not identify a real listing.
bool isValidListingIdForReport(String listingId) {
  if (listingId.isEmpty) return false;
  if (listingId.length > kListingReportMaxListingIdLength) return false;
  return _listingIdPattern.hasMatch(listingId);
}

/// A validated, ready-to-send listing report.
class ListingReport {
  /// Stable listing id, validated by [isValidListingIdForReport].
  final String listingId;

  /// Required reason category.
  final ListingReportReason reason;

  /// Optional free-text explanation, already trimmed and length-checked.
  final String explanation;

  const ListingReport({
    required this.listingId,
    required this.reason,
    required this.explanation,
  });

  bool get hasExplanation => explanation.isNotEmpty;
}

/// Why a report was refused before sending. The UI shows the matching message
/// and never pretends the report was sent.
enum ListingReportError {
  /// Missing or syntactically invalid listing id.
  invalidListingId,

  /// The reporter is the listing's own seller (no self-reporting).
  ownListing,

  /// The explanation is longer than [kListingReportMaxExplanationChars].
  explanationTooLong,
}

/// Result of validating a report draft.
class ListingReportValidation {
  final ListingReport? report;
  final ListingReportError? error;

  const ListingReportValidation.ok(ListingReport this.report) : error = null;
  const ListingReportValidation.failed(ListingReportError this.error)
      : report = null;

  bool get isOk => report != null;
}

/// Validates a report draft the same way the backend will, so the user gets a
/// precise message instead of a server error.
///
/// [rawExplanation] is trimmed; an all-whitespace explanation becomes empty
/// (allowed, it is optional). [reporterPubkey] / [sellerPubkey] (when known)
/// are compared case-insensitively so a seller can never report their own
/// listing.
ListingReportValidation buildListingReport({
  required String listingId,
  required ListingReportReason reason,
  String rawExplanation = '',
  String? reporterPubkey,
  String? sellerPubkey,
}) {
  final id = listingId.trim();
  if (!isValidListingIdForReport(id)) {
    return const ListingReportValidation.failed(
        ListingReportError.invalidListingId);
  }

  final reporter = (reporterPubkey ?? '').trim().toLowerCase();
  final seller = (sellerPubkey ?? '').trim().toLowerCase();
  if (reporter.isNotEmpty && seller.isNotEmpty && reporter == seller) {
    return const ListingReportValidation.failed(
        ListingReportError.ownListing);
  }

  final explanation = rawExplanation.trim();
  if (explanation.length > kListingReportMaxExplanationChars) {
    return const ListingReportValidation.failed(
        ListingReportError.explanationTooLong);
  }

  return ListingReportValidation.ok(ListingReport(
    listingId: id,
    reason: reason,
    explanation: explanation,
  ));
}
