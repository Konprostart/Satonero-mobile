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
import 'package:satonero_mobile/features/marketplace/services/marketplace_rating_store.dart';
import 'package:satonero_mobile/features/marketplace/widgets/pay_with_lightning_sheet.dart';
import 'package:satonero_mobile/features/marketplace/widgets/rate_seller_dialog.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/data/models/enums/status.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';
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
      // Existing Satonero Lightning escrow flow — the standard Add Order screen
      // (Mostro), unchanged.
      await context.push('/add_order', extra: listing);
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

    try {
      // Existing Mostro rating on the real completed order (1..5).
      await ref
          .read(orderNotifierProvider(orderId).notifier)
          .submitRating(result.mostroRating);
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
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.of(context)!.marketRateSubmitted)),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.of(context)!.marketRateFailed)),
      );
    }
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
              if (value == 'report') reportListing(context, listing);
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
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (approxFiat != null)
                        Text(
                          '$approxCode ${approxFiat.toStringAsFixed(2)}',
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
                          fontWeight:
                              approxFiat == null ? FontWeight.w800 : FontWeight.w400,
                        ),
                      ),
                    ],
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
                        Builder(builder: (_) {
                          final seller = listing.sellerPubkey;
                          final ratings = seller == null
                              ? const <MarketplaceRating>[]
                              : (ref
                                      .watch(sellerRatingsProvider(seller))
                                      .asData
                                      ?.value ??
                                  const <MarketplaceRating>[]);
                          final count = ratings.length;
                          final avg = count == 0
                              ? null
                              : ratings.fold<double>(
                                      0, (a, r) => a + r.average) /
                                  count;
                          return Text(
                            count == 0
                                ? S.of(context)!.marketNoReviews
                                : '${avg!.toStringAsFixed(1)} / 5 · ${S.of(context)!.marketReviewsCount(count)}',
                            style: TextStyle(
                              color: colors.textSubtle,
                              fontSize: 12,
                            ),
                          );
                        }),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Builder(builder: (_) {
                      final seller = listing.sellerPubkey;
                      final ratings = seller == null
                          ? const <MarketplaceRating>[]
                          : (ref
                                  .watch(sellerRatingsProvider(seller))
                                  .asData
                                  ?.value ??
                              const <MarketplaceRating>[]);
                      if (ratings.isEmpty) {
                        return Text(
                          S.of(context)!.marketNoReviewsYet,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final r in ratings.reversed.take(5))
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    r.average >= 2.5
                                        ? Icons.thumb_up
                                        : r.average >= 1.5
                                            ? Icons.thumbs_up_down
                                            : Icons.thumb_down,
                                    size: 14,
                                    color: colors.textSecondary,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      r.comment.isEmpty
                                          ? S.of(context)!
                                              .marketVerifiedPurchase
                                          : r.comment,
                                      style: TextStyle(
                                        color: colors.textSecondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ],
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
