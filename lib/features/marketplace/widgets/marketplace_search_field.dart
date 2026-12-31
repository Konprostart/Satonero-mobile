import 'package:flutter/material.dart';
import 'package:satonero_mobile/generated/l10n.dart';

/// Full-width search field for the Marketplace listings.
///
/// It owns a [TextEditingController] so the typed text can never be clipped
/// by a neighbouring control: the field always takes the whole row width and
/// shows a clear (X) button as soon as there is text. The hint is the
/// localized "Search listings" label.
class MarketplaceSearchField extends StatefulWidget {
  /// Called with every change of the query text (including '' on clear).
  final ValueChanged<String> onChanged;

  /// Initial query (e.g. the value already stored in the provider).
  final String initialQuery;

  /// Called when the keyboard action (search) is submitted.
  final VoidCallback? onSubmitted;

  const MarketplaceSearchField({
    super.key,
    required this.onChanged,
    this.initialQuery = '',
    this.onSubmitted,
  });

  @override
  State<MarketplaceSearchField> createState() => MarketplaceSearchFieldState();
}

class MarketplaceSearchFieldState extends State<MarketplaceSearchField> {
  late final TextEditingController _controller;
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery);
  }

  @override
  void didUpdateWidget(covariant MarketplaceSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep the field in sync when the query is changed from outside (e.g. a
    // "Clear filters" action) without fighting the user's own typing.
    if (widget.initialQuery != oldWidget.initialQuery &&
        widget.initialQuery != _controller.text) {
      _controller.text = widget.initialQuery;
      _controller.selection =
          TextSelection.collapsed(offset: widget.initialQuery.length);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Empties the field and reports the cleared query.
  void clear() {
    if (_controller.text.isEmpty) return;
    _controller.clear();
    widget.onChanged('');
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context)!;
    return SizedBox(
      height: 46,
      child: TextField(
        controller: _controller,
        focusNode: _focus,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) {
          _focus.unfocus();
          widget.onSubmitted?.call();
        },
        decoration: InputDecoration(
          isDense: true,
          hintText: s.marketSearchHint,
          prefixIcon: const Icon(Icons.search, size: 20),
          suffixIcon: _controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: s.marketClearFilters,
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: clear,
                ),
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
        ),
        onChanged: (v) {
          widget.onChanged(v);
          setState(() {});
        },
      ),
    );
  }
}
