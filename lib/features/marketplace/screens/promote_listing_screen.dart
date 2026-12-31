import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/listing_promotion.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_registration_store.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_api_client.dart';
import 'package:satonero_mobile/features/wallet/providers/nwc_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';

/// Whether a promotion purchase can be started. The backend that issues the
/// Lightning invoice and confirms payment is provided through
/// [promotionInvoiceProvider]; while it is not configured the screen explains
/// that promotion purchase is not available on this node yet.
typedef PromotionInvoiceFactory = Future<PromotionInvoice> Function(
    Listing listing, int days);

final promotionInvoiceProvider =
    Provider<PromotionInvoiceFactory?>((ref) {
  final api = ref.watch(promotionApiClientProvider);
  if (!api.isConfigured) return null;
  return (Listing listing, int days) async {
    final privateKey = ref.read(currentUserPrivateKeyProvider);
    if (privateKey == null) {
      throw StateError('keys not ready');
    }
    final json = await api.createInvoice(
      privateKey: privateKey,
      listingId: listing.id,
      days: days,
    );
    return PromotionInvoice(
      promotionId: (json['promotion_id'] ?? '').toString(),
      invoice: (json['invoice'] ?? '').toString(),
      paymentHash: (json['payment_hash'] ?? '').toString(),
      amountSats: (json['amount_sats'] as num?)?.toInt() ?? 0,
      durationDays: (json['duration_days'] as num?)?.toInt() ?? days,
    );
  };
});

/// Proves ownership of an ALREADY PUBLISHED listing to the backend, before a
/// promotion invoice may be created.
///
/// The ordinary listing was published Nostr-native (local UUIDv4 id, signed
/// kind-30019 event, relay) with no Marketplace API involved. The proof is a
/// SIGNED kind-30019 event for the same listing id, signed by the same key
/// that signs the NIP-98 request (`POST /marketplace/listings/claim-existing`).
/// The backend verifies the event cryptographically and records ownership
/// once; no server-issued claim is needed.
///
/// Returns false when the backend refuses (a different owner) or when the
/// Marketplace API is not configured - in either case no invoice is created.
typedef PromotionOwnershipRegistrar = Future<bool> Function(Listing listing);

final promotionOwnershipProvider =
    Provider<PromotionOwnershipRegistrar?>((ref) {
  final api = ref.watch(promotionApiClientProvider);
  if (!api.isConfigured) return null;
  return (Listing listing) async {
    final privateKey = ref.read(currentUserPrivateKeyProvider);
    final ownerPubkey = ref.read(currentUserPublicKeyProvider);
    if (privateKey == null || ownerPubkey == null) return false;
    try {
      final event = NostrUtils.createEvent(
        kind: 30019,
        content: jsonEncode(listing.toContentMap()),
        privateKey: privateKey,
        tags: [
          ['d', 'satonero-marketplace:${listing.id}'],
          ['t', 'satonero-marketplace'],
          ['t', 'marketplace'],
          ['t', 'classifieds'],
          ['t', listing.category.toLowerCase()],
          ['p', ownerPubkey],
          ['k', '30019'],
          if (listing.location != null && listing.location!.trim().isNotEmpty)
            ['location', listing.location!.trim()],
        ],
      );
      await api.claimExistingListing(
        privateKey: privateKey,
        event: event.toMap(),
      );
      return true;
    } on PromotionApiException catch (e) {
      logger.w('Promotion: claim-existing refused (${e.statusCode})');
      return false;
    } catch (e) {
      logger.w('Promotion: claim-existing failed: $e');
      return false;
    }
  };
});

