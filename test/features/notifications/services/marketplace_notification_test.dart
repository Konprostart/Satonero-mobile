import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_chat_service.dart';
import 'package:satonero_mobile/features/notifications/services/background_notification_service.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';

/// Marketplace notifications: the tap route and the NIP-44 decoder the
/// background isolate shares with the foreground inbox.
void main() {
  group('resolveNotificationRoute — marketplace_chat', () {
    test('opens the existing Marketplace chat for the peer', () {
      final payload = jsonEncode({
        'type': 'marketplace_chat',
        'peer': 'c' * 64,
        'listing': 'listing-1',
      });
      expect(resolveNotificationRoute(payload), '/marketplace_chat/${'c' * 64}');
    });

    test('falls back to notifications when the peer is missing', () {
      final payload = jsonEncode({
        'type': 'marketplace_chat',
        'listing': 'listing-1',
      });
      expect(resolveNotificationRoute(payload), '/notifications');
    });

    test('does not change the existing trade chat route', () {
      final payload = jsonEncode({'type': 'peer_chat', 'orderId': 'o-1'});
      expect(resolveNotificationRoute(payload), '/chat_room/o-1');
    });
  });

  group('MarketplaceChatService.decodeEvent', () {
    final me = NostrKeyPairs(
      private:
          '0000000000000000000000000000000000000000000000000000000000000003',
    );
    final peer = NostrKeyPairs(
      private:
          '0000000000000000000000000000000000000000000000000000000000000004',
    );

    Future<NostrEvent> encryptFrom(
      NostrKeyPairs sender,
      String text, {
      String? listing = 'l-1',
      bool withMarketplaceTag = true,
    }) async {
      final cipher = await NostrUtils.encryptNIP44(text, sender.private, me.public);
      return NostrEvent(
        id: 'id-${text.hashCode}',
        kind: 14,
        content: cipher,
        sig: 'sig',
        pubkey: sender.public,
        createdAt: DateTime.utc(2026, 12, 29),
        tags: [
          ['p', me.public],
          if (withMarketplaceTag) ['t', MarketplaceChatService.chatTag],
          if (listing != null) ['listing', listing],
        ],
      );
    }

    test('decodes a peer marketplace message with NIP-44', () async {
      final event = await encryptFrom(peer, 'hello seller');
      final msg = await MarketplaceChatService.decodeEvent(
        event,
        privateKey: me.private,
        myPubkey: me.public,
      );
      expect(msg, isNotNull);
      expect(msg!.text, 'hello seller');
      expect(msg.fromPubkey, peer.public);
      expect(msg.listingId, 'l-1');
    });

    test('ignores a kind-14 event without the marketplace tag', () async {
      final event = await encryptFrom(peer, 'trade msg', withMarketplaceTag: false);
      final msg = await MarketplaceChatService.decodeEvent(
        event,
        privateKey: me.private,
        myPubkey: me.public,
      );
      expect(msg, isNull);
    });

    test('own message is decoded but flagged as mine', () async {
      final event = await encryptFrom(me, 'my message');
      final msg = await MarketplaceChatService.decodeEvent(
        event,
        privateKey: me.private,
        myPubkey: me.public,
      );
      expect(msg, isNotNull);
      expect(msg!.isMine(me.public), isTrue);
      expect(msg.text, 'my message');
    });

    test('inbox filter targets kind 14, the marketplace tag and #p me', () {
      final f = MarketplaceChatService.inboxFilterFor(me.public).toMap();
      expect(f['kinds'], [14]);
      expect(f['#t'], [MarketplaceChatService.chatTag]);
      expect(f['#p'], [me.public]);
    });
  });
}
