import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:share_plus/share_plus.dart';

/// Adds a seller's freshly published listing to the on-screen list without
/// waiting for the relay round-trip.
class ListingPublishNotifier {
  final Ref ref;
  ListingPublishNotifier(this.ref);

  void addLocal(Listing listing) {
    final notifier = ref.read(listingsStateProvider.notifier);
    final current = ref.read(listingsStateProvider).listings;
    notifier.state = notifier.state.copyWith(
      listings: [
        listing,
        ...current.where((l) => l.id != listing.id),
      ],
    );
  }
}

final listingPublishNotifierProvider = Provider<ListingPublishNotifier>((
  ref,
) =>
    ListingPublishNotifier(ref));

/// Share action for a listing id (long-press on card / Share button).
Future<void> shareListing(BuildContext context, Listing listing) async {
  final text =
      '${listing.title} - ${listing.priceSats} sats | Listing #${listing.id} - Satonero Marketplace';
  try {
    await Share.share(text, subject: listing.title);
  } catch (_) {
    // Sharing is best-effort.
  }
}

/// Report action stub: opens a dialog with instructions to contact support
/// (no server endpoint exists in this phase).
Future<void> reportListing(BuildContext context, Listing listing) async {
  final colors = AppTheme.colors(context);
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: colors.cardBackground,
      title: Text(
        S.of(context).marketReportListingTitle,
        style: TextStyle(color: colors.textPrimary),
      ),
      content: Text(
        S.of(context).marketReportListingBody(listing.id),
        style: TextStyle(color: colors.textSecondary),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}
