import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/generated/l10n.dart';

/// Single compact control that picks how many cards a Marketplace row shows
/// (1, 2 or 3). The choice is applied immediately and persisted.
class DensitySelector extends ConsumerWidget {
  const DensitySelector({super.key});

  String _label(BuildContext context, int density) {
    switch (density) {
      case 1:
        return S.of(context)!.marketLayoutOne;
      case 2:
        return S.of(context)!.marketLayoutTwo;
      default:
        return S.of(context)!.marketLayoutThree;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final density = ref.watch(gridDensityProvider);
    final colors = AppTheme.colors(context);

    return PopupMenuButton<int>(
      tooltip: S.of(context)!.marketLayout,
      initialValue: density,
      onSelected: (value) =>
          ref.read(gridDensityProvider.notifier).setDensity(value),
      itemBuilder: (_) => [
        for (final d in kMarketplaceDensities)
          PopupMenuItem<int>(
            value: d,
            child: Row(
              children: [
                Icon(
                  d == density
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 18,
                  color: d == density ? colors.accent : colors.textSecondary,
                ),
                const SizedBox(width: 8),
                Text(_label(context, d)),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: colors.cardBackground,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colors.divider),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.grid_view, size: 16, color: colors.textSecondary),
            const SizedBox(width: 6),
            Text(
              _label(context, density),
              style: TextStyle(color: colors.textPrimary, fontSize: 12),
            ),
            Icon(Icons.arrow_drop_down, size: 18, color: colors.textSecondary),
          ],
        ),
      ),
    );
  }
}
