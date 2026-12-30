import 'dart:convert';
import 'dart:io';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/features/key_manager/key_manager_provider.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';
import 'package:satonero_mobile/services/image_upload_service.dart';
import 'package:satonero_mobile/shared/providers.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';

/// Result of publishing a Marketplace listing: the stable listing id (`d` tag
/// and `content.listingId`), the Nostr event id and the SIGNED kind-30019
/// event itself.
///
/// The signed event is the ownership proof the backend verifies at publish
/// time (POST /marketplace/listings/register): its signature, kind, d-tag,
/// listingId and author are checked against the NIP-98 identity. The event
/// map is stored together with the pending registration so a retry always
/// re-sends the exact same signed original event.
class PublishListingResult {
  final String listingId;

  /// Hex event id of the published kind-30019 event (null only if the local
  /// event had no id, which cannot happen for a signed event).
  final String? eventId;

  /// The signed event as a JSON map (`id`, `pubkey`, `created_at`, `kind`,
  /// `tags`, `content`, `sig`). Sent to the ownership registry.
  final Map<String, dynamic>? event;

  const PublishListingResult({
    required this.listingId,
    required this.eventId,
    this.event,
  });
}

/// Nostr classifieds (NIP-15 style) for the Satonero Marketplace.
///
/// Uses the existing [NostrService] for publish/subscribe and the existing
/// [ImageUploadService] (Blossom) for photos. Photos are stored as URLs inside
/// the event content — never base64.
class ListingService {
  static const int kindClassified = 30019;
  static const String dTagPrefix = 'satonero-marketplace';
  static const String tTag = 'satonero-marketplace';

  final NostrService _nostr;
  final ImageUploadService _imageUpload;

  ListingService(this._nostr, {ImageUploadService? imageUpload})
      : _imageUpload = imageUpload ?? ImageUploadService();

  /// Publish (or republish, for an edit) a listing.
  ///
  /// Returns the published listing id (the `d`-tag `listingId`), unchanged.
  /// The SIGNED event (id + serialized event) is exposed separately by
  /// [publishListingEvent] — it is the ownership proof sent to
  /// `/marketplace/listings/register` at publish time.
  Future<String> publishListing({
    required String privateKey,
    required Listing listing,
    required String sellerPubkey,
    String? sellerName,
  }) async {
    final result = await publishListingEvent(
      privateKey: privateKey,
      listing: listing,
      sellerPubkey: sellerPubkey,
      sellerName: sellerName,
    );
    return result.listingId;
  }

  /// Publish (or republish, for an edit) a listing and return both the
  /// listing id and the **event id** of the published kind-30019 event.
  ///
  /// The event id is the cryptographic proof of ownership the backend pins
  /// when the listing is registered (`listing_ownership.original_event_id`).
  Future<PublishListingResult> publishListingEvent({
    required String privateKey,
    required Listing listing,
    required String sellerPubkey,
    String? sellerName,
  }) async {
    final dTag = _dTag(listing.id);
    final content = listing.copyWith(
      sellerPubkey: sellerPubkey,
      sellerName: sellerName ?? listing.sellerName,
    ).toContentMap();

    final tags = <List<String>>[
      ['d', dTag],
      ['t', tTag],
      ['t', 'marketplace'],
      ['t', 'classifieds'],
      ['t', listing.category.toLowerCase()],
      ['p', sellerPubkey],
      ['k', '30019'],
    ];
    if (listing.location != null && listing.location!.trim().isNotEmpty) {
      tags.add(['location', listing.location!.trim()]);
    }

    final event = NostrUtils.createEvent(
      kind: kindClassified,
      content: jsonEncode(content),
      privateKey: privateKey,
      tags: tags,
    );

    await _nostr.publishEvent(event);
    final listingId = listing.id.isNotEmpty ? listing.id : (event.id ?? '');
    return PublishListingResult(
      listingId: listingId,
      eventId: event.id,
      event: event.toMap(),
    );
  }

