import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_message.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_chat_providers.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_chat_service.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_chat_store.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/logger_service.dart';

/// Conversation between a buyer and a seller about one listing.
///
/// Local-first: stored messages are shown immediately, then the conversation
/// is synced from the relays (with a `since` cursor) and kept live while the
/// screen is open. Messages are only added to the thread after the relay
/// accepted them (or when they arrive from Nostr).
///
/// Marketplace-only (NIP-44 kind-14 events tagged `satonero-marketplace-chat`);
/// the order-scoped trade chat is untouched.
class MarketplaceChatScreen extends ConsumerStatefulWidget {
  final String peerPubkey;
  final String? peerName;

  /// Optional listing the conversation started from.
  final Listing? listing;

  /// Optional prefilled composer text (e.g. the Direct-payment request).
  final String? initialText;

  const MarketplaceChatScreen({
    super.key,
    required this.peerPubkey,
    this.peerName,
    this.listing,
    this.initialText,
  });

  @override
  ConsumerState<MarketplaceChatScreen> createState() =>
      _MarketplaceChatScreenState();
}

class _MarketplaceChatScreenState extends ConsumerState<MarketplaceChatScreen> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final List<MarketplaceMessage> _messages = [];
  StreamSubscription<MarketplaceMessage>? _sub;
  bool _loading = true;
  bool _sending = false;
  bool _sendFailed = false;
  bool _noKeys = false;
  String? _error;
  String _conversationId = '';

  String? get _myPrivateKey => ref.read(currentUserPrivateKeyProvider);
  String? get _myPubkey => ref.read(currentUserPublicKeyProvider);

  @override
  void initState() {
    super.initState();
    if (widget.initialText != null && widget.initialText!.isNotEmpty) {
      _controller.text = widget.initialText!;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    final priv = _myPrivateKey;
    final me = _myPubkey;
    if (priv == null || me == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _noKeys = true;
        });
      }
      return;
    }
    if (!mounted) return;
    _conversationId = MarketplaceChatStore.conversationId(me, widget.peerPubkey);
    final store = ref.read(marketplaceChatStoreProvider);

    // 1. Local history first — available right after a restart, offline too.
    final local = await store.messagesFor(_conversationId);
    if (!mounted) return;
    setState(() {
      _messages
        ..clear()
        ..addAll(local);
      _loading = false;
    });
    _scrollToBottom();
    _markRead();

    // 2. Live subscription (Marketplace-only events for this pair).
    try {
      _sub = ref
          .read(marketplaceChatServiceProvider)
          .watchConversation(
            privateKey: priv,
            myPubkey: me,
            peerPubkey: widget.peerPubkey,
          )
          .listen(_onIncoming, onError: (Object e) {
        logger.w('Marketplace chat: stream error: $e');
      });
    } catch (e) {
      logger.w('Marketplace chat: subscription not started: $e');
    }

    // 3. Sync anything new since the last cursor.
    await _sync(priv, me, store);
  }

  Future<void> _sync(String priv, String me, MarketplaceChatStore store) async {
    try {
      final scope = 'conv:$_conversationId';
      final cursor = await store.lastSync(scope);
      final fetched = await ref
          .read(marketplaceChatServiceProvider)
          .fetchConversation(
            privateKey: priv,
            myPubkey: me,
            peerPubkey: widget.peerPubkey,
            since: cursor == null
                ? null
                : cursor.subtract(MarketplaceChatService.cursorOverlap),
          )
          .timeout(const Duration(seconds: 20));
      await store.saveAll(fetched);
      await store.setLastSync(scope, DateTime.now().toUtc());
      final all = await store.messagesFor(_conversationId);
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(all);
      });
      _scrollToBottom();
      _markRead();
    } catch (e) {
      logger.w('Marketplace chat: sync failed: $e');
      if (!mounted) return;
      setState(() => _error = S.of(context)!.marketChatSyncFailed);
    }
  }

  Future<void> _onIncoming(MarketplaceMessage msg) async {
    await ref.read(marketplaceChatStoreProvider).saveMessage(msg);
    if (!mounted) return;
    if (_messages.any((m) => m.id == msg.id)) return;
    setState(() {
      _messages.add(msg);
      _error = null;
    });
    _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    _scrollToBottom();
    _markRead();
  }

  void _markRead() {
    if (_conversationId.isEmpty) return;
    try {
      ref
          .read(marketplaceInboxProvider.notifier)
          .markConversationRead(_conversationId);
    } catch (_) {
      // inbox provider not mounted is fine
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    final priv = _myPrivateKey;
    final me = _myPubkey;
    if (priv == null || me == null) return;

    setState(() {
      _sending = true;
      _sendFailed = false;
    });

    try {
      final msg = await ref.read(marketplaceChatServiceProvider).sendMessage(
            privateKey: priv,
            myPubkey: me,
            peerPubkey: widget.peerPubkey,
            listingId: widget.listing?.id ?? '',
            text: text,
          ).timeout(const Duration(seconds: 30));

      await ref.read(marketplaceChatStoreProvider).saveMessage(msg);
      if (!mounted) return;
      if (!_messages.any((m) => m.id == msg.id)) {
        setState(() => _messages.add(msg));
      }
      _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      _controller.clear();
      setState(() => _sending = false);
      _scrollToBottom();
    } catch (e) {
      logger.w('Marketplace chat: send failed: $e');
      if (!mounted) return;
      // The message is NOT added to the thread: without a relay confirmation
      // it must not look delivered. The text stays in the composer for retry.
      setState(() {
        _sending = false;
        _sendFailed = true;
      });
    }
  }

  String _peerLabel() {
    final name = widget.peerName;
    if (name != null && name.trim().isNotEmpty) return name.trim();
    final pk = widget.peerPubkey;
    return 'Usuario ${pk.length >= 6 ? pk.substring(0, 6) : pk}';
  }

  @override
  Widget build(BuildContext context) {
    // Keep the inbox (and its live subscription) alive while chatting, so the
    // unread badge and the conversation list stay current.
    ref.watch(marketplaceInboxProvider);

    final colors = AppTheme.colors(context);
    final me = _myPubkey ?? '';
    final listing = widget.listing;

    return Scaffold(
      backgroundColor: colors.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: colors.scaffoldBackground,
        foregroundColor: colors.textPrimary,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_peerLabel(), style: const TextStyle(fontSize: 16)),
            if (listing != null)
              Text(
                listing.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.textSubtle, fontSize: 12),
              ),
          ],
        ),
      ),
      body: Column(
        children: [
          if (listing != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: colors.cardBackground,
              child: Row(
                children: [
                  Icon(Icons.sell_outlined, size: 16, color: colors.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${listing.title} · ${listing.priceSats} sats',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(color: colors.textSecondary, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : (_error != null || _noKeys)
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _noKeys
                                ? S.of(context)!.marketKeyNotReady
                                : _error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: colors.textSubtle),
                          ),
                        ),
                      )
                    : _messages.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                S.of(context)!.marketChatEmpty,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: colors.textSubtle),
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: _scroll,
                            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                            itemCount: _messages.length,
                            itemBuilder: (context, i) {
                              final m = _messages[i];
                              final mine = m.isMine(me);
                              return Align(
                                alignment: mine
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                child: Container(
                                  margin:
                                      const EdgeInsets.symmetric(vertical: 3),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  constraints: BoxConstraints(
                                    maxWidth:
                                        MediaQuery.of(context).size.width * 0.75,
                                  ),
                                  decoration: BoxDecoration(
                                    color: mine
                                        ? colors.accent
                                        : colors.cardBackground,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        m.text,
                                        style: TextStyle(
                                          color: mine
                                              ? colors.onAccent
                                              : colors.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        DateFormat.Hm().format(
                                            m.createdAt.toLocal()),
                                        style: TextStyle(
                                          fontSize: 9,
                                          color: (mine
                                                  ? colors.onAccent
                                                  : colors.textSubtle)
                                              .withValues(alpha: 0.7),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
          ),
          if (_sendFailed)
            Container(
              width: double.infinity,
              color: colors.danger.withValues(alpha: 0.12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  Icon(Icons.error_outline, size: 16, color: colors.danger),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      S.of(context)!.marketChatSendFailed,
                      style: TextStyle(color: colors.danger, fontSize: 12),
                    ),
                  ),
                  TextButton(
                    onPressed: _sending ? null : _send,
                    child: Text(S.of(context)!.marketChatRetry),
                  ),
                ],
              ),
            ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              decoration: BoxDecoration(
                color: colors.scaffoldBackground,
                border: Border(
                  top: BorderSide(color: colors.divider, width: 0.5),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: S.of(context)!.marketChatHint,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: S.of(context)!.marketChatSend,
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(Icons.send, color: colors.accent),
                    onPressed: _sending ? null : _send,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
