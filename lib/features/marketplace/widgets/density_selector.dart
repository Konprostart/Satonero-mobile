import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import '../providers/marketplace_providers.dart';

class DensitySelector extends ConsumerWidget {
  const DensitySelector({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final density = ref.watch(gridDensityProvider);
    final colors = AppTheme.colors(context);
    return Row(
      children: [
        _chip(context, ref, label: '1', value: 1, selected: density == 1, colors: colors),
        const SizedBox(width: 8),
        _chip(context, ref, label: '2', value: 2, selected: density == 2, colors: colors),
        const SizedBox(width: 8),
        _chip(context, ref, label: '3', value: 3, selected: density == 3, colors: colors),
      ],
    );
  }

  Widget _chip(BuildContext context, WidgetRef ref,
      {required String label,
      required int value,
      required bool selected,
      required AppColors colors}) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => ref.read(gridDensityProvider.notifier).setDensity(value),
      labelStyle: TextStyle(
        color: selected ? Colors.black : colors.textPrimary,
        fontWeight: FontWeight.w600,
      ),
      selectedColor: colors.accent,
      backgroundColor: colors.cardBackground,
      shape: StadiumBorder(side: BorderSide(color: colors.divider)),
    );
  }
}
