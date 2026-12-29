import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_message.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_chat_service.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/logger_service.dart';

/// Conversation between a buyer and a seller about one listing.
///
/// Uses the Marketplace-only DM channel (NIP-44 encrypted kind-14 events). It
/// does not replace the order-scoped trade chat.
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
  bool _noKeys = false;
  String? _error;

  String? get _myPrivateKey => ref.read(currentUserPrivateKeyProvider);
  String? get _myPubkey => ref.read(currentUserPublicKeyProvider);

  @override
  void initState() {
    super.initState();
    if (widget.initialText != null && widget.initialText!.isNotEmpty) {
      _controller.text = widget.initialText!;
    }
    _start();
  }

  Future<void> _start() async {
    final priv = _myPrivateKey;
    final me = _myPubkey;
    if (priv == null || me == null) {
      setState(() {
        _loading = false;
        _noKeys = true;
      });
      return;
    }
    final service = ref.read(marketplaceChatServiceProvider);
    try {
      final history = await service.fetchConversation(
        privateKey: priv,
        myPubkey: me,
        peerPubkey: widget.peerPubkey,
      );
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(history);
        _loading = false;
      });
      _scrollToBottom();
    } catch (e) {
      logger.w('Marketplace chat: history failed: $e');
      if (mounted) setState(() => _loading = false);
    }
    _sub ??= service
        .watchConversation(
      privateKey: priv,
      myPubkey: me,
      peerPubkey: widget.peerPubkey,
    )
        .listen((msg) {
      if (!mounted) return;
      if (_messages.any((m) => m.id == msg.id)) return;
      setState(() => _messages.add(msg));
      _scrollToBottom();
    }, onError: (Object e) {
      logger.w('Marketplace chat: stream error: $e');
    });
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
    setState(() => _sending = true);
    try {
      await ref.read(marketplaceChatServiceProvider).sendMessage(
            privateKey: priv,
            myPubkey: me,
            peerPubkey: widget.peerPubkey,
            listingId: widget.listing?.id ?? '',
            text: text,
          );
      if (mounted) {
        _controller.clear();
        setState(() => _sending = false);
      }
    } catch (e) {
      logger.w('Marketplace chat: send failed: $e');
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(S.of(context)!.marketChatSendFailed)),
      );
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
                      style: TextStyle(color: colors.textSecondary, fontSize: 12),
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
                            _noKeys ? S.of(context)!.marketKeyNotReady : _error!,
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
                                  margin: const EdgeInsets.symmetric(vertical: 3),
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
                                  child: Text(
                                    m.text,
                                    style: TextStyle(
                                      color: mine
                                          ? colors.onAccent
                                          : colors.textPrimary,
                                    ),
                                  ),
                                ),
                              );
                            },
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
