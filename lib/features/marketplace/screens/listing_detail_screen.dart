import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/marketplace_actions.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_order_link_repository.dart';
import 'package:satonero_mobile/features/order/screens/add_order_screen.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import '../widgets/listing_gallery.dart';

class ListingDetailScreen extends ConsumerWidget {
  final Listing listing;

  const ListingDetailScreen({super.key, required this.listing});

  bool _isMine(WidgetRef ref) {
    final me = ref.watch(currentUserPublicKeyProvider);
    return me != null && listing.sellerPubkey == me;
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final privateKey = ref.read(currentUserPrivateKeyProvider);
    final me = ref.read(currentUserPublicKeyProvider);
    if (privateKey == null || me == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.of(context).marketDeleteListingTitle),
        content: Text(S.of(context).marketDeleteListingBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(S.of(context).cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(S.of(context).delete),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await ref.read(listingServiceProvider).deleteListing(
            privateKey: privateKey,
            listingId: listing.id,
            sellerPubkey: me,
          );
      ref.read(listingsStateProvider.notifier).state =
          ref.read(listingsStateProvider).copyWith(
                listings: ref
                    .read(listingsStateProvider)
                    .listings
                    .where((l) => l.id != listing.id)
                    .toList(),
              );
      if (context.mounted) context.pop();
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context).marketDeleteListingError)),
        );
      }
    }
  }

  Future<void> _openEscrow(BuildContext context, WidgetRef ref) async {
    // The existing Add Order flow is reused; the listing id is remembered so
    // the resulting order can be linked back to this listing.
    await context.push('/add_order', extra: listing);
  }

  Future<void> _contactSeller(BuildContext context, WidgetRef ref) async {
    // Marketplace chat goes through the existing trade chat once an order
    // exists. With no order yet, the buyer is offered Open Escrow first.
    await _openEscrow(context, ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppTheme.colors(context);
    final isMine = _isMine(ref);

    return Scaffold(
      backgroundColor: colors.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: colors.scaffoldBackground,
        foregroundColor: colors.textPrimary,
        title: Text(S.of(context).marketListingTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.share_outlined),
            onPressed: () => shareListing(context, listing),
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'report') reportListing(context, listing);
              if (value == 'edit' && isMine) {
                context.push('/listing/edit', extra: listing);
              }
              if (value == 'delete' && isMine) _delete(context, ref);
            },
            itemBuilder: (_) => [
              if (isMine)
                PopupMenuItem(
                  value: 'edit',
                  child: Text(S.of(context).marketEditListing),
                ),
              if (isMine)
                PopupMenuItem(
                  value: 'delete',
                  child: Text(S.of(context).marketDeleteListing),
                ),
              if (!isMine)
                PopupMenuItem(
                  value: 'report',
                  child: Text(S.of(context).marketReportListing),
                ),
            ],
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListingGallery(photoUrls: listing.photoUrls),
            const SizedBox(height: 16),
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: colors.accent.withOpacity(0.15),
                    border: Border.all(color: colors.accent.withOpacity(0.5)),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    listing.category,
                    style: TextStyle(
                      color: colors.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  '${S.of(context).marketListingId} #${listing.id}',
                  style: TextStyle(color: colors.textSubtle),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              listing.title,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.cardBackground,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.divider),
              ),
              child: Row(
                children: [
                  Text(
                    '${listing.priceSats} sats',
                    style: TextStyle(
                      color: colors.accent,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (listing.fiatAmount != null)
                    Text(
                      '~ ${listing.fiatCode ?? ''} ${listing.fiatAmount!.toStringAsFixed(2)}',
                      style: TextStyle(color: colors.textSubtle),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              S.of(context).marketDescription,
              style: TextStyle(
                color: colors.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              listing.description,
              style: TextStyle(color: colors.textPrimary, height: 1.3),
            ),
            if (listing.location != null && listing.location!.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                S.of(context).marketLocation,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(listing.location!,
                  style: TextStyle(color: colors.textPrimary)),
            ],
            if (listing.url != null && listing.url!.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                S.of(context).marketWebsite,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(listing.url!,
                  style: TextStyle(color: colors.accent)),
            ],
            const SizedBox(height: 24),
            if (listing.sellerName != null || listing.sellerPubkey != null) ...[
              Text(
                S.of(context).marketSeller,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                listing.sellerName ?? listing.sellerPubkey!,
                style: TextStyle(color: colors.textPrimary),
              ),
              const SizedBox(height: 24),
            ],
            if (!isMine) ...[
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _contactSeller(context, ref),
                      icon: const Icon(Icons.chat_bubble_outline),
                      label: Text(S.of(context).marketContactSeller),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _openEscrow(context, ref),
                      icon: const Icon(Icons.lock_outline),
                      label: Text(S.of(context).marketOpenEscrow),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                S.of(context).marketEscrowDisclaimer,
                style: TextStyle(color: colors.textSubtle, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
