import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sembast/sembast.dart';
import 'package:satonero_mobile/data/repositories/event_storage.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_message.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/providers/mostro_service_provider.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';

/// Local storage for Marketplace conversations.
///
/// Messages go into the existing sembast `events` store under their own record
/// type (`marketplace_chat`), the same additive way the trade chat keeps its
/// `chat` records. Nothing in the trade chat, its queries or the storage pruner
/// is touched: the pruner only looks at `chat`, `dispute_chat` and reservation
/// records.
class MarketplaceChatStore {
  static const String recordType = 'marketplace_chat';
  static const String _readPrefix = 'marketplace_chat_read_';
  static const String _syncPrefix = 'marketplace_chat_sync_';

  final EventStorage _events;
  final SharedPreferencesAsync _prefs;

  MarketplaceChatStore(this._events, this._prefs);

  /// Stable conversation id for a pair of participants (order-independent).
  static String conversationId(String a, String b) {
    final x = a.toLowerCase();
    final y = b.toLowerCase();
    return x.compareTo(y) <= 0 ? '$x:$y' : '$y:$x';
  }

  /// Persists one message. Keyed by the Nostr event id, so a re-delivered or
  /// re-synced event overwrites the same record instead of duplicating it.
  Future<void> saveMessage(MarketplaceMessage m) async {
    try {
      await _events.putItem(m.id, {
        'type': recordType,
        'id': m.id,
        'created_at': m.createdAt.millisecondsSinceEpoch ~/ 1000,
        'listing': m.listingId,
        'from': m.fromPubkey.toLowerCase(),
        'to': m.toPubkey.toLowerCase(),
        'conv': conversationId(m.fromPubkey, m.toPubkey),
        'text': m.text,
      });
    } catch (e) {
      logger.w('Marketplace chat store: save failed: $e');
    }
  }

  Future<void> saveAll(Iterable<MarketplaceMessage> messages) async {
    for (final m in messages) {
      await saveMessage(m);
    }
  }

  /// All stored messages of one conversation, oldest first.
  Future<List<MarketplaceMessage>> messagesFor(String conversationId) async {
    try {
      final rows = await _events.find(
        filter: Filter.and([
          _events.eq('type', recordType),
          _events.eq('conv', conversationId),
        ]),
        sort: [SortOrder('created_at', true), SortOrder('id', true)],
      );
      return rows.map(_fromRecord).whereType<MarketplaceMessage>().toList();
    } catch (e) {
      logger.w('Marketplace chat store: read failed: $e');
      return const [];
    }
  }

  /// All stored messages, newest first (used by the inbox).
  Future<List<MarketplaceMessage>> allMessages() async {
    try {
      final rows = await _events.find(
        filter: _events.eq('type', recordType),
        sort: [SortOrder('created_at', false), SortOrder('id', false)],
      );
      return rows.map(_fromRecord).whereType<MarketplaceMessage>().toList();
    } catch (e) {
      logger.w('Marketplace chat store: inbox read failed: $e');
      return const [];
    }
  }

  /// Conversations with their last message and unread count, newest first.
  Future<List<MarketplaceConversation>> conversations(String myPubkey) async {
    final messages = await allMessages();
    if (messages.isEmpty) return const [];
    final me = myPubkey.toLowerCase();
    final byConv = <String, List<MarketplaceMessage>>{};
    for (final m in messages) {
      final id = conversationId(m.fromPubkey, m.toPubkey);
      byConv.putIfAbsent(id, () => []).add(m);
    }
    final out = <MarketplaceConversation>[];
    for (final entry in byConv.entries) {
      final list = entry.value; // already newest first
      final last = list.first;
      final peer = last.peerFor(me);
      final lastRead = await readMarker(entry.key);
      var unread = 0;
      for (final m in list) {
        if (m.isMine(me)) continue;
        if (lastRead == null || m.createdAt.isAfter(lastRead)) unread++;
      }
      String? listingId;
      for (final m in list) {
        if (m.listingId.isNotEmpty) {
          listingId = m.listingId;
          break;
        }
      }
      out.add(MarketplaceConversation(
        id: entry.key,
        peerPubkey: peer,
        listingId: listingId,
        lastMessage: last,
        unread: unread,
      ));
    }
    out.sort((a, b) =>
        (b.updatedAt ?? DateTime(0)).compareTo(a.updatedAt ?? DateTime(0)));
    return out;
  }

  Future<int> unreadTotal(String myPubkey) async {
    final list = await conversations(myPubkey);
    return list.fold<int>(0, (sum, c) => sum + c.unread);
  }

  // ── Read markers ────────────────────────────────────────────────────────

  Future<DateTime?> readMarker(String conversationId) async {
    try {
      final seconds = await _prefs.getInt('$_readPrefix$conversationId');
      if (seconds == null) return null;
      return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
    } catch (_) {
      return null;
    }
  }

  Future<void> markRead(String conversationId, {DateTime? at}) async {
    try {
      final value = (at ?? DateTime.now().toUtc())
          .millisecondsSinceEpoch ~/ 1000;
      await _prefs.setInt('$_readPrefix$conversationId', value);
    } catch (e) {
      logger.w('Marketplace chat store: markRead failed: $e');
    }
  }

  // ── Sync cursor ─────────────────────────────────────────────────────────

  Future<DateTime?> lastSync(String scope) async {
    try {
      final seconds = await _prefs.getInt('$_syncPrefix$scope');
      if (seconds == null) return null;
      return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
    } catch (_) {
      return null;
    }
  }

  Future<void> setLastSync(String scope, DateTime at) async {
    try {
      await _prefs.setInt(
          '$_syncPrefix$scope', at.toUtc().millisecondsSinceEpoch ~/ 1000);
    } catch (e) {
      logger.w('Marketplace chat store: cursor write failed: $e');
    }
  }

  MarketplaceMessage? _fromRecord(Map<String, dynamic> row) {
    final id = row['id']?.toString() ?? '';
    final from = row['from']?.toString() ?? '';
    final to = row['to']?.toString() ?? '';
    if (id.isEmpty || from.isEmpty || to.isEmpty) return null;
    final seconds = row['created_at'];
    return MarketplaceMessage(
      id: id,
      listingId: row['listing']?.toString() ?? '',
      fromPubkey: from,
      toPubkey: to,
      text: row['text']?.toString() ?? '',
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (seconds is int ? seconds : int.tryParse('$seconds') ?? 0) * 1000,
        isUtc: true,
      ),
    );
  }
}

final marketplaceChatStoreProvider = Provider<MarketplaceChatStore>((ref) {
  return MarketplaceChatStore(
    ref.watch(eventStorageProvider),
    ref.watch(sharedPreferencesProvider),
  );
});
