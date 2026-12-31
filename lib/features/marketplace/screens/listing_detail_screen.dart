import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/marketplace_actions.dart';
import 'package:satonero_mobile/features/marketplace/marketplace_localization.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_categories.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_report_service.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_escrow_prefill.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_rating_store.dart';
import 'package:satonero_mobile/features/marketplace/services/seller_reputation_service.dart';
import 'package:satonero_mobile/features/marketplace/widgets/pay_with_lightning_sheet.dart';
import 'package:satonero_mobile/features/marketplace/widgets/rate_seller_dialog.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/data/models/enums/status.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import '../widgets/listing_gallery.dart';

class ListingDetailScreen extends ConsumerStatefulWidget {
  final String listingId;

  /// Optional preloaded listing (fast path from the grid). When null the
  /// screen resolves the id from the loaded listings, then via Nostr.
  final Listing? listing;

  const ListingDetailScreen({
    super.key,
    required this.listingId,
    this.listing,
  });

  @override
  ConsumerState<ListingDetailScreen> createState() =>
      _ListingDetailScreenState();
}

class _ListingDetailScreenState extends ConsumerState<ListingDetailScreen> {
  Listing? _listing;
  bool _loading = false;
  bool _notFound = false;

  @override
  void initState() {
    super.initState();
    _listing = widget.listing;
    if (_listing == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _resolve());
    }
  }

  Future<void> _resolve() async {
    final loaded = ref
        .read(listingsStateProvider)
        .listings
        .where((l) => l.id == widget.listingId)
        .toList();
    if (loaded.isNotEmpty) {
      if (mounted) setState(() => _listing = loaded.first);
      return;
    }
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final fetched =
          await ref.read(listingServiceProvider).fetchListing(widget.listingId);
      if (!mounted) return;
      setState(() {
        _listing = fetched;
        _loading = false;
        _notFound = fetched == null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _notFound = true;
      });
    }
  }

  Listing get listing => _listing!;

  /// Ownership is decided from the listing's own author key (the Nostr event
  /// `pubkey` of the relay copy, or the cached copy that now stores it) and
  /// the authenticated user's public key — never from a local "mine" flag.
  bool _isMine(WidgetRef ref) {
    final me = ref.watch(currentUserPublicKeyProvider)?.toLowerCase();
    final seller = _listing?.sellerPubkey?.toLowerCase();
    return me != null && seller != null && seller == me;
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

  /// Opens the Marketplace-only DM conversation with the seller (NIP-44
  /// encrypted kind-14 events). The trade chat stays untouched.
  Future<void> _openChat(BuildContext context, {String? initialText}) async {
    final peer = listing.sellerPubkey;
    if (peer == null || peer.isEmpty) return;
    await context.push(
      '/marketplace_chat/$peer',
      extra: {'listing': listing, 'initialText': initialText},
    );
  }

  Future<void> _contactSeller(BuildContext context) async {
    await _openChat(context);
  }

  Future<void> _payWithLightning(BuildContext context) async {
    final fiatCode = ref.read(marketplaceFiatCodeProvider);
    final rate = ref.read(exchangeRateProvider(fiatCode)).asData?.value;
    final String? fiatText = (rate != null && rate > 0)
        ? '≈ $fiatCode ${(listing.priceSats / 100000000 * rate).toStringAsFixed(2)}'
        : (listing.fiatAmount != null
            ? '≈ ${listing.fiatCode ?? fiatCode} ${listing.fiatAmount!.toStringAsFixed(2)}'
            : null);

    final mode = await showPayWithLightningSheet(
      context,
      productTitle: listing.title,
      sellerName: _displayName(),
      sats: listing.priceSats,
      fiatText: fiatText,
    );
    if (mode == null || !context.mounted) return;

    if (mode == MarketplacePayMode.escrow) {
      await _startEscrowPurchase(context);
    } else {
      // Direct: no escrow. The seller sends the Lightning invoice in chat and
      // the buyer pays it; the app starts that conversation pre-filled.
      await _openChat(
        context,
        initialText: S.of(context)!.marketDirectBuyMessage(
          listing.title,
          listing.priceSats.toString(),
        ),
      );
    }
  }

  /// "With Escrow": verify the listing data against the relays, show the buyer
  /// exactly what will be handed to the existing escrow Add-Order form, and
  /// only navigate when the user confirms. Nothing is submitted here.
  Future<void> _startEscrowPurchase(BuildContext context) async {
    final l10n = S.of(context)!;
    final buyer = ref.read(currentUserPublicKeyProvider);
    final fallbackCode = ref.read(marketplaceFiatCodeProvider);
    final rate = ref.read(exchangeRateProvider(fallbackCode)).asData?.value;

    // Never trust the navigation extra alone: re-fetch the listing event from
    // the relays and verify the author/price before prefilling anything.
    Listing? fresh;
    try {
      fresh = await ref
          .read(listingServiceProvider)
          .fetchListing(listing.id)
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      logger.w('Marketplace: escrow listing verification failed: $e');
    }
    if (!context.mounted) return;

    EscrowPrefillResult result;
    if (fresh == null) {
      result = const EscrowPrefillResult.failed(EscrowPrefillError.invalidListing);
    } else {
      result = buildEscrowPrefill(
        listing: fresh,
        expectedListingId: listing.id,
        expectedSellerPubkey: listing.sellerPubkey,
        buyerPubkey: buyer,
        fallbackFiatCode: fallbackCode,
        exchangeRate: rate,
      );
    }
    if (!result.isOk) {
      final err = result.error;
      final message = err == EscrowPrefillError.noFiatPrice
          ? l10n.marketEscrowPrefillNoFiat
          : err == EscrowPrefillError.ownListing
              ? l10n.marketOwnListingNotice
              : l10n.marketEscrowPrefillFailed;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
      return;
    }
    final prefill = result.prefill!;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.colors(ctx).cardBackground,
        title: Text(
          l10n.marketEscrowReviewTitle,
          style: TextStyle(color: AppTheme.colors(ctx).textPrimary),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _escrowReviewRow(ctx, l10n.marketEscrowReviewProduct, prefill.title),
            _escrowReviewRow(
                ctx, l10n.marketEscrowReviewSeller, _displayName()),
            _escrowReviewRow(ctx, l10n.marketEscrowReviewSats,
                '${prefill.priceSats} sats'),
            _escrowReviewRow(ctx, l10n.marketEscrowReviewFiat,
                '${prefill.fiatAmount} ${prefill.fiatCode}'),
            const SizedBox(height: 10),
            Text(
              l10n.marketEscrowReviewNote,
              style: TextStyle(color: AppTheme.colors(ctx).textSubtle, fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.marketEscrowReviewCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.marketEscrowReviewContinue),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    await context.push('/add_order', extra: prefill.toAddOrderExtra());
  }

  Widget _escrowReviewRow(BuildContext context, String label, String value) {
    final colors = AppTheme.colors(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label,
                style: TextStyle(color: colors.textSecondary, fontSize: 12)),
          ),
          Expanded(
            child: Text(value,
                style: TextStyle(color: colors.textPrimary, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  /// Most recent completed trade with [sellerPubkey], if any. The only real
  /// purchase this account has with that seller — the anchor for rating.
  String? _completedOrderWithSeller(String sellerPubkey) {
    try {
      final sessions = ref.read(sessionNotifierProvider);
      for (final s in sessions) {
        final id = s.orderId;
        if (id == null) continue;
        if (s.peer?.publicKey != sellerPubkey) continue;
        try {
          final st = ref.read(orderNotifierProvider(id)).status;
          if (st == Status.success ||
              st == Status.settledHoldInvoice ||
              st == Status.settledByAdmin ||
              st == Status.completedByAdmin) {
            return id;
          }
        } catch (_) {
          // order not loaded in this session
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> _rateSeller(BuildContext context) async {
    final me = ref.read(currentUserPublicKeyProvider);
    final seller = listing.sellerPubkey;
    if (me == null || seller == null || seller.isEmpty) return;

    if (seller.toLowerCase() == me.toLowerCase()) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppTheme.colors(ctx).cardBackground,
          title: Text(
            S.of(ctx)!.marketRateSeller,
            style: TextStyle(color: AppTheme.colors(ctx).textPrimary),
          ),
          content: Text(
            S.of(ctx)!.marketRateOwnListing,
            style: TextStyle(color: AppTheme.colors(ctx).textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    final orderId = _completedOrderWithSeller(seller);
    if (orderId == null) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppTheme.colors(ctx).cardBackground,
          title: Text(
            S.of(ctx)!.marketRateSeller,
            style: TextStyle(color: AppTheme.colors(ctx).textPrimary),
          ),
          content: Text(
            S.of(ctx)!.marketRateNeedsTrade,
            style: TextStyle(color: AppTheme.colors(ctx).textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    final result = await showRateSellerDialog(context, sellerName: _displayName());
    if (result == null || !context.mounted) return;

    final privateKey = ref.read(currentUserPrivateKeyProvider);
    if (privateKey == null || privateKey.isEmpty) {
      _showRateNotice(context, S.of(context)!.marketRateNeedKeys);
      return;
    }

    // Backend-authoritative rating: the backend verifies the order is a
    // completed Satonero Order and that this user is one of its participants,
    // and it anchors one rating per order per participant. The client never
    // sends a ratee pubkey — the backend derives the counterparty.
    final outcome = await ref.read(sellerRatingServiceProvider).submit(
          privateKey: privateKey,
          orderId: orderId,
          rating: result.mostroRating,
        );
    if (!context.mounted) return;
    switch (outcome) {
      case SellerRatingOutcome.recorded:
        // Existing Mostro rating on the real completed order (1..5): this is
        // the protocol-level rating (protected flow), kept unchanged.
        try {
          await ref
              .read(orderNotifierProvider(orderId).notifier)
              .submitRating(result.mostroRating);
        } catch (_) {
          // The marketplace reputation was already recorded by the backend;
          // the protocol rating is a separate, best-effort step.
        }
        // The buyer's own private note stays local (never a public profile).
        await ref.read(marketplaceRatingStoreProvider).add(
              MarketplaceRating(
                sellerPubkey: seller,
                listingId: listing.id,
                serviceScore: result.service,
                productScore: result.product,
                comment: result.comment,
                createdAt: DateTime.now(),
                orderId: orderId,
              ),
            );
        ref.invalidate(sellerRatingsProvider(seller));
        ref.invalidate(sellerReputationProvider(seller));
        if (!context.mounted) return;
        _showRateNotice(context, S.of(context)!.marketRateSubmitted);
        break;
      case SellerRatingOutcome.alreadyRated:
        _showRateNotice(context, S.of(context)!.marketRateAlreadyRated);
        break;
      case SellerRatingOutcome.notParticipant:
        _showRateNotice(context, S.of(context)!.marketRateNotParticipant);
        break;
      case SellerRatingOutcome.orderNotEligible:
        _showRateNotice(context, S.of(context)!.marketRateOrderNotEligible);
        break;
      case SellerRatingOutcome.rateLimited:
        _showRateNotice(context, S.of(context)!.marketRateRateLimited);
        break;
      case SellerRatingOutcome.noKeys:
        _showRateNotice(context, S.of(context)!.marketRateNeedKeys);
        break;
      case SellerRatingOutcome.invalidRating:
      case SellerRatingOutcome.unavailable:
        _showRateNotice(context, S.of(context)!.marketRateFailed);
        break;
    }
  }

  void _showRateNotice(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _displayName() {
    final name = listing.sellerName;
    if (name != null && name.trim().isNotEmpty) return name.trim();
    final pk = listing.sellerPubkey;
    if (pk == null || pk.isEmpty) return 'Anonymous';
    return 'Usuario ${pk.length >= 6 ? pk.substring(0, 6) : pk}';
  }

  String _attrLabel(BuildContext context, String key) {
    final f = findMarketplaceField(listing.category, key);
    if (f != null) return marketplaceFieldLabel(context, f);
    return marketplaceAttributeLabel(listing.category, key);
  }

  String _attrValue(BuildContext context, String key, String value) {
    final f = findMarketplaceField(listing.category, key);
    if (f != null &&
        f.kind == MarketplaceFieldKind.choice &&
        f.options.contains(value)) {
      return marketplaceOptionLabel(context, value);
    }
    return value;
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);

    if (_listing == null) {
      return Scaffold(
        backgroundColor: colors.scaffoldBackground,
        appBar: AppBar(
          backgroundColor: colors.scaffoldBackground,
          foregroundColor: colors.textPrimary,
          title: Text(S.of(context)!.marketListingTitle),
        ),
        body: Center(
          child: _loading
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _notFound
                        ? S.of(context)!.marketListingNotFound
                        : S.of(context)!.marketLoadingListing,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.textSubtle),
                  ),
                ),
        ),
      );
    }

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
              if (value == 'report') reportListing(context, ref, listing);
              if (value == 'edit' && isMine) {
                context.push('/listing/edit', extra: listing);
              }
              if (value == 'delete' && isMine) _delete(context, ref);
              if (value == 'promote' && isMine) {
                context.push('/listing/promote', extra: listing);
              }
            },
            itemBuilder: (_) => [
              if (isMine)
                PopupMenuItem(
                  value: 'edit',
                  child: Text(S.of(context)!.marketEditListing),
                ),
              if (isMine)
                PopupMenuItem(
                  value: 'promote',
                  child: Text(S.of(context)!.marketPromoteListing),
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
                        ? marketplaceCategoryLabel(context, listing.category)
                        : '${marketplaceCategoryLabel(context, listing.category)} · ${marketplaceSubcategoryLabel(context, listing.subcategory!)}',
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
            // Price card (Bro layout): fiat primary, ≈ sats secondary.
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.sell.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.sell.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  Icon(Icons.currency_bitcoin, color: colors.sell, size: 26),
                  const SizedBox(width: 10),
                  // Expanded so a long fiat figure (or a narrow phone) wraps
                  // instead of overflowing the price card.
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (approxFiat != null)
                          Text(
                            '$approxCode ${approxFiat.toStringAsFixed(2)}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.sell,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        Text(
                          '≈ ${listing.priceSats} sats',
                          style: TextStyle(
                            color: colors.textSubtle,
                            fontSize: approxFiat == null ? 18 : 12,
                            fontWeight: approxFiat == null
                                ? FontWeight.w800
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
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
                          _attrValue(context, e.key, e.value),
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
                        // Global, backend-verified reputation (not the
                        // device-local ratings). Shows the average and the
                        // count the Marketplace backend confirms for this
                        // seller pubkey; "0 reviews" when none exist yet.
                        Builder(builder: (_) {
                          final seller = listing.sellerPubkey;
                          final rep = seller == null
                              ? null
                              : ref
                                  .watch(sellerReputationProvider(seller))
                                  .asData
                                  ?.value;
                          final count = rep?.count ?? 0;
                          return Text(
                            count == 0
                                ? S.of(context)!.marketNoReviews
                                : '${rep!.averageLabel} / 5 · ${S.of(context)!.marketReviewsCount(count)}',
                            style: TextStyle(
                              color: colors.textSubtle,
                              fontSize: 12,
                            ),
                          );
                        }),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Builder(builder: (ctx) {
                      final seller = listing.sellerPubkey;
                      final rep = seller == null
                          ? null
                          : ref
                              .watch(sellerReputationProvider(seller))
                              .asData
                              ?.value;
                      if (rep == null || !rep.hasRatings) {
                        return Text(
                          S.of(ctx)!.marketNoReviewsYet,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        );
                      }
                      // Rating distribution: five bars, 5 stars down to 1.
                      final maxCount = rep.distribution.isEmpty
                          ? 1
                          : rep.distribution.fold<int>(
                                  1, (a, b) => b > a ? b : a);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var star = 5; star >= 1; star--)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 12,
                                    child: Text(
                                      '$star',
                                      style: TextStyle(
                                        color: colors.textSecondary,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                  Icon(Icons.star,
                                      size: 11, color: colors.accent),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(3),
                                      child: LinearProgressIndicator(
                                        value:
                                            (rep.distribution[star - 1] / maxCount)
                                                .clamp(0.0, 1.0),
                                        minHeight: 6,
                                        backgroundColor: colors.divider,
                                        color: colors.accent,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  SizedBox(
                                    width: 22,
                                    child: Text(
                                      '${rep.distribution[star - 1]}',
                                      textAlign: TextAlign.right,
                                      style: TextStyle(
                                        color: colors.textSubtle,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 4),
                          Text(
                            S.of(ctx)!.marketVerifiedReminder,
                            style: TextStyle(
                              color: colors.textSubtle,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      );
                    }),
                    // Rate Seller lives in the same section, as on the
                    // reference screen — on every device.
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => _rateSeller(context),
                        icon: const Icon(Icons.star_border, size: 18),
                        label: Text(S.of(context)!.marketRateSeller),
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
                            _displayName(),
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (listing.sellerPubkey != null)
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
            const SizedBox(height: 8),
            // Buyer-facing block below is shown to every viewer (owner
            // included) so the same listing looks the same on every device;
            // owner-only restrictions are applied to the individual actions.
            ...[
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
              // Action block is rendered for every viewer on every device.
              // When the viewer owns the listing the buyer actions stay
              // visible but disabled with an explanation (never a silent
              // hide, never a self-purchase).
              if (isMine || listing.sellerPubkey == null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.cardBackground,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colors.divider),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline,
                          color: colors.textSecondary, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          listing.sellerPubkey == null
                              ? S.of(context)!.marketSellerUnknownNotice
                              : S.of(context)!.marketOwnListingNotice,
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              // Visible owner action: promote this listing into the Featured
              // Slider. Kept out of the overflow menu so the seller can see
              // and reach it straight from the listing.
              if (isMine) ...[
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () =>
                        context.push('/listing/promote', extra: listing),
                    icon: Icon(Icons.star_rounded,
                        size: 18, color: colors.accent),
                    label: Text(S.of(context)!.marketPromoteListing),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              // Primary action: Contact seller
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: isMine || listing.sellerPubkey == null
                      ? null
                      : () => _contactSeller(context),
                  icon: const Icon(Icons.chat_bubble),
                  label: Text(S.of(context)!.marketContactSeller),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Pay with Lightning (existing order/escrow flow)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: isMine || listing.sellerPubkey == null
                      ? null
                      : () => _payWithLightning(context),
                  icon: const Icon(Icons.bolt),
                  label: Text(S.of(context)!.marketPayWithLightning),
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.sell,
                    foregroundColor: colors.onSell,
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ),
              const SizedBox(height: 10),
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
                    onPressed: () => reportListing(context, ref, listing),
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