  /// Replace an existing listing (NIP-33: same `d` tag supersedes the old
  /// event).
  Future<String> updateListing({
    required String privateKey,
    required Listing listing,
    required String sellerPubkey,
  }) {
    return publishListing(
      privateKey: privateKey,
      listing: listing,
      sellerPubkey: sellerPubkey,
    );
  }

  /// Delete a listing by publishing a NIP-09 deletion request plus an empty
  /// replacement event for the addressable identifier.
  Future<void> deleteListing({
    required String privateKey,
    required String listingId,
    required String sellerPubkey,
  }) async {
    final dTag = _dTag(listingId);
    final deletion = NostrUtils.createEvent(
      kind: 5,
      content: 'Listing deleted by seller',
      privateKey: privateKey,
      tags: [
        ['a', '$kindClassified:$sellerPubkey:$dTag'],
        ['k', '$kindClassified'],
        ['t', tTag],
      ],
    );
    await _nostr.publishEvent(deletion);
  }

  /// Subscribe to every listing on the Marketplace relays.
  Stream<Listing> watchListings() {
    final filter = NostrFilter(
      kinds: [kindClassified],
      additionalFilters: {
        '#t': [tTag],
      },
      limit: 500,
    );
    final request = NostrRequest(filters: [filter]);
    return _nostr.subscribeToEvents(request).map((event) {
      return _fromEvent(event);
    }).where((l) => l != null).cast<Listing>();
  }

  /// Fetch current listings once.
  Future<List<Listing>> fetchListings({int limit = 200}) async {
    final filter = NostrFilter(
      kinds: [kindClassified],
      additionalFilters: {
        '#t': [tTag],
      },
      limit: limit,
    );
    final events = await _nostr.fetchEvents(filter);
    final listings = <Listing>[];
    for (final e in events) {
      final l = _fromEvent(e);
      if (l != null) listings.add(l);
    }
    listings.sort((a, b) =>
        (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
    return listings;
  }

  /// Fetch a single listing by id.
  Future<Listing?> fetchListing(String id) async {
    final filter = NostrFilter(
      kinds: [kindClassified],
      additionalFilters: {
        '#d': [_dTag(id)],
      },
      limit: 5,
    );
    final events = await _nostr.fetchEvents(filter);
    for (final e in events) {
      final l = _fromEvent(e);
      if (l != null && l.id == id) return l;
    }
    return null;
  }

  Listing? _fromEvent(NostrEvent event) {
    try {
      if (event.kind != kindClassified) return null;
      final raw = jsonDecode(event.content ?? '{}');
      if (raw is! Map<String, dynamic>) return null;
      if (raw['type'] != 'satonero_marketplace_listing') return null;
      final listing = Listing.fromContentMap(
        raw,
        eventId: event.id,
        sellerPubkey: event.pubkey,
        createdAt: event.createdAt,
      );
      if (listing.title.trim().isEmpty) return null;
      return listing;
    } catch (e) {
      logger.w('Marketplace: ignoring malformed listing event: $e');
      return null;
    }
  }

  String _dTag(String listingId) =>
      listingId.isEmpty ? dTagPrefix : '$dTagPrefix:$listingId';

  /// Upload up to [kMarketplaceMaxPhotos] picked photos via Blossom and return
  /// their URLs. Uses the existing image pipeline (sanitisation + upload).
  Future<List<String>> uploadPhotos(List<String> filePaths) async {
    final urls = <String>[];
    for (final path in filePaths.take(kMarketplaceMaxPhotos)) {
      urls.add(await _imageUpload.uploadImage(File(path)));
    }
    return urls;
  }
}

final listingServiceProvider = Provider<ListingService>((ref) {
  final nostr = ref.watch(nostrServiceProvider);
  return ListingService(nostr);
});

/// Current user's private key (master key) for signing listing events.
final currentUserPrivateKeyProvider = Provider<String?>((ref) {
  final keyManager = ref.watch(keyManagerProvider);
  final pk = keyManager.masterKeyPair;
  if (pk == null) return null;
  return pk.private;
});

/// Current user's public key.
final currentUserPublicKeyProvider = Provider<String?>((ref) {
  final keyManager = ref.watch(keyManagerProvider);
  return keyManager.masterKeyPair?.public;
});
