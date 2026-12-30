import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/listing_promotion.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_service.dart';
import 'package:satonero_mobile/features/wallet/providers/nwc_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/logger_service.dart';

/// Whether a promotion purchase can be started. The backend that issues the
/// Lightning invoice and confirms payment is provided through
/// [promotionInvoiceProvider]; while it is not configured the screen explains
/// that promotion purchase is not available on this node yet.
typedef PromotionInvoiceFactory = Future<PromotionInvoice> Function(
    Listing listing, int days);

final promotionInvoiceProvider =
    Provider<PromotionInvoiceFactory?>((ref) => null);

/// An invoice issued by the backend for one listing promotion purchase.
class PromotionInvoice {
  final String promotionId;
  final String invoice; // bolt11
  final String paymentHash;
  final int amountSats;
  final int durationDays;

  const PromotionInvoice({
    required this.promotionId,
    required this.invoice,
    required this.paymentHash,
    required this.amountSats,
    required this.durationDays,
  });
}

class PromoteListingScreen extends ConsumerStatefulWidget {
  final Listing listing;

  const PromoteListingScreen({super.key, required this.listing});

  @override
  ConsumerState<PromoteListingScreen> createState() =>
      _PromoteListingScreenState();
}

enum _PromoteStage { chooseDuration, waitingPayment, confirming, active, failed }

class _PromoteListingScreenState extends ConsumerState<PromoteListingScreen> {
  int _days = 7;
  _PromoteStage _stage = _PromoteStage.chooseDuration;
  PromotionInvoice? _invoice;
  String? _error;
  Timer? _poll;
  int _pollCount = 0;

  static const _packages = PromotionService.defaultPackages;

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  int _priceFor(int days) {
    for (final p in _packages) {
      if (p.days == days) return p.priceSats;
    }
    return _packages.last.priceSats;
  }

  Future<void> _startPurchase() async {
    final creator = ref.read(promotionInvoiceProvider);
    if (creator == null) {
      setState(() {
        _stage = _PromoteStage.failed;
        _error = S.of(context)!.marketPromoteNotAvailable;
      });
      return;
    }
    setState(() {
      _stage = _PromoteStage.waitingPayment;
      _error = null;
    });
    try {
      final inv = await creator(widget.listing, _days);
      if (!mounted) return;
      setState(() => _invoice = inv);
      _startPolling(inv.promotionId);
    } catch (e) {
      logger.w('Promotion: invoice creation failed: $e');
      if (!mounted) return;
      setState(() {
        _stage = _PromoteStage.failed;
        _error = S.of(context)!.marketPromoteInvoiceError;
      });
    }
  }

  void _startPolling(String promotionId) {
    _poll?.cancel();
    _pollCount = 0;
    _poll = Timer.periodic(const Duration(seconds: 3), (t) async {
      _pollCount++;
      if (_pollCount > 200) {
        t.cancel();
        return;
      }
      await ref.read(promotionsProvider.notifier).refresh();
      final promos = ref.read(promotionsProvider);
      ListingPromotion? mine;
      for (final p in promos) {
        if (p.promotionId == promotionId) {
          mine = p;
          break;
        }
      }
      if (mine != null && mine.isActiveAt(DateTime.now())) {
        t.cancel();
        if (mounted) setState(() => _stage = _PromoteStage.active);
      }
    });
  }

  Future<void> _payWithNwc() async {
    final inv = _invoice;
    if (inv == null) return;
    final nwc = ref.read(nwcProvider);
    if (nwc.status != NwcStatus.connected) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context)!.marketPromoteNwcNotConnected)),
        );
      }
      return;
    }
    setState(() => _stage = _PromoteStage.confirming);
    try {
      await ref.read(nwcProvider.notifier).payInvoice(inv.invoice);
      // The payment is real now, but the backend must confirm it before the
      // promotion becomes active. Keep polling the operator-signed events.
      if (mounted) setState(() => _stage = _PromoteStage.waitingPayment);
    } catch (e) {
      logger.w('Promotion: NWC payment failed: $e');
      if (!mounted) return;
      setState(() {
        _stage = _PromoteStage.failed;
        _error = S.of(context)!.marketPromotePaymentFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final nwc = ref.watch(nwcProvider);

    return Scaffold(
      backgroundColor: colors.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: colors.scaffoldBackground,
        foregroundColor: colors.textPrimary,
        title: Text(S.of(context)!.marketPromoteTitle),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Text(
            widget.listing.title,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 16),
          if (_stage == _PromoteStage.chooseDuration) ...[
            Text(
              S.of(context)!.marketPromoteChooseDuration,
              style: TextStyle(color: colors.textSecondary),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              children: [
                for (final p in _packages)
                  ChoiceChip(
                    label: Text(S.of(context)!.marketPromoteDays(p.days)),
                    selected: _days == p.days,
                    onSelected: (_) => setState(() => _days = p.days),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.cardBackground,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        S.of(context)!.marketPromotePriceLabel,
                        style: TextStyle(color: colors.textSecondary),
                      ),
                      const Spacer(),
                      Text(
                        '${_priceFor(_days)} sats',
                        style: TextStyle(
                          color: colors.accent,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    S.of(context)!.marketPromoteOneTimeNote,
                    style: TextStyle(color: colors.textSubtle, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _startPurchase,
              child: Text(S.of(context)!.marketPromoteBuy),
            ),
          ],
          if (_stage == _PromoteStage.waitingPayment ||
              _stage == _PromoteStage.confirming) ...[
            if (nwc.status != NwcStatus.connected) ...[
              Text(
                S.of(context)!.marketPromoteNwcNotConnected,
                style: TextStyle(color: colors.danger),
              ),
              const SizedBox(height: 12),
            ],
            if (_invoice != null) ...[
              Text(
                S.of(context)!.marketPromotePayInvoice,
                style: TextStyle(color: colors.textSecondary),
              ),
              const SizedBox(height: 8),
              SelectableText(
                _invoice!.invoice,
                style: TextStyle(color: colors.textPrimary, fontSize: 12),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: nwc.status == NwcStatus.connected
                    ? _payWithNwc
                    : null,
                icon: const Icon(Icons.bolt),
                label: Text(S.of(context)!.marketPromotePayWithNwc),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    S.of(context)!.marketPromoteWaitingPayment,
                    style: TextStyle(color: colors.textSecondary),
                  ),
                ),
              ],
            ),
          ],
          if (_stage == _PromoteStage.active) ...[
            Icon(Icons.verified_rounded, color: colors.accent, size: 40),
            const SizedBox(height: 8),
            Text(
              S.of(context)!.marketPromoteActive,
              style: TextStyle(color: colors.textPrimary, fontSize: 18),
            ),
          ],
          if (_stage == _PromoteStage.failed) ...[
            Icon(Icons.error_outline, color: colors.danger, size: 40),
            const SizedBox(height: 8),
            Text(
              _error ?? S.of(context)!.marketPromotePaymentFailed,
              style: TextStyle(color: colors.danger),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => setState(() {
                _stage = _PromoteStage.chooseDuration;
                _error = null;
                _invoice = null;
              }),
              child: Text(S.of(context)!.marketChatRetry),
            ),
          ],
        ],
      ),
    );
  }
}
