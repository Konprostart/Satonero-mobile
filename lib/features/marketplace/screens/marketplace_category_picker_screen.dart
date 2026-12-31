import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/marketplace_localization.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_categories.dart';
import 'package:satonero_mobile/generated/l10n.dart';

/// Full-screen picker used by the "Create listing" form for the main category
/// and (when the category has them) the subcategory.
///
/// It exists so the choice is a real, dismissible screen:
///  * the AppBar always shows a back arrow (the default [BackButton] leading),
///    so the user can leave at any moment;
///  * the Android system Back button and the back gesture pop this route like
///    any other page (a normal scoped [GoRoute], not an overlay);
///  * tapping an item returns it via `context.pop(label)`; leaving without
///    choosing (back arrow / system Back) returns `null`, which keeps the
///    previously chosen value and every value already typed into the create
///    form untouched;
///  * the whole list is scrollable so it fits any phone width/height.
///
/// A dedicated route (instead of an in-place dropdown overlay) is what makes
/// Back, the gesture and the visible arrow all reliable on every device.
class MarketplaceCategoryPickerScreen extends StatelessWidget {
  /// The value currently selected in the create form, if any (highlighted).
  final String? selected;

  /// Which list to show: the main categories, or a category's subcategories.
  final bool isSubcategory;

  /// The main category label, required when [isSubcategory] is true.
  final String? category;

  const MarketplaceCategoryPickerScreen({
    super.key,
    this.selected,
    this.isSubcategory = false,
    this.category,
  });

  List<String> get _labels => isSubcategory
      ? marketplaceSubcategories(category ?? '')
      : kMarketplaceCategories;

  String _displayLabel(BuildContext context, String label) => isSubcategory
      ? marketplaceSubcategoryLabel(context, label)
      : marketplaceCategoryLabel(context, label);

  String _title(BuildContext context) => isSubcategory
      ? S.of(context)!.marketSubcategory
      : S.of(context)!.marketFieldCategory;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final labels = _labels;

    return Scaffold(
      backgroundColor: colors.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: colors.scaffoldBackground,
        foregroundColor: colors.textPrimary,
        // Explicit, always-visible way back (also mirrors system Back).
        leading: const BackButton(),
        title: Text(_title(context)),
      ),
      body: SafeArea(
        child: labels.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    S.of(context)!.marketNoMatchingListings,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.textSubtle),
                  ),
                ),
              )
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                itemCount: labels.length,
                separatorBuilder: (_, __) =>
                    Divider(height: 1, color: colors.divider),
                itemBuilder: (ctx, i) {
                  final label = labels[i];
                  final isSelected = label == selected;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _displayLabel(ctx, label),
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 15,
                        fontWeight:
                            isSelected ? FontWeight.w700 : FontWeight.w400,
                      ),
                    ),
                    trailing: isSelected
                        ? Icon(Icons.check_circle, color: colors.accent, size: 22)
                        : null,
                    onTap: () => context.pop(label),
                  );
                },
              ),
      ),
    );
  }
}
