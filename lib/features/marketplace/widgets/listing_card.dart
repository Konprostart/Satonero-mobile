import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import '../models/listing.dart';

class ListingCard extends ConsumerWidget {
  final Listing listing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const ListingCard({
    super.key,
    required this.listing,
    this.onTap,
    this.onLongPress,
  });

  Color _categoryColor(BuildContext context) {
    final colors = AppTheme.colors(context);
    switch (listing.category.toLowerCase()) {
      case 'electronics':
        return Colors.greenAccent.shade400;
      case 'physical goods':
        return Colors.orangeAccent.shade400;
      case 'esim':
        return Colors.blueAccent.shade400;
      case 'digital goods':
        return Colors.purpleAccent.shade400;
      case 'vehicles':
        return Colors.redAccent.shade400;
      case 'real estate':
        return Colors.tealAccent.shade400;
      case 'phone numbers':
        return Colors.amberAccent.shade400;
      default:
        return colors.accent;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppTheme.colors(context);
    final catColor = _categoryColor(context);

    return Material(
      color: colors.cardBackground,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                ClipRRect(
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    topRight: Radius.circular(12),
                  ),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: listing.photos.isNotEmpty
                        ? Image.network(listing.photos.first, fit: BoxFit.cover)
                        : Container(color: colors.cardBackground),
                  ),
                ),
                Positioned(
                  right: 8,
                  top: 8,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: catColor.withValues(alpha: 0.15),
                      border: Border.all(color: catColor.withValues(alpha: 0.5)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      listing.category,
                      style: TextStyle(
                        color: catColor,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    listing.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Text(
                        '${listing.priceSats} sats',
                        style: TextStyle(
                          color: colors.accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (listing.fiatAmount != null)
                        Text(
                          '~ ${listing.fiatCode ?? ''} ${listing.fiatAmount!.toStringAsFixed(2)}',
                          style: TextStyle(
                            color: colors.textSubtle,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
