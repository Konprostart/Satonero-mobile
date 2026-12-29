import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/data/repositories/event_storage.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_message.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_chat_store.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Marketplace chat storage: local persistence, no duplicates, conversation
/// grouping and unread bookkeeping. Uses the same sembast `events` store as
/// the trade chat, under its own record type.
void main() {
  const alice = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const bob = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

  late MarketplaceChatStore store;

  MarketplaceMessage msg({
    required String id,
    required String from,
    required String to,
    required String text,
    required int seconds,
    String listing = 'l-1',
  }) {
    return MarketplaceMessage(
      id: id,
      listingId: listing,
      fromPubkey: from,
      toPubkey: to,
      text: text,
      createdAt: DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true),
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final db = await newDatabaseFactoryMemory().openDatabase('mp_chat_test.db');
    store = MarketplaceChatStore(EventStorage(db: db), SharedPreferencesAsync());
  });

  test('conversationId is order independent and case insensitive', () {
    expect(
      MarketplaceChatStore.conversationId(alice, bob),
      MarketplaceChatStore.conversationId(bob.toUpperCase(), alice),
    );
  });

  test('messages persist and come back oldest first', () async {
    await store.saveMessage(msg(
        id: 'e2', from: bob, to: alice, text: 'hi', seconds: 200));
    await store.saveMessage(msg(
        id: 'e1', from: alice, to: bob, text: 'hello', seconds: 100));

    final conv = MarketplaceChatStore.conversationId(alice, bob);
    final list = await store.messagesFor(conv);
    expect(list.map((m) => m.id), ['e1', 'e2']);
    expect(list.first.text, 'hello');
    expect(list.first.listingId, 'l-1');
  });

  test('saving the same event id twice does not duplicate', () async {
    final m = msg(id: 'same', from: alice, to: bob, text: 'x', seconds: 10);
    await store.saveMessage(m);
    await store.saveMessage(m);
    final list = await store.messagesFor(
        MarketplaceChatStore.conversationId(alice, bob));
    expect(list.length, 1);
  });

  test('conversations group by pair with last message and unread count',
      () async {
    await store.saveMessage(msg(
        id: 'a1', from: alice, to: bob, text: 'hello', seconds: 100));
    await store.saveMessage(msg(
        id: 'a2', from: bob, to: alice, text: 'hi there', seconds: 200));
    await store.saveMessage(msg(
        id: 'a3', from: alice, to: bob, text: 'is it available?', seconds: 300));

    final convs = await store.conversations(alice);
    expect(convs.length, 1);
    final c = convs.first;
    expect(c.peerPubkey, bob);
    expect(c.lastMessage?.text, 'is it available?');
    // Only Bob's message (a2) is unread for Alice; her own messages are not.
    expect(c.unread, 1);
  });

  test('markRead clears unread and survives a reread', () async {
    await store.saveMessage(msg(
        id: 'b1', from: bob, to: alice, text: 'ping', seconds: 100));
    final conv = MarketplaceChatStore.conversationId(alice, bob);
    expect((await store.conversations(alice)).first.unread, 1);

    await store.markRead(conv, at: DateTime.now().toUtc());
    expect((await store.conversations(alice)).first.unread, 0);
  });

  test('sync cursor round-trips', () async {
    expect(await store.lastSync('conv:x'), isNull);
    final at = DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000,
        isUtc: true);
    await store.setLastSync('conv:x', at);
    expect((await store.lastSync('conv:x'))!.millisecondsSinceEpoch,
        at.millisecondsSinceEpoch);
  });
}
