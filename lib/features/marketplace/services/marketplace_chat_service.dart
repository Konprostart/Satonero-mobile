import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_message.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';
import 'package:satonero_mobile/shared/providers.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';

/// Marketplace conversations between a buyer and a seller.
///
/// This is a small, Marketplace-only channel built on the existing Nostr
/// service and the existing NIP-44 helpers:
///  * kind 14 (the direct-message kind the app already speaks),
///  * content encrypted with NIP-44 (sender private key + recipient pubkey),
///  * tags: `p` = recipient, `t` = satonero-marketplace-chat, `listing` = id.
///
/// The trade chat (order-scoped, keyed by session/trade keys) is untouched.
class MarketplaceChatService {
  static const int kindDm = 14;
  static const String chatTag = 'satonero-marketplace-chat';

  /// Overlap subtracted from a stored `since` cursor: a slow relay can deliver
  /// an event slightly after its timestamp, and the id dedup absorbs the
  /// replayed tail.
  static const Duration cursorOverlap = Duration(minutes: 30);

  final NostrService _nostr;

  MarketplaceChatService(this._nostr);

  /// Publishes one message to [peerPubkey] about [listingId] and returns the
  /// stored message (with the real Nostr event id). Throws when the relay
  /// publish failed, so the caller never marks an unconfirmed message as sent.
  Future<MarketplaceMessage> sendMessage({
    required String privateKey,
    required String myPubkey,
    required String peerPubkey,
    required String listingId,
    required String text,
  }) async {
    final body = text.trim();
    if (body.isEmpty) {
      throw ArgumentError('Empty message');
    }
    final cipher = await NostrUtils.encryptNIP44(body, privateKey, peerPubkey);
    final event = NostrUtils.createEvent(
      kind: kindDm,
      content: cipher,
      privateKey: privateKey,
      tags: [
        ['p', peerPubkey],
        ['t', chatTag],
        ['listing', listingId],
      ],
    );
    await _nostr.publishEvent(event);
    return MarketplaceMessage(
      id: event.id ?? '',
      listingId: listingId,
      fromPubkey: myPubkey,
      toPubkey: peerPubkey,
      text: body,
      createdAt: event.createdAt ?? DateTime.now(),
    );
  }

  /// Filter for the pair me <-> peer (both directions).
  NostrFilter _pairFilter(String peerPubkey, String myPubkey, {DateTime? since}) {
    return NostrFilter(
      kinds: [kindDm],
      authors: [peerPubkey, myPubkey],
      additionalFilters: {
        '#t': [chatTag],
      },
      limit: 300,
      since: since,
    );
  }

  /// Filter for everything addressed to me (inbox sync / live inbox).
  ///
  /// Public and static so the background notification service subscribes to
  /// exactly the same filter the foreground inbox uses.
  static NostrFilter inboxFilterFor(String myPubkey, {DateTime? since}) {
    return NostrFilter(
      kinds: [kindDm],
      additionalFilters: {
        '#t': [chatTag],
        '#p': [myPubkey],
      },
      limit: 300,
      since: since,
    );
  }

  NostrFilter _inboxFilter(String myPubkey, {DateTime? since}) =>
      inboxFilterFor(myPubkey, since: since);

  /// Fetches the conversation history between me and [peerPubkey].
  Future<List<MarketplaceMessage>> fetchConversation({
    required String privateKey,
    required String myPubkey,
    required String peerPubkey,
    DateTime? since,
  }) async {
    final events =
        await _nostr.fetchEvents(_pairFilter(peerPubkey, myPubkey, since: since));
    final out = <MarketplaceMessage>[];
    for (final e in events) {
      final msg = await _decode(e, privateKey, myPubkey);
      if (msg != null) out.add(msg);
    }
    out.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return out;
  }

  /// Live subscription for new messages between me and [peerPubkey].
  Stream<MarketplaceMessage> watchConversation({
    required String privateKey,
    required String myPubkey,
    required String peerPubkey,
  }) {
    final request = NostrRequest(filters: [_pairFilter(peerPubkey, myPubkey)]);
    return _nostr
        .subscribeToEvents(request)
        .asyncMap((e) => _decode(e, privateKey, myPubkey))
        .where((m) => m != null)
        .cast<MarketplaceMessage>();
  }

  /// Fetches every Marketplace message addressed to me (all conversations).
  Future<List<MarketplaceMessage>> fetchInbox({
    required String privateKey,
    required String myPubkey,
    DateTime? since,
  }) async {
    final events = await _nostr.fetchEvents(_inboxFilter(myPubkey, since: since));
    final out = <MarketplaceMessage>[];
    for (final e in events) {
      final msg = await _decode(e, privateKey, myPubkey);
      if (msg != null) out.add(msg);
    }
    return out;
  }

  /// Live subscription for every Marketplace message addressed to me.
  Stream<MarketplaceMessage> watchInbox({
    required String privateKey,
    required String myPubkey,
  }) {
    final request = NostrRequest(filters: [_inboxFilter(myPubkey)]);
    return _nostr
        .subscribeToEvents(request)
        .asyncMap((e) => _decode(e, privateKey, myPubkey))
        .where((m) => m != null)
        .cast<MarketplaceMessage>();
  }

  /// Decodes one kind-14 event into a message. The peer is derived from the
  /// event author, so the same decoder serves the pair view and the inbox.
  ///
  /// Static so the background notification service can reuse the exact same
  /// decoding (NIP-44 with the master key) without a second implementation.
  static Future<MarketplaceMessage?> decodeEvent(
    NostrEvent event, {
    required String privateKey,
    required String myPubkey,
  }) async {
    try {
      if (event.kind != kindDm) return null;
      final tags = event.tags ?? [];
      bool isMarketplaceChat = false;
      String? listingId;
      String? recipient;
      for (final t in tags) {
        if (t.isEmpty) continue;
        if (t[0] == 't' && t.length > 1 && t[1] == chatTag) {
          isMarketplaceChat = true;
        }
        if (t[0] == 'listing' && t.length > 1) listingId = t[1];
        if (t[0] == 'p' && t.length > 1) recipient = t[1];
      }
      if (!isMarketplaceChat) return null;

      final from = event.pubkey;
      final isFromMe = from.toLowerCase() == myPubkey.toLowerCase();
      // The recipient must be me (incoming) or the peer I wrote to (own echo).
      if (recipient != null &&
          recipient.toLowerCase() != myPubkey.toLowerCase() &&
          isFromMe == false) {
        return null;
      }
      if (!isFromMe && recipient == null) {
        // Without a recipient tag we cannot tell who it was for.
        return null;
      }

      final other = isFromMe ? (recipient ?? '') : from;
      if (other.isEmpty) return null;

      final text = await NostrUtils.decryptNIP44(
        event.content ?? '',
        privateKey,
        other,
      );

      return MarketplaceMessage(
        id: event.id ?? '',
        listingId: listingId ?? '',
        fromPubkey: from,
        toPubkey: isFromMe ? other : myPubkey,
        text: text,
        createdAt: event.createdAt ?? DateTime.now(),
      );
    } catch (e) {
      logger.w('Marketplace chat: undecodable message ignored: $e');
      return null;
    }
  }

  Future<MarketplaceMessage?> _decode(
    NostrEvent event,
    String privateKey,
    String myPubkey,
  ) =>
      decodeEvent(event, privateKey: privateKey, myPubkey: myPubkey);
}

final marketplaceChatServiceProvider = Provider<MarketplaceChatService>((ref) {
  return MarketplaceChatService(ref.watch(nostrServiceProvider));
});
