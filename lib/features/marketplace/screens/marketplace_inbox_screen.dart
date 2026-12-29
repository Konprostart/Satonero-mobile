import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_message.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_chat_providers.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/generated/l10n.dart';

/// Marketplace inbox: every buyer/seller conversation, newest first, with the
/// last message, the linked listing and the unread count.
class MarketplaceInboxScreen extends ConsumerStatefulWidget {
  const MarketplaceInboxScreen({super.key});

  @override
  ConsumerState<MarketplaceInboxScreen> createState() =>
      _MarketplaceInboxScreenState();
}

class _MarketplaceInboxScreenState
    extends ConsumerState<MarketplaceInboxScreen> {
  @override
  void initState() {
    super.initState();
    // Keep the live subscription alive while the inbox is open and pull
    // anything new since the last sync.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(marketplaceInboxProvider.notifier).refresh();
    });
  }

  Listing? _listingFor(List<Listing> all, String? id) {
    if (id == null || id.isEmpty) return null;
    for (final l in all) {
      if (l.id == id) return l;
    }
    return null;
  }

  String _peerLabel(MarketplaceConversation c, Listing? listing) {
    final name = listing?.sellerName;
    if (name != null && name.trim().isNotEmpty) return name.trim();
    final pk = c.peerPubkey;
    return 'Usuario ${pk.length >= 6 ? pk.substring(0, 6) : pk}';
  }

  String _timeLabel(DateTime? t) {
    if (t == null) return '';
    final local = t.toLocal();
    final now = DateTime.now();
    if (local.year == now.year &&
        local.month == now.month &&
        local.day == now.day) {
      return DateFormat.Hm().format(local);
    }
    return DateFormat('dd.MM.').format(local);
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final state = ref.watch(marketplaceInboxProvider);
    final allListings = ref.watch(listingsStateProvider).listings;
    final me = ref.watch(currentUserPublicKeyProvider) ?? '';

    return Scaffold(
      backgroundColor: colors.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: colors.scaffoldBackground,
        foregroundColor: colors.textPrimary,
        title: Text(S.of(context)!.marketInbox),
        actions: [
          IconButton(
            tooltip: S.of(context)!.marketRefresh,
            icon: Icon(Icons.refresh, color: colors.accent),
            onPressed: () =>
                ref.read(marketplaceInboxProvider.notifier).refresh(),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () =>
            ref.read(marketplaceInboxProvider.notifier).refresh(),
        child: state.loading && state.conversations.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : state.conversations.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      const SizedBox(height: 80),
                      Icon(Icons.forum_outlined,
                          color: colors.textInactive, size: 48),
                      const SizedBox(height: 12),
                      Text(
                        state.error ?? S.of(context)!.marketInboxEmpty,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colors.textSubtle),
                      ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: state.conversations.length,
                    separatorBuilder: (_, __) => Divider(
                      height: 1,
                      color: colors.divider.withValues(alpha: 0.6),
                    ),
                    itemBuilder: (context, i) {
                      final c = state.conversations[i];
                      final listing = _listingFor(allListings, c.listingId);
                      final last = c.lastMessage;
                      final mine = last?.isMine(me) ?? false;
                      return ListTile(
                        onTap: () {
                          ref
                              .read(marketplaceInboxProvider.notifier)
                              .markConversationRead(c.id);
                          context.push(
                            '/marketplace_chat/${c.peerPubkey}',
                            extra: {
                              'listing': listing,
                              'initialText': null,
                            },
                          );
                        },
                        leading: CircleAvatar(
                          backgroundColor:
                              colors.accent.withValues(alpha: 0.15),
                          child: Icon(Icons.person,
                              color: colors.accent, size: 20),
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _peerLabel(c, listing),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontWeight: c.unread > 0
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _timeLabel(c.updatedAt),
                              style: TextStyle(
                                  color: colors.textSubtle, fontSize: 11),
                            ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (listing != null)
                              Text(
                                '${listing.title} · ${listing.priceSats} sats',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: colors.textSubtle, fontSize: 11),
                              ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    last == null
                                        ? ''
                                        : (mine
                                            ? '${S.of(context)!.marketYouPrefix}${last.text}'
                                            : last.text),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: colors.textSecondary,
                                      fontWeight: c.unread > 0
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                    ),
                                  ),
                                ),
                                if (c.unread > 0) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: colors.accent,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '${c.unread}',
                                      style: TextStyle(
                                        color: colors.onAccent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}
