import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/marketplace_actions.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_categories.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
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
        title: Text(S.of(context)!.marketDeleteListingTitle),
        content: Text(S.of(context)!.marketDeleteListingBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(S.of(context)!.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(S.of(context)!.delete),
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
      ref.read(listingsStateProvider.notifier).removeLocal(listing.id);
      if (context.mounted) context.pop();
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context)!.marketDeleteListingError)),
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

  String _attrLabel(BuildContext context, String key) {
    for (final f in marketplaceFields(listing.category)) {
      if (f.key == key) return f.label;
    }
    return key;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppTheme.colors(context);
    final isMine = _isMine(ref);

    // Informational fiat equivalent from the live exchange rate; falls back to
    // the value captured when the listing was published.
    final fiatCode = ref.watch(marketplaceFiatCodeProvider);
    final rate = ref.watch(exchangeRateProvider(fiatCode)).asData?.value;
    final double? approxFiat = (rate != null && rate > 0)
        ? listing.priceSats / 100000000 * rate
        : listing.fiatAmount;
    final approxCode = (rate != null && rate > 0)
        ? fiatCode
        : (listing.fiatCode ?? fiatCode);

    return Scaffold(
      backgroundColor: colors.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: colors.scaffoldBackground,
        foregroundColor: colors.textPrimary,
        title: Text(S.of(context)!.marketListingTitle),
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
                  child: Text(S.of(context)!.marketEditListing),
                ),
              if (isMine)
                PopupMenuItem(
                  value: 'delete',
                  child: Text(S.of(context)!.marketDeleteListing),
                ),
              if (!isMine)
                PopupMenuItem(
                  value: 'report',
                  child: Text(S.of(context)!.marketReportListing),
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
                    color: colors.accent.withValues(alpha: 0.15),
                    border: Border.all(color: colors.accent.withValues(alpha: 0.5)),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    listing.subcategory == null
                        ? listing.category
                        : '${listing.category} · ${listing.subcategory}',
                    style: TextStyle(
                      color: colors.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  '${S.of(context)!.marketListingId} #${listing.id}',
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
                  if (approxFiat != null)
                    Text(
                      '≈ $approxCode ${approxFiat.toStringAsFixed(2)}',
                      style: TextStyle(color: colors.textSubtle),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              S.of(context)!.marketDescription,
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
            if (listing.attributes.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                S.of(context)!.marketExtraFields,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              for (final e in listing.attributes.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_attrLabel(context, e.key)}: ',
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          e.value,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            if (listing.location != null && listing.location!.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                S.of(context)!.marketLocation,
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
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.cardBackground,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.divider),
                ),
                child: Row(
                  children: [
                    Icon(Icons.link, color: colors.accent, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            S.of(context)!.marketWebsiteOrReferences,
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            listing.url!,
                            style: TextStyle(color: colors.accent, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: S.of(context)!.marketCopy,
                      icon: Icon(Icons.copy, size: 18, color: colors.textSecondary),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: listing.url!));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(S.of(context)!.marketCopied),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 24),
            if (listing.sellerName != null || listing.sellerPubkey != null) ...[
              // Seller Reputation panel (matches the Bro listing detail).
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.cardBackground,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.divider),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.star, color: colors.accent, size: 18),
                        const SizedBox(width: 8),
                        Text(
                          S.of(context)!.marketSellerReputation,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          S.of(context)!.marketNoReviews,
                          style: TextStyle(
                            color: colors.textSubtle,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      S.of(context)!.marketNoReviewsYet,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.cardBackground,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.divider),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: colors.accent.withValues(alpha: 0.15),
                      child: Icon(Icons.person, color: colors.accent, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            listing.sellerName ?? listing.sellerPubkey!,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (listing.sellerPubkey != null &&
                              listing.sellerName != null)
                            Text(
                              listing.sellerPubkey!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.textSubtle,
                                fontSize: 11,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (listing.sellerPubkey != null)
                      IconButton(
                        tooltip: S.of(context)!.marketCopy,
                        icon: Icon(Icons.copy,
                            size: 18, color: colors.textSecondary),
                        onPressed: () {
                          Clipboard.setData(
                              ClipboardData(text: listing.sellerPubkey!));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(S.of(context)!.marketCopied),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (!isMine) ...[
              const SizedBox(height: 8),
              // Disclaimer box (Bro-style, red outline)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.danger.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: colors.danger.withValues(alpha: 0.5),
                  ),
                ),
                child: Text(
                  S.of(context)!.marketEscrowDisclaimer,
                  style: TextStyle(color: colors.danger, fontSize: 12),
                ),
              ),
              const SizedBox(height: 14),
              // Primary action: Contact seller
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _contactSeller(context, ref),
                  icon: const Icon(Icons.chat_bubble),
                  label: Text(S.of(context)!.marketContactSeller),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Pay with Lightning (opens the existing order/escrow flow)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _openEscrow(context, ref),
                  icon: const Icon(Icons.bolt),
                  label: Text(S.of(context)!.marketPayWithLightning),
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.sell,
                    foregroundColor: colors.onSell,
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: () => shareListing(context, listing),
                    icon: const Icon(Icons.share, size: 18),
                    label: Text(S.of(context)!.marketShare),
                  ),
                  const SizedBox(width: 16),
                  TextButton.icon(
                    onPressed: () => reportListing(context, listing),
                    icon: Icon(Icons.flag_outlined,
                        size: 18, color: colors.danger),
                    label: Text(
                      S.of(context)!.marketReport,
                      style: TextStyle(color: colors.danger),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
