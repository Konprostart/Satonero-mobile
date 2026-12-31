import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/marketplace_actions.dart';
import 'package:satonero_mobile/features/marketplace/marketplace_localization.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/listing_promotion.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_categories.dart';
import 'package:satonero_mobile/features/marketplace/screens/promote_listing_screen.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_registration_store.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_api_client.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';

/// Free listing creation: category → price → title → description → photos →
/// category details → review → publish.
class CreateListingScreen extends ConsumerStatefulWidget {
  /// When set, the screen edits an existing (owned) listing.
  final Listing? existing;

  const CreateListingScreen({super.key, this.existing});

  @override
  ConsumerState<CreateListingScreen> createState() =>
      _CreateListingScreenState();
}

class _CreateListingScreenState extends ConsumerState<CreateListingScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _priceController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _locationController = TextEditingController();
  final _urlController = TextEditingController();
  final _picker = ImagePicker();

  String? _category;
  String? _subcategory;
  /// Inline validation message for the category field (shown when the user
  /// tries to continue without choosing one).
  String? _categoryError;
  final Map<String, TextEditingController> _attrControllers = {};
  final List<String> _photoPaths = [];
  bool _publishing = false;

  /// Optional paid promotion: when checked, the listing is published for free
  /// first and the promotion purchase screen opens right after it. Unchecked
  /// by default — a plain listing is always published completely free.
  bool _promoteAfterPublish = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _titleController.text = e.title;
      _priceController.text = e.priceSats.toString();
      _descriptionController.text = e.description;
      _locationController.text = e.location ?? '';
      _urlController.text = e.url ?? '';
      _category = kMarketplaceCategories.contains(e.category)
          ? e.category
          : null;
      _subcategory = e.subcategory;
      _photoPaths.addAll(e.photoUrls);
      e.attributes.forEach((k, v) {
        _attrControllers[k] = TextEditingController(text: v);
      });
    }
    // A field's controller is created lazily for the selected category.
    _ensureAttrControllers();
  }

  void _ensureAttrControllers() {
    final fields = marketplaceFields(_category ?? '', subcategory: _subcategory);
    for (final f in fields) {
      _attrControllers.putIfAbsent(f.key, TextEditingController.new);
    }
  }

  /// The fields to show for the current category/subcategory choice.
  List<MarketplaceField> get _currentFields =>
      marketplaceFields(_category ?? '', subcategory: _subcategory);

  @override
  void dispose() {
    _titleController.dispose();
    _priceController.dispose();
    _descriptionController.dispose();
    _locationController.dispose();
    _urlController.dispose();
    for (final c in _attrControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    if (_photoPaths.length >= kMarketplaceMaxPhotos) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context)!.marketPhotoLimitReached(kMarketplaceMaxPhotos))),
        );
      }
      return;
    }
    try {
      final picked = await _picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1600,
      );
      if (picked == null) return;
      setState(() => _photoPaths.add(picked.path));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context)!.marketPhotoPickError)),
        );
      }
    }
  }

  Map<String, String> _collectedAttrs() {
    final out = <String, String>{};
    for (final f in _currentFields) {
      final value = _attrControllers[f.key]?.text.trim() ?? '';
      if (value.isNotEmpty) out[f.key] = value;
    }
    return out;
  }

  /// Opens the full-screen category picker. The picked value is applied to
  /// the form; leaving the picker without a choice (back arrow / system Back)
  /// returns null and changes nothing. Every controller/field already filled
  /// stays in this screen's state, because the picker is a pushed route on
  /// top of it.
  Future<void> _pickCategory() async {
    // Close the keyboard first so it cannot sit over the picker screen.
    FocusScope.of(context).unfocus();
    final picked = await context.push<String>(
      '/listing/category',
      extra: {'selected': _category},
    );
    if (!mounted || picked == null) return;
    if (picked == _category && _categoryError == null) return;
    setState(() {
      _category = picked;
      _categoryError = null;
      // A category change invalidates the subcategory and its extra fields.
      _subcategory = null;
    });
    _ensureAttrControllers();
  }

  /// Opens the full-screen subcategory picker for the current category.
  /// Like [_pickCategory], leaving without a choice changes nothing.
  Future<void> _pickSubcategory() async {
    if (_category == null) return;
    if (marketplaceSubcategories(_category!).isEmpty) return;
    FocusScope.of(context).unfocus();
    final picked = await context.push<String>(
      '/listing/category',
      extra: {
        'selected': _subcategory,
        'category': _category,
        'subcategory': true,
      },
    );
    if (!mounted || picked == null) return;
    setState(() => _subcategory = picked);
    _ensureAttrControllers();
  }

  /// Leaves the listing creation without publishing anything.
  void _cancelCreate(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/marketplace');
    }
  }

  Future<void> _reviewAndPublish() async {
    if (_category == null) {
      // Show the category error right away (and scroll to it via the form
      // validation pass below) instead of silently returning.
      setState(() => _categoryError = S.of(context)!.marketFieldRequired);
      return;
    }
    if (!_formKey.currentState!.validate()) return;

    final priceSats = int.parse(_priceController.text.trim());
    final fiatCode = ref.read(marketplaceFiatCodeProvider);
    final rate = ref.read(exchangeRateProvider(fiatCode)).asData?.value;
    final double? fiat = (rate != null && rate > 0)
        ? priceSats / 100000000 * rate
        : null;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.colors(context).cardBackground,
      builder: (ctx) {
        final colors = AppTheme.colors(ctx);
        final attrs = _collectedAttrs();
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    S.of(ctx)!.marketReviewTitle,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _reviewRow(ctx, S.of(ctx)!.marketFieldCategory,
                      _subcategory == null
                          ? marketplaceCategoryLabel(ctx, _category!)
                          : '${marketplaceCategoryLabel(ctx, _category!)} · ${marketplaceSubcategoryLabel(ctx, _subcategory!)}'),
                  _reviewRow(ctx, S.of(ctx)!.marketFieldTitle,
                      _titleController.text.trim()),
                  _reviewRow(ctx, S.of(ctx)!.marketFieldPriceSats,
                      '$priceSats sats'),
                  if (fiat != null)
                    _reviewRow(ctx, S.of(ctx)!.marketFieldFiatOptional,
                        '≈ $fiatCode ${fiat.toStringAsFixed(2)}'),
                  for (final f in _currentFields)
                    if ((attrs[f.key] ?? '').isNotEmpty)
                      _reviewRow(ctx, marketplaceFieldLabel(context, f), attrs[f.key]!),
                  _reviewRow(
                    ctx,
                    S.of(ctx)!.marketFieldPhotos,
                    S.of(ctx)!.marketPhotoCount(_photoPaths.length),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: Text(S.of(ctx)!.marketPublish),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await _publish(fiatCode: fiatCode, fiatAmount: fiat);
  }

  Widget _reviewRow(BuildContext context, String label, String value) {
    final colors = AppTheme.colors(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(color: colors.textPrimary, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _publish({
    required String fiatCode,
    required double? fiatAmount,
  }) async {
    final privateKey = ref.read(currentUserPrivateKeyProvider);
    final pubkey = ref.read(currentUserPublicKeyProvider);
    if (privateKey == null || pubkey == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.of(context)!.marketKeyNotReady)),
      );
      return;
    }

    setState(() => _publishing = true);
    final service = ref.read(listingServiceProvider);

    // Photos: existing Blossom pipeline. A failed upload must not block the
    // listing — it is published without that photo and the user is told.
    final photos = <String>[];
    var photoFailed = false;
    final localPaths = _photoPaths.where((p) => !p.startsWith('http')).toList();
    final existingUrls = _photoPaths.where((p) => p.startsWith('http')).toList();
    photos.addAll(existingUrls);
    if (localPaths.isNotEmpty) {
      try {
        photos.addAll(await service.uploadPhotos(localPaths));
      } catch (e) {
        photoFailed = true;
        logger.w('Marketplace: photo upload failed: $e');
      }
    }

    // Listing identity: the Marketplace server ISSUES the listing id for a
    // new listing (claimed to the signed-in pubkey) before the event is
    // signed and published. A listing id the server never issued can never
    // be registered, and a copy of someone else's id can never be registered
    // by the copier. An edit keeps the existing listing id (no new claim).
    final String existingId = widget.existing?.id ?? '';
    String id = existingId;
    if (id.isEmpty) {
      final api = ref.read(promotionApiClientProvider);
      if (!api.isConfigured) {
        if (!mounted) return;
        setState(() => _publishing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context)!.marketListingClaimFailed)),
        );
        return;
      }
      try {
        id = await api.claimListingId(privateKey: privateKey);
      } catch (e) {
        logger.w('Marketplace: listing id claim failed: $e');
        if (!mounted) return;
        setState(() => _publishing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context)!.marketListingClaimFailed)),
        );
        return;
      }
      if (!mounted) return;
    }
    final listing = Listing(
      id: id,
      title: _titleController.text.trim(),
      description: _descriptionController.text.trim(),
      category: _category!,
      subcategory: _subcategory,
      attributes: _collectedAttrs(),
      priceSats: int.parse(_priceController.text.trim()),
      fiatCode: fiatAmount == null ? null : fiatCode,
      fiatAmount: fiatAmount,
      photoUrls: photos,
      location: _locationController.text.trim().isEmpty
          ? null
          : _locationController.text.trim(),
      url: _urlController.text.trim().isEmpty
          ? null
          : _urlController.text.trim(),
      sellerPubkey: pubkey,
      sellerName: widget.existing?.sellerName,
    );

    // The card appears immediately: the listing is added to the local state
    // (and cached) before the relay round-trip.
    ref.read(listingPublishNotifierProvider).addLocal(listing);

    // Relay publish is best-effort: a node/relay problem must not lose the
    // listing the user just created on this device.
    var relayFailed = false;
    String? publishedEventId;
    Map<String, dynamic>? publishedEvent;
    try {
      final result = await service.publishListingEvent(
        privateKey: privateKey,
        listing: listing,
        sellerPubkey: pubkey,
      );
      publishedEventId = result.eventId;
      publishedEvent = result.event;
    } catch (e) {
      relayFailed = true;
      logger.w('Marketplace: relay publish failed: $e');
    }

    // Ownership registration: the backend pins this listing to the SIGNED
    // kind-30019 event (the ownership proof), authenticated as the owner
    // (NIP-98). Without a confirmed registration the listing exists on the
    // relay but cannot be promoted — that is enforced by the backend.
    //
    // A failed registration is stored (listing id + signed original event)
    // for a later retry with the SAME event; the listing is never duplicated.
    var ownershipRegistered = false;
    if (mounted &&
        publishedEvent != null &&
        publishedEventId != null &&
        publishedEventId.isNotEmpty) {
      final registration = ref.read(listingRegistrationServiceProvider);
      if (ref.read(promotionApiClientProvider).isConfigured) {
        // An edit publishes a NEW signed event for the same listing. If this
        // listing already has a pending registration, its ORIGINAL signed
        // event stays the ownership proof and the new event is only the
        // latest version. A new listing uses its own signed event as proof.
        final store = ref.read(listingRegistrationStoreProvider);
        final pending = await store.entryFor(pubkey, listing.id);
        if (!mounted) return;
        final proofEvent = pending?.originalEvent ?? publishedEvent;
        final proofEventId = pending?.originalEventId ?? publishedEventId;
        ownershipRegistered = await registration.register(
          privateKey: privateKey,
          ownerPubkey: pubkey,
          listingId: listing.id,
          originalEventId: proofEventId,
          originalEvent: proofEvent,
          latestEventId: publishedEventId,
        );
      }
    }

    if (!mounted) return;
    final message = relayFailed
        ? S.of(context)!.marketListingPublishedLocalOnly
        : !ownershipRegistered && ref.read(promotionApiClientProvider).isConfigured
            ? S.of(context)!.marketListingOwnershipNotRegistered
            : photoFailed
                ? S.of(context)!.marketListingPublishedNoPhoto
                : S.of(context)!.marketListingPublished;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
    // Optional paid promotion: the listing is published (for free) first;
    // only now does the promotion purchase screen open. Skipping it just
    // leaves the listing as an ordinary, non-featured one.
    if (_promoteAfterPublish && !_isEdit) {
      // Replace the create screen with the promotion screen so Back returns
      // to the marketplace rather than to the already-published form.
      context.pushReplacement('/listing/promote', extra: listing);
      return;
    }
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/marketplace');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final subcategories = marketplaceSubcategories(_category ?? '');
    final fields = _currentFields;

    final fiatCode = ref.watch(marketplaceFiatCodeProvider);
    final rate = ref.watch(exchangeRateProvider(fiatCode)).asData?.value;

    return Scaffold(
      backgroundColor: colors.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: colors.scaffoldBackground,
        foregroundColor: colors.textPrimary,
        // Always-visible back arrow (pops to the Marketplace; the form state
        // is kept if the user returns to the category picker in between).
        leading: const BackButton(),
        title: Text(_isEdit
            ? S.of(context)!.marketEditListing
            : S.of(context)!.marketCreateListing),
        actions: [
          // Explicit way to abandon the listing creation entirely.
          TextButton(
            onPressed: _publishing ? null : () => _cancelCreate(context),
            child: Text(S.of(context)!.cancel),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            // 1. Category: a tappable field that opens the full-screen picker
            // (a real route with a back arrow, so Back/gesture always work).
            _CategoryPickerField(
              label: S.of(context)!.marketFieldCategory,
              value: _category == null
                  ? null
                  : marketplaceCategoryLabel(context, _category!),
              hint: S.of(context)!.marketFieldCategory,
              errorText: _categoryError,
              onTap: _pickCategory,
            ),
            const SizedBox(height: 12),
            _CategoryPickerField(
              label: S.of(context)!.marketSubcategory,
              value: _subcategory == null
                  ? null
                  : marketplaceSubcategoryLabel(context, _subcategory!),
              hint: S.of(context)!.marketSubcategory,
              enabled: subcategories.isNotEmpty,
              onTap: _pickSubcategory,
            ),
            const SizedBox(height: 12),

            // 2. Price (sats) + informational fiat equivalent
            TextFormField(
              controller: _priceController,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: S.of(context)!.marketFieldPriceSats,
              ),
              onChanged: (_) => setState(() {}),
              validator: (v) {
                final n = int.tryParse((v ?? '').trim());
                if (n == null || n <= 0) {
                  return S.of(context)!.marketFieldPriceInvalid;
                }
                return null;
              },
            ),
            const SizedBox(height: 6),
            Builder(
              builder: (_) {
                final sats = int.tryParse(_priceController.text.trim());
                if (sats == null || sats <= 0 || rate == null || rate <= 0) {
                  return const SizedBox.shrink();
                }
                final fiat = sats / 100000000 * rate;
                return Text(
                  '≈ $fiatCode ${fiat.toStringAsFixed(2)}',
                  style: TextStyle(color: colors.textSubtle, fontSize: 12),
                );
              },
            ),
            const SizedBox(height: 12),

            // 3. Title
            TextFormField(
              controller: _titleController,
              maxLength: 80,
              decoration: InputDecoration(
                labelText: S.of(context)!.marketFieldTitle,
                counterText: '',
              ),
              validator: (v) => (v == null || v.trim().isEmpty)
                  ? S.of(context)!.marketFieldRequired
                  : null,
            ),
            const SizedBox(height: 12),

            // 4. Description
            TextFormField(
              controller: _descriptionController,
              maxLines: 5,
              decoration: InputDecoration(
                labelText: S.of(context)!.marketFieldDescription,
              ),
              validator: (v) => (v == null || v.trim().isEmpty)
                  ? S.of(context)!.marketFieldRequired
                  : null,
            ),
            const SizedBox(height: 20),

            // 5. Photos (up to kMarketplaceMaxPhotos, gallery or camera)
            Row(
              children: [
                Text(
                  S.of(context)!.marketFieldPhotos,
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Text(
                  '${_photoPaths.length}/$kMarketplaceMaxPhotos',
                  style: TextStyle(
                    color: colors.textSubtle,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 96,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final path in _photoPaths)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: path.startsWith('http')
                                ? Image.network(path,
                                    width: 96, height: 96, fit: BoxFit.cover)
                                : Image.file(File(path),
                                    width: 96, height: 96, fit: BoxFit.cover),
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            child: InkWell(
                              onTap: () =>
                                  setState(() => _photoPaths.remove(path)),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Icon(Icons.close,
                                    size: 18, color: Colors.white),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_photoPaths.length < kMarketplaceMaxPhotos) ...[
                    _photoPickerTile(
                      icon: Icons.photo_library_outlined,
                      label: S.of(context)!.marketPhotoGallery,
                      onTap: () => _pick(ImageSource.gallery),
                    ),
                    _photoPickerTile(
                      icon: Icons.photo_camera_outlined,
                      label: S.of(context)!.marketPhotoCamera,
                      onTap: () => _pick(ImageSource.camera),
                    ),
                  ],
                ],
              ),
            ),
            if (_photoPaths.length >= kMarketplaceMaxPhotos) ...[
              const SizedBox(height: 8),
              Text(
                S.of(context)!.marketPhotoLimitReached(kMarketplaceMaxPhotos),
                style: TextStyle(color: colors.textSubtle, fontSize: 12),
              ),
            ],
            const SizedBox(height: 20),

            // 6. Category-specific details
            if (fields.isNotEmpty) ...[
              Text(
                S.of(context)!.marketExtraFields,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              for (final f in fields)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _buildAttrField(context, f),
                ),
              const SizedBox(height: 8),
            ],

            // Optional location and reference URL
            TextFormField(
              controller: _locationController,
              decoration: InputDecoration(
                labelText: S.of(context)!.marketFieldLocationOptional,
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _urlController,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: S.of(context)!.marketFieldUrlOptional,
              ),
              validator: (v) {
                final s = (v ?? '').trim();
                if (s.isEmpty) return null;
                if (!s.startsWith('http://') && !s.startsWith('https://')) {
                  return S.of(context)!.marketFieldUrlInvalid;
                }
                return null;
              },
            ),
            const SizedBox(height: 24),

            // 6.5 Optional paid promotion ("Promote this listing").
            // A clearly visible but optional section; an ordinary listing is
            // still published for free when this stays unchecked.
            _buildPromotionSection(context),
            const SizedBox(height: 20),

            // 7. Review & publish
            FilledButton.icon(
              onPressed: _publishing ? null : _reviewAndPublish,
              icon: _publishing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.publish),
              label: Text(S.of(context)!.marketReviewAndPublish),
            ),
          ],
        ),
      ),
    );
  }

  /// The optional "want to feature your listing?" section.
  ///
  /// It explains the paid promotion, lets the seller opt in or leave it
  /// unchecked (free listing), and — when opted in — lists the durations and
  /// prices the backend actually offers (prices always come from the server;
  /// nothing is hardcoded here). The payment itself happens on the promo
  /// screen after the listing is published, so the listing is always created
  /// first and free.
  Widget _buildPromotionSection(BuildContext context) {
    final colors = AppTheme.colors(context);
    final packagesAsync = ref.watch(promotionPackagesProvider);
    final packages = packagesAsync.maybeWhen(
      data: (v) => v,
      orElse: () => const <PromotionPackage>[],
    );
    final pricesUnavailable =
        packagesAsync.hasError || (packagesAsync.hasValue && packages.isEmpty);

    return Container(
      padding: const EdgeInsets.all(14),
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
              Icon(Icons.star_rounded, color: colors.accent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  S.of(context)!.marketPromoteQuestion,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            S.of(context)!.marketPromoteSectionHint,
            style: TextStyle(color: colors.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 6),
          CheckboxListTile(
            key: const Key('promoteAfterPublishToggle'),
            value: _promoteAfterPublish,
            onChanged: _publishing
                ? null
                : (v) => setState(() => _promoteAfterPublish = v ?? false),
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              S.of(context)!.marketPromoteToggle,
              style: TextStyle(color: colors.textPrimary, fontSize: 14),
            ),
          ),
          if (_promoteAfterPublish) ...[
            const SizedBox(height: 4),
            if (packages.isNotEmpty)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in packages)
                    Chip(
                      label: Text(
                        '${S.of(context)!.marketPromoteDays(p.days)} · '
                        '${p.priceSats} sats',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 12,
                        ),
                      ),
                      backgroundColor: colors.scaffoldBackground,
                      side: BorderSide(color: colors.divider),
                    ),
                ],
              )
            else if (pricesUnavailable)
              Text(
                S.of(context)!.marketPromoteNotAvailable,
                style: TextStyle(color: colors.danger, fontSize: 12),
              ),
            const SizedBox(height: 8),
            Text(
              S.of(context)!.marketPromoteOneTimeNote,
              style: TextStyle(color: colors.textSubtle, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAttrField(BuildContext context, MarketplaceField f) {
    final controller = _attrControllers.putIfAbsent(f.key, TextEditingController.new);
    final label = marketplaceFieldLabel(context, f);
    switch (f.kind) {
      case MarketplaceFieldKind.choice:
        return DropdownButtonFormField<String>(
          value: f.options.contains(controller.text) ? controller.text : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: [
            for (final o in f.options)
              DropdownMenuItem(
                value: o,
                child: Text(marketplaceOptionLabel(context, o),
                    overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) => setState(() => controller.text = v ?? ''),
        );
      case MarketplaceFieldKind.number:
        return TextFormField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: label),
        );
      case MarketplaceFieldKind.multiline:
        return TextFormField(
          controller: controller,
          maxLines: 3,
          decoration: InputDecoration(labelText: label),
        );
      case MarketplaceFieldKind.text:
        return TextFormField(
          controller: controller,
          decoration: InputDecoration(labelText: label),
        );
    }
  }

  Widget _photoPickerTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final colors = AppTheme.colors(context);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 96,
          height: 96,
          decoration: BoxDecoration(
            color: colors.cardBackground,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.divider),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: colors.textSecondary),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.textSecondary, fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Read-only, tappable field that shows the chosen category (or a hint) and
/// opens the full-screen category picker. It mirrors the look of an
/// [InputDecorator] so the form keeps its visual language, but it is a plain
/// [InkWell] — no overlay/dropdown route, so nothing can block Back.
class _CategoryPickerField extends StatelessWidget {
  final String label;
  final String? value;
  final String hint;
  final String? errorText;
  final bool enabled;
  final VoidCallback onTap;

  const _CategoryPickerField({
    required this.label,
    required this.value,
    required this.hint,
    this.errorText,
    this.enabled = true,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final hasValue = value != null && value!.isNotEmpty;
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(8),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          errorText: errorText,
          enabled: enabled,
          suffixIcon: Icon(Icons.chevron_right,
              color: enabled ? colors.textSecondary : colors.textInactive),
        ),
        isEmpty: !hasValue,
        child: Text(
          hasValue ? value! : hint,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: hasValue
                ? colors.textPrimary
                : (enabled ? colors.textSubtle : colors.textInactive),
            fontSize: 15,
          ),
        ),
      ),
    );
  }
}
