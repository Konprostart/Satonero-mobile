import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/core/automation/automation_id.dart';
import 'package:satonero_mobile/core/automation/automation_ids.dart';
import 'package:satonero_mobile/core/config/communities.dart';
import 'package:satonero_mobile/data/models/enums/storage_keys.dart';
import 'package:satonero_mobile/features/community/community.dart';
import 'package:satonero_mobile/features/community/providers/community_selector_provider.dart';
import 'package:satonero_mobile/features/community/widgets/community_card.dart';
import 'package:satonero_mobile/features/mostro/mostro_nodes_provider.dart';
import 'package:satonero_mobile/features/mostro/widgets/add_custom_node_dialog.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';

class CommunitySelectorScreen extends ConsumerStatefulWidget {
  const CommunitySelectorScreen({super.key});

  @override
  ConsumerState<CommunitySelectorScreen> createState() =>
      _CommunitySelectorScreenState();
}

class _CommunitySelectorScreenState
    extends ConsumerState<CommunitySelectorScreen> {
  String? _selectedPubkey;
  String _searchQuery = '';
  bool _isSelecting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_showDisclaimerIfNotAccepted());
      // Trusted-node metadata is requested only when the user opens the
      // selector, never on ordinary app startup.
      unawaited(ref.read(mostroNodesProvider.notifier).fetchAllNodeMetadata());
    });
  }

  /// Shows the notice only until the user has accepted it once. The
  /// acceptance is persisted, so reopening the app does not repeat it.
  Future<void> _showDisclaimerIfNotAccepted() async {
    final prefs = ref.read(sharedPreferencesProvider);
    final accepted = await prefs.getBool(
      SharedPreferencesKeys.communityNoticeAccepted.value,
    );
    if (accepted == true || !mounted) return;
    _showDisclaimerDialog();
  }

  void _showDisclaimerDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(S.of(ctx)!.communityDisclaimerTitle),
        content: SingleChildScrollView(
          child: Text(S.of(ctx)!.communityDisclaimerBody),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final navigator = Navigator.of(ctx);
              await ref.read(sharedPreferencesProvider).setBool(
                    SharedPreferencesKeys.communityNoticeAccepted.value,
                    true,
                  );
              navigator.pop();
            },
            child: Text(S.of(ctx)!.communityDisclaimerAccept),
          ).withAutomationId(AutomationIds.communityNoticeAccept),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final communitiesAsync = ref.watch(communityListProvider);

    return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: AppTheme.colors(context).scaffoldBackground,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 32),
                  // Title
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.bolt,
                        color: AppTheme.colors(context).accent,
                        size: 28,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        S.of(context)!.chooseYourCommunity,
                        style: TextStyle(
                          color: AppTheme.colors(context).textPrimary,
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  // Search bar
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.colors(context).inputBackground,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1),
                      ),
                    ),
                    child: TextField(
                      style: TextStyle(color: AppTheme.colors(context).textPrimary),
                      decoration: InputDecoration(
                        icon: Icon(
                          Icons.search,
                          color: AppTheme.colors(context).textSecondary,
                          size: 20,
                        ),
                        hintText: S.of(context)!.communitySearchHint,
                        hintStyle:
                            TextStyle(color: AppTheme.colors(context).textSecondary),
                        border: InputBorder.none,
                      ),
                      onChanged: (value) =>
                          setState(() => _searchQuery = value),
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Community list
                  Expanded(
                    child: communitiesAsync.when(
                      loading: () => _buildLoadingSkeleton(),
                      error: (error, _) => _buildErrorState(context),
                      data: (communities) {
                        final filtered = _filterCommunities(communities);
                        if (filtered.isEmpty) {
                          return Center(
                            child: Text(
                              S.of(context)!.noCommunityResults,
                              style: TextStyle(
                                color: AppTheme.colors(context).textSecondary,
                                fontSize: 15,
                              ),
                            ),
                          );
                        }
                        return ListView.builder(
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final community = filtered[index];
                            return CommunityCard(
                              community: community,
                              isSelected: _selectedPubkey == community.pubkey,
                              onTap: () => setState(
                                () => _selectedPubkey = community.pubkey,
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Use custom node
                  TextButton(
                    onPressed:
                        _isSelecting ? null : () => _onUseCustomNode(context),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.settings,
                          size: 18,
                          color: AppTheme.colors(context).textSecondary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          S.of(context)!.useCustomNode,
                          style: TextStyle(
                            color: AppTheme.colors(context).textSecondary,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ).withAutomationId(AutomationIds.communityCustomNode),
                  const SizedBox(height: 8),
                  // Confirm button
                  if (_selectedPubkey != null)
                    ElevatedButton(
                      onPressed:
                          _isSelecting ? null : () => _onConfirm(context),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.colors(context).accent,
                        foregroundColor: AppTheme.colors(context).onAccent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: _isSelecting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black,
                              ),
                            )
                          : Text(
                              S.of(context)!.done,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ).withAutomationId(AutomationIds.communityDone),
                  // Skip button
                  TextButton(
                    onPressed: _isSelecting ? null : () => _onSkip(context),
                    child: Text(
                      S.of(context)!.skipForNow,
                      style: TextStyle(
                        color: AppTheme.colors(context).textSecondary,
                        fontSize: 14,
                      ),
                    ),
                  ).withAutomationId(AutomationIds.communitySkip),
                  SizedBox(
                    height: MediaQuery.of(context).viewPadding.bottom + 8,
                  ),
                ],
              ),
            ),
          ),
        ));
  }

  List<Community> _filterCommunities(List<Community> communities) {
    if (_searchQuery.isEmpty) return communities;
    final query = _searchQuery.toLowerCase();
    return communities.where((c) {
      return c.displayName.toLowerCase().contains(query) ||
          c.region.toLowerCase().contains(query) ||
          c.currencies.any((cur) => cur.toLowerCase().contains(query)) ||
          (c.about?.toLowerCase().contains(query) ?? false);
    }).toList();
  }

  Widget _buildLoadingSkeleton() {
    return ListView.builder(
      itemCount: trustedCommunities.length,
      itemBuilder: (context, index) {
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppTheme.colors(context).cardBackground,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 14,
                      width: 120,
                      decoration: BoxDecoration(
                        color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      height: 10,
                      width: 80,
                      decoration: BoxDecoration(
                        color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildErrorState(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.cloud_off,
            color: AppTheme.colors(context).textSecondary,
            size: 48,
          ),
          const SizedBox(height: 16),
          Text(
            S.of(context)!.communityLoadingError,
            style: TextStyle(
              color: AppTheme.colors(context).textSecondary,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: () => ref.invalidate(communityListProvider),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.colors(context).accent,
              foregroundColor: AppTheme.colors(context).onAccent,
            ),
            child: Text(S.of(context)!.communityRetry),
          ),
        ],
      ),
    );
  }

  Future<void> _onConfirm(BuildContext context) async {
    if (_selectedPubkey == null) return;
    await _runSelection(() => _selectAndProceed(_selectedPubkey!));
  }

  /// Skip selects Satonero's own node so advertisements can load, while
  /// keeping the choice visible and changeable afterwards. It never selects the
  /// upstream Mostro daemon (that is a regular community option only).
  Future<void> _onSkip(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.of(ctx)!.usingDefaultCommunityTitle),
        content: Text(S.of(ctx)!.usingDefaultCommunityBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(S.of(ctx)!.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(S.of(ctx)!.communityDisclaimerAccept),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _runSelection(() => _selectAndProceed(satoneroNodePubkey));
  }

  Future<void> _onUseCustomNode(BuildContext context) async {
    final pubkeysBefore =
        ref.read(mostroNodesProvider).map((n) => n.pubkey).toSet();
    await AddCustomNodeDialog.show(context, ref);
    if (!mounted) return;

    // Detect newly added node via set difference
    final pubkeysAfter =
        ref.read(mostroNodesProvider).map((n) => n.pubkey).toSet();
    final newPubkeys = pubkeysAfter.difference(pubkeysBefore);
    if (newPubkeys.isNotEmpty) {
      await _runSelection(() => _selectAndProceed(newPubkeys.first));
    }
  }

  Future<void> _runSelection(Future<void> Function() action) async {
    setState(() => _isSelecting = true);
    try {
      await action();
    } catch (e) {
      logger.e('Community selection failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(S.of(context)!.communityLoadingError),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSelecting = false);
    }
  }

  Future<void> _selectAndProceed(String pubkey) async {
    await _ensureNodeExists(pubkey);

    final nodesNotifier = ref.read(mostroNodesProvider.notifier);
    await nodesNotifier.selectNode(pubkey);

    await ref.read(communitySelectedProvider.notifier).markCommunitySelected();

    if (mounted) {
      context.go('/');
    }
  }

  Future<void> _ensureNodeExists(String pubkey) async {
    final allNodes = ref.read(mostroNodesProvider);
    if (allNodes.any((n) => n.pubkey == pubkey)) return;

    final notifier = ref.read(mostroNodesProvider.notifier);
    await notifier.addCustomNode(pubkey);
  }
}
