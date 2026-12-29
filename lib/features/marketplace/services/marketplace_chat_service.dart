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

  final NostrService _nostr;

  MarketplaceChatService(this._nostr);

  /// Sends one message to [peerPubkey] about [listingId].
  Future<void> sendMessage({
    required String privateKey,
    required String myPubkey,
    required String peerPubkey,
    required String listingId,
    required String text,
  }) async {
    final body = text.trim();
    if (body.isEmpty) return;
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
  }

  NostrFilter _filter(String peerPubkey, String myPubkey) => NostrFilter(
        kinds: [kindDm],
        authors: [peerPubkey, myPubkey],
        additionalFilters: {
          '#t': [chatTag],
        },
        limit: 300,
      );

  /// Fetches the conversation history between me and [peerPubkey].
  Future<List<MarketplaceMessage>> fetchConversation({
    required String privateKey,
    required String myPubkey,
    required String peerPubkey,
  }) async {
    final events = await _nostr.fetchEvents(_filter(peerPubkey, myPubkey));
    final out = <MarketplaceMessage>[];
    for (final e in events) {
      final msg = await _decode(e, privateKey, myPubkey, peerPubkey);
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
    final request = NostrRequest(filters: [_filter(peerPubkey, myPubkey)]);
    return _nostr.subscribeToEvents(request).asyncMap((e) async {
      final msg = await _decode(e, privateKey, myPubkey, peerPubkey);
      return msg;
    }).where((m) => m != null).cast<MarketplaceMessage>();
  }

  Future<MarketplaceMessage?> _decode(
    NostrEvent event,
    String privateKey,
    String myPubkey,
    String peerPubkey,
  ) async {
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
      // Only the pair I care about (me <-> peer).
      final isKnownPeer = from == peerPubkey || from == myPubkey;
      if (!isKnownPeer) return null;
      if (recipient != null &&
          recipient != myPubkey &&
          recipient != peerPubkey) {
        return null;
      }

      final other = from == myPubkey ? peerPubkey : from;
      final text = await NostrUtils.decryptNIP44(
        event.content ?? '',
        privateKey,
        other,
      );

      return MarketplaceMessage(
        id: event.id ?? '',
        listingId: listingId ?? '',
        fromPubkey: from,
        toPubkey: recipient ?? (from == myPubkey ? peerPubkey : myPubkey),
        text: text,
        createdAt: event.createdAt ?? DateTime.now(),
      );
    } catch (e) {
      logger.w('Marketplace chat: undecodable message ignored: $e');
      return null;
    }
  }
}

final marketplaceChatServiceProvider = Provider<MarketplaceChatService>((ref) {
  return MarketplaceChatService(ref.watch(nostrServiceProvider));
});
