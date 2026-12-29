import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_message.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_chat_service.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_chat_store.dart';
import 'package:satonero_mobile/services/logger_service.dart';

class MarketplaceInboxState {
  final List<MarketplaceConversation> conversations;
  final int unreadTotal;
  final bool loading;
  final String? error;

  const MarketplaceInboxState({
    this.conversations = const [],
    this.unreadTotal = 0,
    this.loading = true,
    this.error,
  });

  MarketplaceInboxState copyWith({
    List<MarketplaceConversation>? conversations,
    int? unreadTotal,
    bool? loading,
    String? error,
    bool clearError = false,
  }) {
    return MarketplaceInboxState(
      conversations: conversations ?? this.conversations,
      unreadTotal: unreadTotal ?? this.unreadTotal,
      loading: loading ?? this.loading,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Keeps the Marketplace inbox: local conversations first, then a Nostr sync
/// and a live subscription for everything addressed to this user.
///
/// It is Marketplace-only state; the trade chat has its own providers and none
/// of them is used or modified here.
class MarketplaceInboxController extends StateNotifier<MarketplaceInboxState> {
  final Ref _ref;
  final MarketplaceChatStore _store;
  final MarketplaceChatService _service;

  StreamSubscription<MarketplaceMessage>? _sub;
  bool _syncing = false;
  bool _autoLoadStarted = false;

  MarketplaceInboxController(this._ref, this._store, this._service)
      : super(const MarketplaceInboxState()) {
    // Immediate local read so the inbox shows history after a restart even
    // before (or without) a relay connection.
    _reload();
    _bootstrap();
  }

  String? get _me => _ref.read(currentUserPublicKeyProvider);
  String? get _priv => _ref.read(currentUserPrivateKeyProvider);

  Future<void> _bootstrap() async {
    if (_autoLoadStarted) return;
    _autoLoadStarted = true;
    await syncFromRelays();
    _subscribe();
  }

  /// Re-reads local storage and recomputes unread counts.
  Future<void> _reload() async {
    final me = _me;
    if (me == null || me.isEmpty) {
      if (mounted) state = state.copyWith(loading: false);
      return;
    }
    final conversations = await _store.conversations(me);
    final unread = conversations.fold<int>(0, (s, c) => s + c.unread);
    if (!mounted) return;
    state = state.copyWith(
      conversations: conversations,
      unreadTotal: unread,
      loading: false,
    );
  }

  /// Pulls everything addressed to me since the stored cursor, persists it
  /// (idempotent by event id) and advances the cursor.
  Future<void> syncFromRelays() async {
    final me = _me;
    final priv = _priv;
    if (me == null || priv == null || _syncing) return;
    _syncing = true;
    try {
      final cursor = await _store.lastSync(me);
      final fetched = await _service
          .fetchInbox(
            privateKey: priv,
            myPubkey: me,
            since: cursor == null
                ? null
                : cursor.subtract(MarketplaceChatService.cursorOverlap),
          )
          .timeout(const Duration(seconds: 20));
      await _store.saveAll(fetched);
      await _store.setLastSync(me, DateTime.now().toUtc());
      if (mounted) state = state.copyWith(clearError: true);
      await _reload();
    } catch (e) {
      logger.w('Marketplace inbox sync failed: $e');
      if (mounted && state.conversations.isEmpty) {
        state = state.copyWith(
          loading: false,
          error: 'Could not sync messages. Check your relay connection.',
        );
      }
    } finally {
      _syncing = false;
    }
  }

  void _subscribe() {
    if (_sub != null) return;
    final me = _me;
    final priv = _priv;
    if (me == null || priv == null) return;
    try {
      _sub = _service
          .watchInbox(privateKey: priv, myPubkey: me)
          .listen((msg) async {
        await _store.saveMessage(msg);
        await _reload();
      }, onError: (Object e) {
        logger.w('Marketplace inbox subscription error: $e');
      });
    } catch (e) {
      // Nostr not initialised yet: the next open/refresh retries.
      logger.w('Marketplace inbox subscription not started: $e');
    }
  }

  Future<void> markConversationRead(String conversationId) async {
    await _store.markRead(conversationId);
    await _reload();
  }

  Future<void> refresh() async {
    await _reload();
    await syncFromRelays();
    _subscribe();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final marketplaceInboxProvider =
    StateNotifierProvider<MarketplaceInboxController, MarketplaceInboxState>(
        (ref) {
  return MarketplaceInboxController(
    ref,
    ref.watch(marketplaceChatStoreProvider),
    ref.watch(marketplaceChatServiceProvider),
  );
});
