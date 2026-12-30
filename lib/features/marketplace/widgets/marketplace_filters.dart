import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/marketplace_localization.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_categories.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/generated/l10n.dart';

/// Category-specific listing filters.
///
/// Shown only when the selected category is one that has attributes worth
/// filtering on (Vehicles, Referral Codes, P2P SMS OTP); the fields shown
/// depend on the chosen subcategory/attributes of that category. Filtering is
/// purely client-side over the loaded listings — the stored listing data is
/// untouched.
class MarketplaceFilters extends ConsumerStatefulWidget {
  /// Selected main category filter (canonical label), or null.
  final String? category;

  const MarketplaceFilters({super.key, required this.category});

  @override
  ConsumerState<MarketplaceFilters> createState() => _MarketplaceFiltersState();
}

class _MarketplaceFiltersState extends ConsumerState<MarketplaceFilters> {
  final _priceMin = TextEditingController();
  final _priceMax = TextEditingController();
  final Map<String, TextEditingController> _attrMin = {};
  final Map<String, TextEditingController> _attrMax = {};
  final Map<String, TextEditingController> _text = {};

  @override
  void dispose() {
    _priceMin.dispose();
    _priceMax.dispose();
    for (final c in _attrMin.values) {
      c.dispose();
    }
    for (final c in _attrMax.values) {
      c.dispose();
    }
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _fieldLabel(BuildContext context, String key) {
    final f = findMarketplaceField(widget.category ?? '', key);
    return f != null ? marketplaceFieldLabel(context, f) : key;
  }

  List<MarketplaceField> _fieldsFor(String? category) {
    if (category == null) return const [];
    final entry = marketplaceCategory(category);
    if (entry == null) return const [];
    // Union of the category fields and all subcategory fields, keyed once.
    final byKey = <String, MarketplaceField>{};
    for (final f in entry.fields) {
      byKey[f.key] = f;
    }
    for (final list in entry.subcategoryFields.values) {
      for (final f in list) {
        byKey.putIfAbsent(f.key, () => f);
      }
    }
    return byKey.values.toList();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final category = widget.category;
    if (category == null) return const SizedBox.shrink();
    final fields =
        _fieldsFor(category).where((f) => f.key != 'service_name').toList();
    if (fields.isEmpty) return const SizedBox.shrink();

    final attrFilters = ref.watch(listingAttributeFiltersProvider);
    final attrMin = ref.watch(listingAttrMinProvider);
    final attrMax = ref.watch(listingAttrMaxProvider);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      decoration: BoxDecoration(
        color: colors.scaffoldBackground,
        border: Border(
          bottom: BorderSide(color: colors.divider, width: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.filter_list, size: 16, color: colors.textSecondary),
              const SizedBox(width: 6),
              Text(
                S.of(context)!.marketFilters,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () {
                  _priceMin.clear();
                  _priceMax.clear();
                  for (final c in _attrMin.values) {
                    c.clear();
                  }
                  for (final c in _attrMax.values) {
                    c.clear();
                  }
                  for (final c in _text.values) {
                    c.clear();
                  }
                  ref.read(listingAttributeFiltersProvider.notifier).state =
                      const {};
                  ref.read(listingPriceMinProvider.notifier).state = null;
                  ref.read(listingPriceMaxProvider.notifier).state = null;
                  ref.read(listingAttrMinProvider.notifier).state = const {};
                  ref.read(listingAttrMaxProvider.notifier).state = const {};
                },
                child: Text(S.of(context)!.marketClearFilters,
                    style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          // Price range in sats.
          Row(
            children: [
              Expanded(
                child: _rangeField(
                  context,
                  controller: _priceMin,
                  label: S.of(context)!.marketPriceFrom,
                  initial: ref.watch(listingPriceMinProvider)?.toString(),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _rangeField(
                  context,
                  controller: _priceMax,
                  label: S.of(context)!.marketPriceTo,
                  initial: ref.watch(listingPriceMaxProvider)?.toString(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final f in fields) ...[
            if (f.kind == MarketplaceFieldKind.choice)
              DropdownButtonFormField<String>(
                value: (attrFilters[f.key] ?? '').isEmpty
                    ? null
                    : attrFilters[f.key],
                isExpanded: true,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: marketplaceFieldLabel(context, f),
                ),
                items: [
                  DropdownMenuItem<String>(
                    value: '',
                    child: Text(S.of(context)!.marketAnyOption),
                  ),
                  for (final o in f.options)
                    DropdownMenuItem<String>(
                      value: o,
                      child: Text(marketplaceOptionLabel(context, o),
                          overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) {
                  final next = Map<String, String>.from(attrFilters);
                  if (v == null || v.isEmpty) {
                    next.remove(f.key);
                  } else {
                    next[f.key] = v;
                  }
                  ref.read(listingAttributeFiltersProvider.notifier).state =
                      next;
                },
              )
            else if (f.kind == MarketplaceFieldKind.number)
              Row(
                children: [
                  Expanded(
                    child: _rangeField(
                      context,
                      controller: _attrMin.putIfAbsent(
                          f.key, TextEditingController.new),
                      label: '${marketplaceFieldLabel(context, f)} — ${S.of(context)!.marketPriceFrom}',
                      initial: attrMin[f.key]?.toString(),
                      numeric: true,
                      onChanged: (v) {
                        final next = Map<String, int>.from(attrMin);
                        final n = int.tryParse(v.trim());
                        if (n == null) {
                          next.remove(f.key);
                        } else {
                          next[f.key] = n;
                        }
                        ref.read(listingAttrMinProvider.notifier).state = next;
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _rangeField(
                      context,
                      controller: _attrMax.putIfAbsent(
                          f.key, TextEditingController.new),
                      label: '${marketplaceFieldLabel(context, f)} — ${S.of(context)!.marketPriceTo}',
                      initial: attrMax[f.key]?.toString(),
                      numeric: true,
                      onChanged: (v) {
                        final next = Map<String, int>.from(attrMax);
                        final n = int.tryParse(v.trim());
                        if (n == null) {
                          next.remove(f.key);
                        } else {
                          next[f.key] = n;
                        }
                        ref.read(listingAttrMaxProvider.notifier).state = next;
                      },
                    ),
                  ),
                ],
              )
            else
              TextFormField(
                controller:
                    _text.putIfAbsent(f.key, TextEditingController.new),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: marketplaceFieldLabel(context, f),
                ),
                onChanged: (v) {
                  final next = Map<String, String>.from(attrFilters);
                  final t = v.trim();
                  if (t.isEmpty) {
                    next.remove(f.key);
                  } else {
                    next[f.key] = t;
                  }
                  ref.read(listingAttributeFiltersProvider.notifier).state =
                      next;
                },
              ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _rangeField(
    BuildContext context, {
    required TextEditingController controller,
    required String label,
    String? initial,
    bool numeric = true,
    ValueChanged<String>? onChanged,
  }) {
    if (initial != null && controller.text.isEmpty) {
      controller.text = initial;
    }
    return TextFormField(
      controller: controller,
      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      decoration: InputDecoration(isDense: true, labelText: label),
      onChanged: onChanged ??
          (v) {
            final n = int.tryParse(v.trim());
            // The price bounds are distinct providers; callers pass onChanged
            // for attribute ranges, the price fields are handled below.
            if (identical(controller, _priceMin)) {
              ref.read(listingPriceMinProvider.notifier).state = n;
            } else if (identical(controller, _priceMax)) {
              ref.read(listingPriceMaxProvider.notifier).state = n;
            }
          },
    );
  }
}
