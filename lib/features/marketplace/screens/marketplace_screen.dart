import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/marketplace_actions.dart';
import 'package:satonero_mobile/features/marketplace/marketplace_localization.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_categories.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_chat_providers.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_registration_store.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/widgets/custom_drawer_overlay.dart';
import 'package:satonero_mobile/shared/widgets/satonero_app_bar.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import '../widgets/density_selector.dart';
import '../widgets/featured_listings_slider.dart';
import '../widgets/listing_card.dart';
import '../widgets/marketplace_filters.dart';
import '../widgets/marketplace_search_field.dart';

class MarketplaceScreen extends ConsumerStatefulWidget {
  const MarketplaceScreen({super.key});

  @override
  ConsumerState<MarketplaceScreen> createState() => _MarketplaceScreenState();
}

class _MarketplaceScreenState extends ConsumerState<MarketplaceScreen> {
  final GlobalKey<MarketplaceSearchFieldState> _searchKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Listing ownership registrations that failed at publish time (backend or
    // relay unavailable) are retried here with the exact same listing id and
    // original event id. Nothing new is published; no duplicate listing is
    // created.
    WidgetsBinding.instance.addPostFrameCallback((_) => _retryPending());
  }

  Future<void> _retryPending() async {
    try {
      final privateKey = ref.read(currentUserPrivateKeyProvider);
      if (privateKey == null) return;
      await ref
          .read(listingRegistrationServiceProvider)
          .retryPending(privateKey);
    } catch (e) {
      logger.w('Marketplace: pending registration retry failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final state = ref.watch(listingsStateProvider);
    final listings = ref.watch(filteredListingsProvider);
    final density = ref.watch(gridDensityProvider);
    final query = ref.watch(listingQueryProvider);
    final category = ref.watch(listingCategoryFilterProvider);
    // Keeps the Marketplace inbox (and its live relay subscription) alive
    // while the Marketplace is open; the trade chat is not involved.
    final inbox = ref.watch(marketplaceInboxProvider);

    return Scaffold(
      backgroundColor: colors.scaffoldBackground,
      appBar: const SatoneroAppBar(),
      body: CustomDrawerOverlay(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              decoration: BoxDecoration(
                color: colors.scaffoldBackground,
                border: Border(
                  bottom: BorderSide(color: colors.divider, width: 0.5),
                ),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          S.of(context)!.marketplace,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          // Marketplace inbox with the unread counter.
                          Stack(
                            children: [
                              IconButton(
                                tooltip: S.of(context)!.marketInbox,
                                icon: Icon(Icons.forum_outlined,
                                    color: colors.accent),
                                onPressed: () =>
                                    context.push('/marketplace_inbox'),
                              ),
                              if (inbox.unreadTotal > 0)
                                Positioned(
                                  right: 6,
                                  top: 6,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: colors.danger,
                                      borderRadius:
                                          BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '${inbox.unreadTotal}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          IconButton(
                            tooltip: S.of(context)!.marketRefresh,
                            icon: Icon(Icons.refresh, color: colors.accent),
                            onPressed: () => ref
                                .read(listingsStateProvider.notifier)
                                .refresh(),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  // Search gets its own full-width row: on a narrow phone the
                  // old "search + category + layout" single row left only a
                  // few characters of room and clipped the typed text.
                  MarketplaceSearchField(
                    key: _searchKey,
                    initialQuery: query,
                    onChanged: (v) =>
                        ref.read(listingQueryProvider.notifier).state = v,
                  ),
                  const SizedBox(height: 8),
                  // Category filter + card layout sit on their own row so the
                  // search field above can use the full width.
                  Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: _AllCategoryBox(category: category),
                        ),
                      ),
                      const DensitySelector(),
                    ],
                  ),
                  if (query.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        S.of(context)!
                            .marketSearchResultsCount(listings.length),
                        style: TextStyle(
                          color: colors.textSubtle,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  // Prominent, always-visible entry point to listing creation.
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => context.push('/listing/create'),
                      icon: const Icon(Icons.add),
                      label: Text(S.of(context)!.marketCreateListing),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Featured (paid) listings slider: sits under the Create listing
            // button and above the free listings grid. Hidden when empty.
            const _FeaturedSliderSection(),
            // Category-specific filters (shown only for categories that have
            // filterable attributes).
            MarketplaceFilters(category: category),
            Expanded(
              child: state.loading && state.listings.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : state.error != null && state.listings.isEmpty
                      ? _buildEmptyState(
                          context,
                          message: state.error!,
                        )
                      : RefreshIndicator(
                          onRefresh: () => ref
                              .read(listingsStateProvider.notifier)
                              .refresh(),
                          child: listings.isEmpty
                              ? _buildEmptyState(
                                  context,
                                  message: state.loaded && query.isEmpty
                                      ? S.of(context)!.marketNoListingsYet
                                      : S.of(context)!
                                          .marketNoMatchingListings,
                                  showClear: query.isNotEmpty || category != null,
                                )
                              : GridView.builder(
                                  padding: const EdgeInsets.fromLTRB(
                                      12, 12, 12, 24),
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: density,
                                    crossAxisSpacing: 12,
                                    mainAxisSpacing: 12,
                                    childAspectRatio: density == 1
                                        ? 1.25
                                        : density == 2
                                            ? 0.82
                                            : 0.72,
                                  ),
                                  itemCount: listings.length,
                                  itemBuilder: (context, index) {
                                    final item = listings[index];
                                    return ListingCard(
                                      listing: item,
                                      onTap: () => context.push(
                                        '/listing/${item.id}',
                                        extra: item,
                                      ),
                                      onLongPress: () =>
                                          shareListing(context, item),
                                    );
                                  },
                                ),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context, {
    required String message,
    bool showClear = false,
  }) {
    final colors = AppTheme.colors(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 80),
        Icon(
          Icons.storefront_outlined,
          color: colors.textInactive,
          size: 48,
        ),
        const SizedBox(height: 12),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(color: colors.textSubtle),
        ),
        if (showClear) ...[
          const SizedBox(height: 12),
          Center(
            child: OutlinedButton.icon(
              onPressed: () {
                // Clear the text field and every active filter in one go.
                _searchKey.currentState?.clear();
                ref.read(clearListingFiltersProvider)();
                setState(() {});
              },
              icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
              label: Text(S.of(context)!.marketClearFilters),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Center(
          child: FilledButton.icon(
            onPressed: () => context.push('/listing/create'),
            icon: const Icon(Icons.add),
            label: Text(S.of(context)!.marketCreateListing),
          ),
        ),
      ],
    );
  }
}

/// Compact "All" category box next to the search field. Shows "All" (or the
/// selected category) and opens the full taxonomy dropdown.
class _AllCategoryBox extends ConsumerWidget {
  final String? category;

  const _AllCategoryBox({required this.category});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppTheme.colors(context);
    final selected = category;
    final label = selected == null
        ? S.of(context)!.marketAllCategories
        : marketplaceCategoryLabel(context, selected);

    return PopupMenuButton<String?>(
      tooltip: S.of(context)!.marketFieldCategory,
      initialValue: selected,
      onSelected: (v) =>
          ref.read(listingCategoryFilterProvider.notifier).state = v,
      itemBuilder: (_) => [
        PopupMenuItem<String?>(
          value: null,
          child: Text(S.of(context)!.marketAllCategories),
        ),
        for (final c in kMarketplaceCategories)
          PopupMenuItem<String?>(
            value: c,
            child: Text(marketplaceCategoryLabel(context, c),
                overflow: TextOverflow.ellipsis),
          ),
      ],
      child: Container(
        height: 44,
        constraints: const BoxConstraints(maxWidth: 132),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: colors.cardBackground,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.divider),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.category_outlined,
                size: 16, color: colors.textSecondary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Icon(Icons.arrow_drop_down,
                size: 18, color: colors.textSecondary),
          ],
        ),
      ),
    );
  }
}

/// The featured-listing slider section. Renders nothing while there are no
/// active paid promotions.
class _FeaturedSliderSection extends ConsumerWidget {
  const _FeaturedSliderSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final featured = ref.watch(featuredListingsProvider);
    if (featured.isEmpty) return const SizedBox.shrink();
    return FeaturedListingsSlider(listings: featured);
  }
}
