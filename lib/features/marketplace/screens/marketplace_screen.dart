import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/marketplace_actions.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/shared/widgets/custom_drawer_overlay.dart';
import 'package:satonero_mobile/shared/widgets/satonero_app_bar.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import '../widgets/density_selector.dart';
import '../widgets/listing_card.dart';

class MarketplaceScreen extends ConsumerWidget {
  const MarketplaceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppTheme.colors(context);
    final state = ref.watch(listingsStateProvider);
    final listings = ref.watch(filteredListingsProvider);
    final density = ref.watch(gridDensityProvider);
    final query = ref.watch(listingQueryProvider);
    final category = ref.watch(listingCategoryFilterProvider);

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
                      Text(
                        S.of(context)!.marketplace,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Row(
                        children: [
                          IconButton(
                            tooltip: S.of(context)!.marketRefresh,
                            icon: Icon(Icons.refresh, color: colors.accent),
                            onPressed: () => ref
                                .read(listingsStateProvider.notifier)
                                .refresh(),
                          ),
                          IconButton(
                            tooltip: S.of(context)!.marketCreateListing,
                            icon: Icon(Icons.add, color: colors.accent),
                            onPressed: () => context.push('/listing/create'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: S.of(context)!.marketSearchHint,
                            prefixIcon: const Icon(Icons.search, size: 20),
                            contentPadding:
                                const EdgeInsets.symmetric(vertical: 10),
                          ),
                          onChanged: (v) => ref
                              .read(listingQueryProvider.notifier)
                              .state = v,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const DensitySelector(),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _categoryChip(
                          context,
                          label: S.of(context)!.marketAllCategories,
                          selected: category == null,
                          onTap: () => ref
                              .read(listingCategoryFilterProvider.notifier)
                              .state = null,
                        ),
                        for (final c in kMarketplaceCategories)
                          _categoryChip(
                            context,
                            label: c,
                            selected: category == c,
                            onTap: () => ref
                                .read(listingCategoryFilterProvider.notifier)
                                .state = c,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: state.loading && state.listings.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : state.error != null && state.listings.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              state.error!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: colors.textSubtle),
                            ),
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: () => ref
                              .read(listingsStateProvider.notifier)
                              .refresh(),
                          child: listings.isEmpty
                              ? ListView(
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
                                      state.loaded && query.isEmpty
                                          ? S.of(context)
                                              .marketNoListingsYet
                                          : S.of(context)
                                              .marketNoMatchingListings,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: colors.textSubtle,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Center(
                                      child: TextButton(
                                        onPressed: () =>
                                            context.push('/listing/create'),
                                        child: Text(
                                          S.of(context)
                                              .marketCreateListing,
                                        ),
                                      ),
                                    ),
                                  ],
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
                                        ? 1.2
                                        : density == 2
                                            ? 0.8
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

  Widget _categoryChip(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final colors = AppTheme.colors(context);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        labelStyle: TextStyle(
          color: selected ? colors.onAccent : colors.textPrimary,
          fontSize: 12,
        ),
        selectedColor: colors.accent,
        backgroundColor: colors.cardBackground,
        side: BorderSide(color: colors.divider),
      ),
    );
  }
}