/// Package prices as configured by the backend (authoritative). While the
/// backend is not configured the screen uses the display hints.
/// Promotion packages with prices fetched from the backend. The backend is the
/// single source of truth for prices: there is deliberately NO local price
/// fallback, so an unavailable backend never shows (or charges) stale amounts.
final promotionPackagesProvider =
    FutureProvider<List<PromotionPackage>>((ref) async {
  final api = ref.watch(promotionApiClientProvider);
  if (!api.isConfigured) return const <PromotionPackage>[];
  final list = await api.fetchPackages();
  final out = <PromotionPackage>[];
  for (final m in list) {
    final days = (m['days'] as num?)?.toInt() ?? 0;
    final sats = (m['price_sats'] as num?)?.toInt() ?? 0;
    if (days > 0 && sats > 0) out.add(PromotionPackage(days: days, priceSats: sats));
  }
  return out;
});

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

  @override
  void initState() {
    super.initState();
    // If this listing's ownership registration did not complete at publish
    // time, retry it now with the exact same listing id + original event id.
    WidgetsBinding.instance.addPostFrameCallback((_) => _retryRegistration());
  }

  Future<void> _retryRegistration() async {
    final listingId = widget.listing.id;
    try {
      final privateKey = ref.read(currentUserPrivateKeyProvider);
      final ownerPubkey = ref.read(currentUserPublicKeyProvider);
      if (privateKey == null || ownerPubkey == null) return;
      final store = ref.read(listingRegistrationStoreProvider);
      // Only the signed-in owner's own pending entry: another user's entry
      // is scoped by pubkey and is never read, sent or cleared here.
      final entry = await store.entryFor(ownerPubkey, listingId);
      if (!mounted || entry == null) return;
      await ref.read(listingRegistrationServiceProvider).register(
            privateKey: privateKey,
            ownerPubkey: ownerPubkey,
            listingId: listingId,
            originalEventId: entry.originalEventId,
            originalEvent: entry.originalEvent,
            latestEventId: entry.latestEventId,
          );
    } catch (e) {
      logger.w('Promotion: pending registration retry failed: $e');
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  int _priceFor(List<PromotionPackage> packages, int days) {
    for (final p in packages) {
      if (p.days == days) return p.priceSats;
    }
    return packages.isEmpty ? 0 : packages.last.priceSats;
  }

  /// Proves ownership of the already-published listing through the injected
  /// registrar (`promotionOwnershipProvider`). Returns false when the
  /// Marketplace API is not configured or the backend refuses, so no invoice
  /// is ever created for a listing the backend does not know the owner of.
  Future<bool> _ensureOwnershipRegistered() async {
    final registrar = ref.read(promotionOwnershipProvider);
    if (registrar == null) return false;
    try {
      return await registrar(widget.listing);
    } catch (e) {
      logger.w('Promotion: ownership registration failed: $e');
      return false;
    }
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
    // Ownership must be registered BEFORE an invoice is created: the backend
    // refuses to invoice a listing it does not know the owner of.
    final registered = await _ensureOwnershipRegistered();
    if (!mounted) return;
    if (!registered) {
      setState(() {
        _stage = _PromoteStage.failed;
        _error = S.of(context)!.marketPromoteOwnershipRequired;
      });
      return;
    }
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
        // A 403 means the backend refuses the promotion for an ownership
        // reason (listing not registered for promotion, or the authenticated
        // key is not the registered owner). Show a clear, non-technical
        // message instead of the generic invoice error.
        _error = e is PromotionApiException && e.isForbidden
            ? S.of(context)!.marketPromoteOwnershipRequired
            : S.of(context)!.marketPromoteInvoiceError;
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
    final packagesAsync = ref.watch(promotionPackagesProvider);
    final packages = packagesAsync.maybeWhen(
          data: (v) => v,
          orElse: () => const <PromotionPackage>[],
        );
    final pricesUnavailable = packagesAsync.hasError ||
        (packagesAsync.hasValue && packages.isEmpty);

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
                for (final p in packages)
                  ChoiceChip(
                    label: Text(S.of(context)!.marketPromoteDays(p.days)),
                    selected: _days == p.days,
                    onSelected: (_) => setState(() => _days = p.days),
                  ),
              ],
            ),
            if (pricesUnavailable) ...[
              const SizedBox(height: 12),
              Text(
                S.of(context)!.marketPromoteNotAvailable,
                style: TextStyle(color: colors.danger),
              ),
            ],
            const SizedBox(height: 16),
            if (packages.isNotEmpty)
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
                        '${_priceFor(packages, _days)} sats',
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
              onPressed: packages.isEmpty ? null : _startPurchase,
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
