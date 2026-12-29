import 'package:flutter/material.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/generated/l10n.dart';

enum MarketplacePayMode { direct, escrow }

/// "Lightning Payment" sheet shown from a listing: Product / Seller / Amount /
/// ≈ fiat, the two purchase options (Direct and With Escrow, the latter with an
/// info icon), the irreversibility warning and the Buy / Just chat actions.
Future<MarketplacePayMode?> showPayWithLightningSheet(
  BuildContext context, {
  required String productTitle,
  required String sellerName,
  required int sats,
  required String? fiatText,
}) {
  return showModalBottomSheet<MarketplacePayMode>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppTheme.colors(context).cardBackground,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _PaySheet(
      productTitle: productTitle,
      sellerName: sellerName,
      sats: sats,
      fiatText: fiatText,
    ),
  );
}

class _PaySheet extends StatefulWidget {
  final String productTitle;
  final String sellerName;
  final int sats;
  final String? fiatText;

  const _PaySheet({
    required this.productTitle,
    required this.sellerName,
    required this.sats,
    required this.fiatText,
  });

  @override
  State<_PaySheet> createState() => _PaySheetState();
}

class _PaySheetState extends State<_PaySheet> {
  MarketplacePayMode _mode = MarketplacePayMode.escrow;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.divider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Center(child: Icon(Icons.bolt, color: colors.sell, size: 36)),
            const SizedBox(height: 6),
            Center(
              child: Text(
                S.of(context)!.marketLightningPayment,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(height: 16),
            // Product / Seller / Amount / ≈ fiat
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.scaffoldBackground,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  _kv(context, S.of(context)!.marketPayProduct, widget.productTitle),
                  Divider(color: colors.divider, height: 18),
                  _kv(context, S.of(context)!.marketPaySeller, widget.sellerName),
                  Divider(color: colors.divider, height: 18),
                  _kv(context, S.of(context)!.marketPayAmount,
                      '${widget.sats} sats'),
                  if (widget.fiatText != null) ...[
                    Divider(color: colors.divider, height: 18),
                    _kv(context, S.of(context)!.marketPayFiat, widget.fiatText!),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            // Two purchase options
            _option(
              context,
              mode: MarketplacePayMode.direct,
              title: S.of(context)!.marketPayDirectTitle,
              subtitle: S.of(context)!.marketPayDirectSubtitle,
              icon: Icons.send_outlined,
            ),
            const SizedBox(height: 10),
            _option(
              context,
              mode: MarketplacePayMode.escrow,
              title: S.of(context)!.marketPayEscrowTitle,
              subtitle: S.of(context)!.marketPayEscrowSubtitle,
              icon: Icons.lock_outline,
              showInfo: true,
            ),
            const SizedBox(height: 14),
            // Irreversibility warning
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.danger.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.danger.withValues(alpha: 0.5)),
              ),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded,
                      color: colors.danger, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      S.of(context)!.marketPayWarning,
                      style: TextStyle(color: colors.danger, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(_mode),
              icon: const Icon(Icons.shopping_cart_outlined),
              label: Text(S.of(context)!.marketPayBuy),
              style: FilledButton.styleFrom(
                backgroundColor: colors.sell,
                foregroundColor: colors.onSell,
                minimumSize: const Size.fromHeight(50),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).pop(null),
              icon: const Icon(Icons.chat_bubble_outline),
              label: Text(S.of(context)!.marketPayJustChat),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _kv(BuildContext context, String k, String v) {
    final colors = AppTheme.colors(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(k, style: TextStyle(color: colors.textSecondary)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            v,
            textAlign: TextAlign.right,
            style: TextStyle(color: colors.textPrimary, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _option(
    BuildContext context, {
    required MarketplacePayMode mode,
    required String title,
    required String subtitle,
    required IconData icon,
    bool showInfo = false,
  }) {
    final colors = AppTheme.colors(context);
    final selected = _mode == mode;
    return InkWell(
      onTap: () => setState(() => _mode = mode),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected
              ? colors.accent.withValues(alpha: 0.12)
              : colors.scaffoldBackground,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? colors.accent : colors.divider,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                size: 20, color: selected ? colors.accent : colors.textSecondary),
            const SizedBox(width: 10),
            Icon(icon, size: 20, color: colors.textSecondary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(color: colors.textSubtle, fontSize: 12),
                  ),
                ],
              ),
            ),
            if (showInfo)
              IconButton(
                tooltip: S.of(context)!.marketEscrowInfoTitle,
                icon: Icon(Icons.info_outline, color: colors.accent),
                onPressed: () => showEscrowInfoDialog(context),
              ),
          ],
        ),
      ),
    );
  }
}

/// Plain-language explanation of the escrow (no technical jargon).
Future<void> showEscrowInfoDialog(BuildContext context) {
  final colors = AppTheme.colors(context);
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: colors.cardBackground,
      title: Text(
        S.of(ctx)!.marketEscrowInfoTitle,
        style: TextStyle(color: colors.textPrimary),
      ),
      content: SingleChildScrollView(
        child: Text(
          S.of(ctx)!.marketEscrowInfoBody,
          style: TextStyle(color: colors.textSecondary, height: 1.4),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(S.of(ctx)!.marketEscrowInfoGotIt),
        ),
      ],
    ),
  );
}
