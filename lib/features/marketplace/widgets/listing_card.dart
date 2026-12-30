import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import '../marketplace_localization.dart';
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
      case 'digital services':
      case 'esim':
        return Colors.blueAccent.shade400;
      case 'digital products & content':
      case 'software, saas & apps':
      case 'code & repositories':
        return Colors.purpleAccent.shade400;
      case 'vehicles':
      case 'vehicles & parts':
        return Colors.redAccent.shade400;
      case 'referral codes':
        return Colors.orangeAccent.shade700;
      case 'p2p sms otp':
        return Colors.indigoAccent.shade400;
      case 'real estate':
        return Colors.tealAccent.shade400;
      case 'crypto & bitcoin':
        return Colors.amberAccent.shade700;
      case 'freelance & professional services':
        return Colors.cyanAccent.shade400;
      default:
        return colors.accent;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppTheme.colors(context);
    final catColor = _categoryColor(context);

    // Informational fiat equivalent from the live exchange rate; falls back to
    // the value captured at publish time when no rate is available.
    final fiatCode = ref.watch(marketplaceFiatCodeProvider);
    final rate = ref.watch(exchangeRateProvider(fiatCode)).asData?.value;
    final double? approxFiat = (rate != null && rate > 0)
        ? listing.priceSats / 100000000 * rate
        : listing.fiatAmount;
    final approxCode = (rate != null && rate > 0)
        ? fiatCode
        : (listing.fiatCode ?? fiatCode);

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
                      border:
                          Border.all(color: catColor.withValues(alpha: 0.5)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      listing.subcategory == null
                          ? marketplaceCategoryLabel(context, listing.category)
                          : marketplaceSubcategoryLabel(context, listing.subcategory!),
                      style: TextStyle(
                        color: catColor,
                        fontSize: 10,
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
                  Text(
                    '${listing.priceSats} sats',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (approxFiat != null)
                    Text(
                      '≈ $approxCode ${approxFiat.toStringAsFixed(2)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textSubtle,
                        fontSize: 12,
                      ),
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
