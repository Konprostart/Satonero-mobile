import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/marketplace_actions.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:uuid/uuid.dart';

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
  final _fiatController = TextEditingController();
  final _picker = ImagePicker();

  String _category = kMarketplaceCategories.first;
  final List<String> _photoPaths = [];
  bool _publishing = false;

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
      _fiatController.text = e.fiatAmount?.toStringAsFixed(2) ?? '';
      _category = kMarketplaceCategories.contains(e.category)
          ? e.category
          : kMarketplaceCategories.first;
      _photoPaths.addAll(e.photoUrls);
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _priceController.dispose();
    _descriptionController.dispose();
    _locationController.dispose();
    _urlController.dispose();
    _fiatController.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    if (_photoPaths.length >= kMarketplaceMaxPhotos) return;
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

  Future<void> _publish() async {
    if (!_formKey.currentState!.validate()) return;
    final privateKey = ref.read(currentUserPrivateKeyProvider);
    final pubkey = ref.read(currentUserPublicKeyProvider);
    if (privateKey == null || pubkey == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.of(context)!.marketKeyNotReady)),
      );
      return;
    }

    setState(() => _publishing = true);
    try {
      final service = ref.read(listingServiceProvider);

      // Upload new local photos (existing URL entries are kept as-is).
      final photos = <String>[];
      final localPaths = _photoPaths.where((p) => !p.startsWith('http')).toList();
      final existingUrls = _photoPaths.where((p) => p.startsWith('http')).toList();
      photos.addAll(existingUrls);
      if (localPaths.isNotEmpty) {
        photos.addAll(await service.uploadPhotos(localPaths));
      }

      final id = widget.existing?.id ?? const Uuid().v4();
      final priceSats = int.parse(_priceController.text.trim());
      final fiatText = _fiatController.text.trim().replaceAll(',', '.');
      final listing = Listing(
        id: id,
        title: _titleController.text.trim(),
        description: _descriptionController.text.trim(),
        category: _category,
        priceSats: priceSats,
        fiatCode: fiatText.isEmpty ? null : 'USD',
        fiatAmount: fiatText.isEmpty ? null : double.tryParse(fiatText),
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

      await service.publishListing(
        privateKey: privateKey,
        listing: listing,
        sellerPubkey: pubkey,
      );

      ref.read(listingPublishNotifierProvider).addLocal(listing);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.of(context)!.marketListingPublished)),
      );
      context.pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _publishing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.of(context)!.marketListingPublishError)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);

    return Scaffold(
      backgroundColor: colors.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: colors.scaffoldBackground,
        foregroundColor: colors.textPrimary,
        title: Text(_isEdit
            ? S.of(context)!.marketEditListing
            : S.of(context)!.marketCreateListing),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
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
            DropdownButtonFormField<String>(
              value: _category,
              decoration: InputDecoration(
                labelText: S.of(context)!.marketFieldCategory,
              ),
              items: kMarketplaceCategories
                  .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                  .toList(),
              onChanged: (v) => setState(() => _category = v ?? _category),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _priceController,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: S.of(context)!.marketFieldPriceSats,
              ),
              validator: (v) {
                final n = int.tryParse((v ?? '').trim());
                if (n == null || n <= 0) {
                  return S.of(context)!.marketFieldPriceInvalid;
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _fiatController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: S.of(context)!.marketFieldFiatOptional,
                helperText: S.of(context)!.marketFieldFiatHelper,
              ),
            ),
            const SizedBox(height: 12),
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
            const SizedBox(height: 12),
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
            const SizedBox(height: 20),
            Text(
              S.of(context)!.marketFieldPhotos,
              style: TextStyle(
                color: colors.textSecondary,
                fontWeight: FontWeight.w700,
              ),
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
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _publishing ? null : _publish,
              child: _publishing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(S.of(context)!.marketPublish),
            ),
          ],
        ),
      ),
    );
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
