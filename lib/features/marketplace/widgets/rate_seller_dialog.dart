import 'package:flutter/material.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/generated/l10n.dart';

/// Result of the Rate Seller dialog (Good / Average / Bad on two dimensions).
class RateSellerResult {
  final int service; // 1 bad, 2 average, 3 good
  final int product; // 1 bad, 2 average, 3 good
  final String comment;

  const RateSellerResult({
    required this.service,
    required this.product,
    required this.comment,
  });

  /// Maps the two 1..3 dimensions onto the 1..5 score Mostro accepts.
  int get mostroRating {
    final avg = (service + product) / 2; // 1..3
    if (avg >= 2.75) return 5;
    if (avg >= 2.25) return 4;
    if (avg >= 1.75) return 3;
    if (avg >= 1.25) return 2;
    return 1;
  }
}

/// Bro-style "Rate Seller" dialog: two dimensions (Good / Average / Bad) and an
/// optional comment.
Future<RateSellerResult?> showRateSellerDialog(
  BuildContext context, {
  required String sellerName,
}) {
  return showDialog<RateSellerResult>(
    context: context,
    builder: (ctx) => _RateSellerDialog(sellerName: sellerName),
  );
}

class _RateSellerDialog extends StatefulWidget {
  final String sellerName;
  const _RateSellerDialog({required this.sellerName});

  @override
  State<_RateSellerDialog> createState() => _RateSellerDialogState();
}

class _RateSellerDialogState extends State<_RateSellerDialog> {
  int _service = 3;
  int _product = 3;
  final _comment = TextEditingController();

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);

    return AlertDialog(
      backgroundColor: colors.cardBackground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Icon(Icons.star, color: colors.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              S.of(context)!.marketRateSeller,
              style: TextStyle(color: colors.textPrimary, fontSize: 18),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.sellerName,
              style: TextStyle(color: colors.sell, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            Text(
              S.of(context)!.marketRateService,
              style: TextStyle(color: colors.textPrimary),
            ),
            const SizedBox(height: 8),
            _row(context, _service, (v) => setState(() => _service = v)),
            const SizedBox(height: 16),
            Text(
              S.of(context)!.marketRateProduct,
              style: TextStyle(color: colors.textPrimary),
            ),
            const SizedBox(height: 8),
            _row(context, _product, (v) => setState(() => _product = v)),
            const SizedBox(height: 16),
            TextField(
              controller: _comment,
              maxLines: 2,
              decoration: InputDecoration(
                hintText: S.of(context)!.marketRateCommentHint,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(S.of(context)!.cancel,
              style: TextStyle(color: colors.textSecondary)),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(
            RateSellerResult(
              service: _service,
              product: _product,
              comment: _comment.text.trim(),
            ),
          ),
          icon: const Icon(Icons.send, size: 16),
          label: Text(S.of(context)!.marketRatePublish),
          style: FilledButton.styleFrom(
            backgroundColor: colors.sell,
            foregroundColor: colors.onSell,
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, int value, ValueChanged<int> onChange) {
    final colors = AppTheme.colors(context);
    Widget chip(int score, IconData icon, String label) {
      final selected = value == score;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.only(right: 8),
          child: InkWell(
            onTap: () => onChange(score),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: selected
                    ? colors.accent.withValues(alpha: 0.18)
                    : colors.cardBackground,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: selected ? colors.accent : colors.divider,
                  width: selected ? 1.5 : 1,
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon,
                      size: 16,
                      color: selected ? colors.accent : colors.textSecondary),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      color: selected ? colors.accent : colors.textSecondary,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        chip(3, Icons.thumb_up, S.of(context)!.marketRateGood),
        chip(2, Icons.thumbs_up_down, S.of(context)!.marketRateAverage),
        chip(1, Icons.thumb_down, S.of(context)!.marketRateBad),
      ],
    );
  }
}
