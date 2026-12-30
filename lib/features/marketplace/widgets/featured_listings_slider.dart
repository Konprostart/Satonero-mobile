import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import '../marketplace_localization.dart';
import '../models/listing.dart';

/// Horizontal strip of paid/featured listings shown above the free listings.
///
/// Hidden completely when there is nothing featured. The cards are intentionally
/// slightly different from the 1-per-row grid card: a fixed-width horizontal
/// carousel card that stays readable on narrow phones.
class FeaturedListingsSlider extends StatelessWidget {
  final List<Listing> listings;

  const FeaturedListingsSlider({super.key, required this.listings});

  @override
  Widget build(BuildContext context) {
    if (listings.isEmpty) return const SizedBox.shrink();
    final colors = AppTheme.colors(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Row(
            children: [
              Icon(Icons.star_rounded, color: colors.accent, size: 18),
              const SizedBox(width: 6),
              Text(
                S.of(context)!.marketFeaturedListings,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 208,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            itemCount: listings.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final listing = listings[index];
              return _FeaturedListingCard(
                listing: listing,
                onTap: () => context.push(
                  '/listing/${listing.id}',
                  extra: listing,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _FeaturedListingCard extends StatelessWidget {
  final Listing listing;
  final VoidCallback onTap;

  const _FeaturedListingCard({required this.listing, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final price = '${listing.priceSats} sats';

    return SizedBox(
      width: 252,
      child: Material(
        color: colors.cardBackground,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colors.accent.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(13),
                  ),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        listing.photos.isNotEmpty
                            ? Image.network(
                                listing.photos.first,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  color: colors.cardBackground,
                                  child: Icon(
                                    Icons.broken_image_outlined,
                                    color: colors.textInactive,
                                  ),
                                ),
                              )
                            : Container(
                                color: colors.cardBackground,
                                child: Icon(
                                  Icons.image_outlined,
                                  color: colors.textInactive,
                                ),
                              ),
                        Positioned(
                          left: 8,
                          top: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: colors.accent,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.star_rounded,
                                    size: 12, color: colors.onAccent),
                                const SizedBox(width: 3),
                                Text(
                                  S.of(context)!.marketFeaturedBadge,
                                  style: TextStyle(
                                    color: colors.onAccent,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        listing.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        listing.subcategory == null
                            ? marketplaceCategoryLabel(context, listing.category)
                            : marketplaceSubcategoryLabel(
                                context, listing.subcategory!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textSubtle,
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        price,
                        style: TextStyle(
                          color: colors.accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
