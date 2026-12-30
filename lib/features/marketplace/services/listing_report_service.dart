import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/listing_report.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_report_store.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_api_client.dart';
import 'package:satonero_mobile/features/marketplace/widgets/report_listing_dialog.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/logger_service.dart';

/// Report a Marketplace listing: pick a reason, optionally explain, review,
/// then send to the operator's moderation queue.
///
/// Everything here is a real action: the draft is validated locally first, the
/// report is NIP-98 authenticated (the reporter is identified by the signed
/// event's pubkey, never by a body field), and the user only sees a success
/// notice when the backend actually accepted it.
///
/// The listing is never removed automatically and the seller is never
/// punished here — a report only records a signal for a human moderator.
Future<void> reportListing(
  BuildContext context,
  WidgetRef ref,
  Listing listing,
) async {
  final l10n = S.of(context)!;
  final privateKey = ref.read(currentUserPrivateKeyProvider);
  final reporter = ref.read(currentUserPublicKeyProvider);

  // Validate the target before opening the dialog: an id that cannot name a
  // real listing is refused outright, not sent anywhere.
  if (!isValidListingIdForReport(listing.id.trim())) {
    _showNotice(context, l10n.marketReportInvalidListing);
    return;
  }
  if (reporter != null &&
      listing.sellerPubkey != null &&
      reporter.toLowerCase() == listing.sellerPubkey!.toLowerCase()) {
    _showNotice(context, l10n.marketOwnListingNotice);
    return;
  }
  if (privateKey == null || privateKey.isEmpty) {
    _showNotice(context, l10n.marketReportNeedKeys);
    return;
  }

  final api = ref.read(promotionApiClientProvider);
  if (!api.isConfigured) {
    _showNotice(context, l10n.marketReportUnavailable);
    return;
  }

  final store = ref.read(listingReportStoreProvider);
  if (await store.hasReported(listing.id.trim())) {
    if (!context.mounted) return;
    _showNotice(context, l10n.marketReportAlreadyReported);
    return;
  }
  if (!context.mounted) return;

  final draft = await showReportListingDialog(
    context,
    listingTitle: listing.title,
    listingId: listing.id,
  );
  if (draft == null || !context.mounted) return;

  final validation = buildListingReport(
    listingId: listing.id,
    reason: draft.reason,
    rawExplanation: draft.explanation,
    reporterPubkey: reporter,
    sellerPubkey: listing.sellerPubkey,
  );
  if (!validation.isOk) {
    final err = validation.error;
    _showNotice(
      context,
      err == ListingReportError.explanationTooLong
          ? l10n.marketReportExplanationTooLong
          : err == ListingReportError.ownListing
              ? l10n.marketOwnListingNotice
              : l10n.marketReportInvalidListing,
    );
    return;
  }
  final report = validation.report!;

  try {
    await api.submitReport(
      privateKey: privateKey,
      listingId: report.listingId,
      reason: report.reason.wireValue,
      explanation: report.explanation,
    );
    await store.markReported(report.listingId);
    if (!context.mounted) return;
    _showNotice(context, l10n.marketReportSent);
  } on PromotionApiException catch (e) {
    if (!context.mounted) return;
    if (e.statusCode == 409) {
      // The backend already has this pubkey's report for this listing.
      await store.markReported(report.listingId);
      if (!context.mounted) return;
      _showNotice(context, l10n.marketReportAlreadyReported);
    } else if (e.statusCode == 429) {
      _showNotice(context, l10n.marketReportRateLimited);
    } else {
      _showNotice(context, l10n.marketReportFailed);
    }
  } catch (e) {
    logger.w('Marketplace: listing report failed: $e');
    if (!context.mounted) return;
    _showNotice(context, l10n.marketReportFailed);
  }
}

void _showNotice(BuildContext context, String message) {
  final colors = AppTheme.colors(context);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(color: colors.textPrimary),
        ),
        backgroundColor: colors.cardBackground,
      ),
    );
}
