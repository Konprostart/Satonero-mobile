import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:heroicons/heroicons.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/core/automation/automation_id.dart';
import 'package:satonero_mobile/core/automation/automation_ids.dart';
import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/features/mostro/mostro_nodes_provider.dart';
import 'package:satonero_mobile/features/mostro/widgets/add_custom_node_dialog.dart';
import 'package:satonero_mobile/features/mostro/widgets/mostro_node_avatar.dart';
import 'package:satonero_mobile/features/mostro/widgets/mostro_node_selector.dart';
import 'package:satonero_mobile/features/mostro/widgets/trusted_badge.dart';
import 'package:satonero_mobile/features/relays/widgets/relay_selector.dart';
import 'package:satonero_mobile/features/restore/restore_manager.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/telegram/telegram_deep_link.dart';
import 'package:satonero_mobile/features/telegram/telegram_link_provider.dart';
import 'package:satonero_mobile/features/telegram/telegram_link_service.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/widgets/currency_selection_dialog.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import 'package:satonero_mobile/shared/widgets/language_selector.dart';
import 'package:satonero_mobile/shared/widgets/mostro_switch.dart';
import 'package:satonero_mobile/shared/widgets/trade_history_selector.dart';
import 'package:satonero_mobile/shared/utils/snack_bar_helper.dart';
import 'package:satonero_mobile/features/wallet/widgets/wallet_status_card.dart';
import 'package:satonero_mobile/features/cashu/widgets/cashu_wallet_card.dart';
import 'package:satonero_mobile/features/updater/updater_dialog.dart';
import 'package:satonero_mobile/generated/l10n.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with WidgetsBindingObserver {
  late final TextEditingController _lightningAddressController;
  bool _linkingTelegram = false;
  bool _telegramBusy = false;
  final TextEditingController _telegramTokenController = TextEditingController();
  TelegramLinkStatus _telegramStatus = TelegramLinkStatus.none;
  bool _telegramTokenVisible = false;
  bool _switchingServerNode = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final settings = ref.read(settingsProvider);
    _lightningAddressController =
        TextEditingController(text: settings.defaultLightningAddress ?? '');
    // Ask the node for the current Telegram link state as soon as Settings
    // opens, so the card reflects the node's truth (including after a
    // restart) instead of showing "Not connected" until a Connect is done.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshTelegramStatus();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _telegramTokenController.dispose();
    _lightningAddressController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back from Telegram is the moment a pending /start becomes
    // linked on the node: refresh so the card shows Connected without the
    // user having to re-enter a token.
    if (state == AppLifecycleState.resumed && mounted) {
      _refreshTelegramStatus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);

    // Listen to settings changes and update controllers
    ref.listen<Settings>(settingsProvider, (previous, next) {
      if (previous?.defaultLightningAddress != next.defaultLightningAddress) {
        final newText = next.defaultLightningAddress ?? '';
        if (_lightningAddressController.text != newText) {
          _lightningAddressController.text = newText;
        }
      }
    });

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: HeroIcon(HeroIcons.arrowLeft, color: colors.textPrimary),
          onPressed: () => context.pop(),
        ).withAutomationId(AutomationIds.appBarBack),
        title: Text(
          S.of(context)!.settings,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      backgroundColor: colors.scaffoldBackground,
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: 16 + MediaQuery.of(context).viewPadding.bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Appearance Card
                  _buildAppearanceCard(context),
                  const SizedBox(height: 16),

                  // Language Card
                  _buildLanguageCard(context),
                  const SizedBox(height: 16),

                  // Currency Card
                  _buildCurrencyCard(context),
                  const SizedBox(height: 16),

                  // Lightning Address Card
                  _buildLightningAddressCard(context),
                  const SizedBox(height: 16),

                  // Wallet Card (Lightning / NWC)
                  const WalletStatusCard(),
                  const SizedBox(height: 16),

                  // Cashu Mint Wallet Card (separate from the Lightning wallet)
                  const CashuWalletCard(),
                  const SizedBox(height: 16),

                  // Relays Card
                  _buildRelaysCard(context),
                  const SizedBox(height: 16),

                  // Server (Mostro node) Card
                  _buildMostroCard(context),
                  const SizedBox(height: 16),

                  // Private Mode Card
                  _buildPrivateModeCard(context),
                  const SizedBox(height: 16),

                  // Notification Settings Card
                  _buildNotificationSettingsCard(context),
                  const SizedBox(height: 16),

                  // Telegram Notifications Card
                  _buildTelegramNotificationsCard(context),
                  const SizedBox(height: 16),

                  // Share Satonero Card
                  _buildShareCard(context),
                  const SizedBox(height: 16),

                  // Update Card (GitHub Releases)
                  _buildUpdateCard(context),
                  const SizedBox(height: 16),

                  // Trade History Card
                  _buildTradeHistoryCard(context),
                  const SizedBox(height: 16),

                  // Dev Tools Card
                  _buildDevToolsCard(context),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          )
        ],
      ),
    );
  }

  Widget _buildAppearanceCard(BuildContext context) {
    final colors = AppTheme.colors(context);
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));

    return Container(
      decoration: BoxDecoration(
        color: colors.cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.divider),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(LucideIcons.sunMoon,
                    color: AppTheme.colors(context).lightningBlue, size: 20),
                const SizedBox(width: 8),
                Text(
                  S.of(context)!.appearance,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              S.of(context)!.appearanceDescription,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              // Five segments are too wide for a phone in portrait at the
              // default label size: the button scrolls horizontally instead of
              // overflowing, and the labels stay readable at any width.
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<ThemeModePreference>(
                  segments: [
                    ButtonSegment(
                      value: ThemeModePreference.system,
                      label: Text(S.of(context)!.themeSystem),
                      icon: const Icon(LucideIcons.monitor, size: 16),
                    ),
                    ButtonSegment(
                      value: ThemeModePreference.light,
                      label: Text(S.of(context)!.themeLight),
                      icon: const Icon(LucideIcons.sun, size: 16),
                    ),
                    ButtonSegment(
                      value: ThemeModePreference.dark,
                      label: Text(S.of(context)!.themeDark),
                      icon: const Icon(LucideIcons.moon, size: 16),
                    ),
                    ButtonSegment(
                      value: ThemeModePreference.bitcoin,
                      label: Text(S.of(context)!.themeBitcoin),
                      icon: const Icon(LucideIcons.bitcoin, size: 16),
                    ),
                    ButtonSegment(
                      value: ThemeModePreference.zingo,
                      label: Text(S.of(context)!.themeZingo),
                      icon: const Icon(LucideIcons.leaf, size: 16),
                    ),
                  ],
                  selected: {themeMode},
                  showSelectedIcon: false,
                  onSelectionChanged: (selection) {
                    ref
                        .read(settingsProvider.notifier)
                        .updateThemeMode(selection.first);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrivateModeCard(BuildContext context) {
    final settings = ref.watch(settingsProvider);

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(LucideIcons.shield,
                    color: AppTheme.colors(context).accent, size: 24),
                const SizedBox(width: 12),
                Text(S.of(context)!.privateModeTitle,
                    style: TextStyle(
                        color: AppTheme.colors(context).textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.w600)),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: () => _showPrivateModeInfo(context),
                  child: Icon(Icons.help_outline,
                      color: AppTheme.colors(context).textSecondary, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(S.of(context)!.privateModeDescription,
                style: TextStyle(
                    color: AppTheme.colors(context).textSecondary,
                    fontSize: 13,
                    fontWeight: FontWeight.w500)),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                    settings.privateMode
                        ? S.of(context)!.privateModeOn
                        : S.of(context)!.privateModeOff,
                    style: TextStyle(
                        color: AppTheme.colors(context).textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w500)),
                Switch(
                  value: settings.privateMode,
                  onChanged: (value) async {
                    if (!value) {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: Text(S.of(context)!.privateModeTitle),
                          content:
                              Text(S.of(context)!.privateModeDisableWarning),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(false),
                              child: Text(S.of(context)!.cancel),
                            ),
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(true),
                              child: Text(S.of(context)!.privateModeClose),
                            ),
                          ],
                        ),
                      );
                      if (confirmed != true) return;
                    }
                    if (!mounted) return;
                    await ref
                        .read(settingsProvider.notifier)
                        .updatePrivateMode(value);
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              settings.privateMode
                  ? S.of(context)!.privateModeStatusOn
                  : S.of(context)!.privateModeStatusOff,
              style:
                  TextStyle(color: AppTheme.colors(context).textSecondary, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  void _showPrivateModeInfo(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.of(context)!.privateModeTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(S.of(context)!.privateModeInfoText),
            const SizedBox(height: 12),
            Text(S.of(context)!.privateModeSetupText),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(S.of(context)!.privateModeClose)),
        ],
      ),
    );
  }

  Widget _buildNotificationSettingsCard(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  LucideIcons.bell,
                  color: AppTheme.colors(context).accent,
                  size: 24,
                ),
                const SizedBox(width: 12),
                Text(
                  S.of(context)!.notificationSettings,
                  style: TextStyle(
                    color: AppTheme.colors(context).textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              S.of(context)!.notificationSettingsDescription,
              style: TextStyle(
                color: AppTheme.colors(context).textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 16),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => context.push('/notification_settings'),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppTheme.colors(context).inputBackground,
                    borderRadius: BorderRadius.circular(8),
                    border:
                        Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        LucideIcons.settings,
                        color: AppTheme.colors(context).accent,
                        size: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              S.of(context)!.pushNotifications,
                              style: TextStyle(
                                color: AppTheme.colors(context).textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              S.of(context)!.pushNotificationsDescription,
                              style: TextStyle(
                                color: AppTheme.colors(context).textSecondary,
                                fontSize: 13,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right,
                        color: AppTheme.colors(context).textSecondary,
                        size: 20,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTelegramNotificationsCard(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.telegram,
                  color: AppTheme.colors(context).accent,
                  size: 24,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    S.of(context)!.telegramNotifications,
                    style: TextStyle(
                      color: AppTheme.colors(context).textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                MostroSwitch(
                  key: const Key('telegramNotificationsSwitch'),
                  value: _telegramSwitchValue,
                  onChanged:
                      _telegramStatus.hasBot && !_telegramBusy
                          ? _handleTelegramToggle
                          : null,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              S.of(context)!.telegramNotificationsDescription,
              style: TextStyle(
                color: AppTheme.colors(context).textSecondary,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 12),
            // Personal bot token: the user brings their own bot from
            // @BotFather. The token is sent to the node over the normal DM
            // channel (NIP-44), never as public text.
            TextField(
              key: const Key('telegramTokenField'),
              controller: _telegramTokenController,
              obscureText: !_telegramTokenVisible,
              autocorrect: false,
              enableSuggestions: false,
              style: TextStyle(
                color: AppTheme.colors(context).textPrimary,
                fontSize: 14,
              ),
              decoration: InputDecoration(
                labelText: S.of(context)!.telegramTokenLabel,
                hintText: '123456789:AAH…',
                hintStyle: TextStyle(
                  color: AppTheme.colors(context).textInactive,
                  fontSize: 13,
                ),
                suffixIcon: IconButton(
                  icon: Icon(
                    _telegramTokenVisible ? Icons.visibility_off : Icons.visibility,
                    size: 20,
                    color: AppTheme.colors(context).textSecondary,
                  ),
                  onPressed: () => setState(
                    () => _telegramTokenVisible = !_telegramTokenVisible,
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: AppTheme.colors(context).divider),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: AppTheme.colors(context).accentText),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  key: const Key('telegramConnectButton'),
                  onPressed: _linkingTelegram ? null : _connectTelegram,
                  child: Text(S.of(context)!.telegramConnect),
                ),
                if (_telegramStatus.hasBot)
                  OutlinedButton(
                    key: const Key('telegramOpenBotButton'),
                    onPressed: _openTelegramBot,
                    child: Text(S.of(context)!.telegramOpenBot),
                  ),
                if (_telegramStatus.state != 'none')
                  TextButton(
                    key: const Key('telegramDisconnectButton'),
                    onPressed: _linkingTelegram ? null : _disconnectTelegram,
                    child: Text(S.of(context)!.telegramDisconnect),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _telegramStatusLabel(),
              key: const Key('telegramStatusLabel'),
              style: TextStyle(
                color: _telegramStatus.linked
                    ? AppTheme.colors(context).accentText
                    : AppTheme.colors(context).textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (_linkingTelegram) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppTheme.colors(context).accent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    S.of(context)!.telegramLinking,
                    style: TextStyle(
                      color: AppTheme.colors(context).textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ],
            if (!Config.telegramConfigured) ...[
              const SizedBox(height: 8),
              Text(
                S.of(context)!.telegramBotNotConfigured,
                style: TextStyle(
                  color: AppTheme.colors(context).textSecondary,
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// What the switch shows: the daemon's persisted value once a bot is
  /// connected, otherwise the last local preference (nothing to toggle yet).
  bool get _telegramSwitchValue => _telegramStatus.hasBot
      ? _telegramStatus.notificationsEnabled
      : ref.watch(settingsProvider).telegramNotificationsEnabled;

  /// Reads the node's real link status. Errors are logged only: a status
  /// probe must never block the screen or trading, and a node that is offline
  /// simply leaves the last known status in place.
  Future<void> _refreshTelegramStatus() async {
    if (_telegramBusy) return;
    try {
      final status = await ref.read(telegramLinkServiceProvider).status();
      if (!mounted) return;
      setState(() {
        _telegramStatus = status;
      });
      // Keep the local preference in step with the node so other screens that
      // read `telegramNotificationsEnabled` see the same value.
      if (status.hasBot &&
          ref.read(settingsProvider).telegramNotificationsEnabled !=
              status.notificationsEnabled) {
        await ref
            .read(settingsProvider.notifier)
            .updateTelegramNotificationsEnabled(status.notificationsEnabled);
      }
    } catch (e) {
      logger.w('Telegram status refresh failed', error: e);
    }
  }

  Future<void> _handleTelegramToggle(bool enabled) async {
    if (!_telegramStatus.hasBot) {
      // No bot connected yet: there is nothing on the node to switch.
      _showTelegramError(S.of(context)!.telegramBotNotConnected);
      return;
    }
    setState(() => _telegramBusy = true);
    try {
      final status =
          await ref.read(telegramLinkServiceProvider).setNotifications(enabled);
      if (!mounted) return;
      setState(() => _telegramStatus = status);
      await ref
          .read(settingsProvider.notifier)
          .updateTelegramNotificationsEnabled(status.notificationsEnabled);
    } catch (e) {
      logger.w('Telegram notification toggle failed', error: e);
      if (mounted) _showTelegramError(_telegramErrorMessage(e));
    } finally {
      if (mounted) setState(() => _telegramBusy = false);
    }
  }

  /// Status line under the action buttons.
  String _telegramStatusLabel() {
    final s = S.of(context)!;
    switch (_telegramStatus.state) {
      case 'linked':
        return s.telegramStatusConnected(
            _telegramStatus.botUsername ?? 'bot');
      case 'pending':
        return s.telegramStatusPending(
            _telegramStatus.botUsername ?? 'bot');
      // The daemon's `error` state: the bot is stored but polling stopped
      // (revoked token, Telegram auth failure). It is its own state, not
      // "not connected" — the user can pick another token to reconnect.
      case 'error':
        return s.telegramStatusError;
      // Legacy rows only; the daemon no longer writes this state.
      case 'disabled':
        return s.telegramStatusError;
      default:
        return s.telegramStatusNotConnected;
    }
  }

  Future<void> _connectTelegram() async {
    if (_linkingTelegram) return;
    final token = _telegramTokenController.text.trim();
    if (token.isEmpty) {
      _showTelegramError(S.of(context)!.telegramTokenLabel);
      return;
    }
    setState(() => _linkingTelegram = true);
    try {
      final status = await ref.read(telegramLinkServiceProvider).connect(token);
      if (!mounted) return;
      // The token itself is never echoed back by the node; clear the field so
      // it does not linger in memory or the widget tree.
      _telegramTokenController.clear();
      setState(() {
        _telegramStatus = status;
      });
      // The node stores only a hash of the pairing nonce and hands the deep
      // link back once. The link is deliberately not logged: it is a
      // single-use credential for pairing this chat.
      SnackBarHelper.showTopSnackBar(
        context,
        status.startLink != null
            ? S.of(context)!.telegramPressStart
            : S.of(context)!.telegramTokenSaved,
        duration: const Duration(seconds: 4),
        backgroundColor: AppTheme.colors(context).success,
      );
    } catch (e) {
      logger.w('Telegram connect failed', error: e);
      if (mounted) _showTelegramError(_telegramErrorMessage(e));
    } finally {
      if (mounted) setState(() => _linkingTelegram = false);
    }
  }

  Future<void> _disconnectTelegram() async {
    if (_linkingTelegram) return;
    setState(() => _linkingTelegram = true);
    try {
      await ref.read(telegramLinkServiceProvider).disconnect();
      if (!mounted) return;
      setState(() {
        _telegramStatus = TelegramLinkStatus.none;
      });
      await ref
          .read(settingsProvider.notifier)
          .updateTelegramNotificationsEnabled(false);
    } catch (e) {
      logger.w('Telegram disconnect failed', error: e);
      if (mounted) _showTelegramError(_telegramErrorMessage(e));
    } finally {
      if (mounted) setState(() => _linkingTelegram = false);
    }
  }

  Future<void> _openTelegramBot() async {
    // `botLink` is the node's `t.me/<bot>?start=<nonce>` when one was minted.
    final uri = _telegramStatus.botLink;
    if (uri == null) return;
    final opened = await openTelegramDeepLink(uri);
    if (!opened && mounted) {
      _showTelegramError(S.of(context)!.telegramLinkFailed);
      return;
    }
    // Coming back from the bot after /start: re-read the status so a pending
    // link becomes Connected without another token entry. The lifecycle
    // observer also catches this; this covers the in-app webview path where
    // the app may not go through a pause/resume.
    if (mounted) _refreshTelegramStatus();
  }

  void _showTelegramError(String message) {
    SnackBarHelper.showTopSnackBar(
      context,
      message,
      duration: const Duration(seconds: 3),
      backgroundColor: AppTheme.colors(context).danger,
    );
  }

  /// Maps a [TelegramLinkException] failure kind to a distinct, actionable
  /// message.
  String _telegramErrorMessage(Object error) {
    if (error is! TelegramLinkException) {
      return S.of(context)!.telegramLinkFailed;
    }
    switch (error.kind) {
      case TelegramLinkFailure.timeout:
        return S.of(context)!.telegramLinkTimeout;
      case TelegramLinkFailure.invalidToken:
        return S.of(context)!.telegramTokenInvalid;
      case TelegramLinkFailure.unreachable:
        return S.of(context)!.telegramLinkUnreachable;
      case TelegramLinkFailure.unavailable:
        return S.of(context)!.telegramLinkUnavailable;
      case TelegramLinkFailure.notConfigured:
        return S.of(context)!.telegramBotNotConfigured;
      case TelegramLinkFailure.unexpected:
        return S.of(context)!.telegramLinkFailed;
    }
  }

  Widget _buildShareCard(BuildContext context) {
    final colors = AppTheme.colors(context);
    return Container(
      decoration: BoxDecoration(
        color: colors.cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.divider),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => context.push('/share_satonero'),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                Icon(LucideIcons.share2, color: colors.accentText, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        S.of(context)!.shareSatoneroTitle,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        S.of(context)!.shareSatoneroCardDescription,
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(LucideIcons.chevronRight,
                    color: colors.textInactive, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUpdateCard(BuildContext context) {
    final colors = AppTheme.colors(context);
    return Container(
      decoration: BoxDecoration(
        color: colors.cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.divider),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => UpdaterDialog.show(context),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                Icon(
                  LucideIcons.download,
                  color: colors.accentText,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        S.of(context)!.updaterMenuTitle,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        S.of(context)!.updaterMenuDescription,
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  LucideIcons.chevronRight,
                  color: colors.textInactive,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTradeHistoryCard(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  LucideIcons.history,
                  color: AppTheme.colors(context).accent,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  S.of(context)!.tradeHistory,
                  style: TextStyle(
                    color: AppTheme.colors(context).textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              S.of(context)!.tradeHistoryDescription,
              style: TextStyle(
                color: AppTheme.colors(context).textSecondary,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 16),
            const TradeHistorySelector(),
          ],
        ),
      ),
    );
  }

  Widget _buildDevToolsCard(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  LucideIcons.bug,
                  color: AppTheme.colors(context).accent,
                  size: 24,
                ),
                const SizedBox(width: 12),
                Text(
                  S.of(context)!.devTools,
                  style: TextStyle(
                    color: AppTheme.colors(context).textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              S.of(context)!.devToolsWarning,
              style: TextStyle(
                color: AppTheme.colors(context).textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 16),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => context.push('/logs'),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppTheme.colors(context).inputBackground,
                    borderRadius: BorderRadius.circular(8),
                    border:
                        Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        LucideIcons.fileText,
                        color: AppTheme.colors(context).accent,
                        size: 20,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              S.of(context)!.logsReport,
                              style: TextStyle(
                                color: AppTheme.colors(context).textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              S.of(context)!.viewAndExportLogs,
                              style: TextStyle(
                                color: AppTheme.colors(context).textSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right,
                        color: AppTheme.colors(context).textSecondary,
                        size: 20,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLanguageCard(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  LucideIcons.globe,
                  color: AppTheme.colors(context).accent,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  S.of(context)!.language,
                  style: TextStyle(
                    color: AppTheme.colors(context).textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () => _showInfoDialog(
                    context,
                    S.of(context)!.language,
                    S.of(context)!.languageInfoText,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: EdgeInsets.all(8.0),
                    child: Icon(
                      Icons.info_outline,
                      size: 20,
                      color: AppTheme.colors(context).textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              S.of(context)!.chooseLanguageDescription,
              style: TextStyle(
                color: AppTheme.colors(context).textSecondary,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 16),
            const LanguageSelector(),
          ],
        ),
      ),
    );
  }

  Widget _buildCurrencyCard(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  LucideIcons.coins,
                  color: AppTheme.colors(context).accent,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  S.of(context)!.currency,
                  style: TextStyle(
                    color: AppTheme.colors(context).textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () => _showInfoDialog(
                    context,
                    S.of(context)!.currency,
                    S.of(context)!.currencyInfoText,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: EdgeInsets.all(8.0),
                    child: Icon(
                      Icons.info_outline,
                      size: 20,
                      color: AppTheme.colors(context).textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              S.of(context)!.setDefaultFiatCurrency,
              style: TextStyle(
                color: AppTheme.colors(context).textSecondary,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 16),
            _buildCurrencySelector(context),
          ],
        ),
      ),
    );
  }

  Widget _buildLightningAddressCard(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  LucideIcons.zap,
                  color: AppTheme.colors(context).accent,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  S.of(context)!.defaultLightningAddress,
                  style: TextStyle(
                    color: AppTheme.colors(context).textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () => _showInfoDialog(
                    context,
                    S.of(context)!.defaultLightningAddress,
                    S.of(context)!.lightningAddressInfoText,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: EdgeInsets.all(8.0),
                    child: Icon(
                      Icons.info_outline,
                      size: 20,
                      color: AppTheme.colors(context).textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              S.of(context)!.setDefaultLightningAddress,
              style: TextStyle(
                color: AppTheme.colors(context).textSecondary,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: AppTheme.colors(context).inputBackground,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
              ),
              child: TextFormField(
                controller: _lightningAddressController,
                style: TextStyle(color: AppTheme.colors(context).textPrimary),
                onChanged: (value) {
                  final cleanValue = value.trim().isEmpty ? null : value.trim();
                  ref
                      .read(settingsProvider.notifier)
                      .updateDefaultLightningAddress(cleanValue);

                  // Force sync immediately for empty values
                  if (cleanValue == null) {
                    _lightningAddressController.text = '';
                  }
                },
                decoration: InputDecoration(
                  border: InputBorder.none,
                  labelText: S.of(context)!.lightningAddressOptional,
                  labelStyle: TextStyle(color: AppTheme.colors(context).textSecondary),
                  hintText: S.of(context)!.enterLightningAddress,
                  hintStyle: TextStyle(color: AppTheme.colors(context).textSecondary),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRelaysCard(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  LucideIcons.radio,
                  color: AppTheme.colors(context).accent,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  S.of(context)!.relays,
                  style: TextStyle(
                    color: AppTheme.colors(context).textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () => _showInfoDialog(
                    context,
                    S.of(context)!.relays,
                    S.of(context)!.relaysInfoText,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: EdgeInsets.all(8.0),
                    child: Icon(
                      Icons.info_outline,
                      size: 20,
                      color: AppTheme.colors(context).textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            RelaySelector(),
          ],
        ),
      ),
    );
  }

  Widget _buildMostroCard(BuildContext context) {
    ref.watch(mostroNodesProvider);
    ref.watch(settingsProvider);
    final notifier = ref.read(mostroNodesProvider.notifier);
    final selectedNode = notifier.selectedNode;

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  LucideIcons.server,
                  color: AppTheme.colors(context).accent,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  S.of(context)!.serverNode,
                  style: TextStyle(
                    color: AppTheme.colors(context).textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () => _showInfoDialog(
                    context,
                    S.of(context)!.serverNode,
                    S.of(context)!.mostroInfoText,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: EdgeInsets.all(8.0),
                    child: Icon(
                      Icons.info_outline,
                      size: 20,
                      color: AppTheme.colors(context).textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              S.of(context)!.serverNodeDescription,
              style: TextStyle(
                color: AppTheme.colors(context).textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 16),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => MostroNodeSelector.show(context),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.colors(context).inputBackground,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1),
                    ),
                  ),
                  child: Row(
                    children: [
                      if (selectedNode != null) ...[
                        MostroNodeAvatar(node: selectedNode),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      selectedNode.displayName,
                                      style: TextStyle(
                                        color: AppTheme.colors(context).textPrimary,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (selectedNode.isTrusted) ...[
                                    const SizedBox(width: 8),
                                    const TrustedBadge(),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                selectedNode.pubkey,
                                style: TextStyle(
                                  color: AppTheme.colors(context).textSecondary,
                                  fontSize: 12,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ).withAutomationId(
                                  AutomationIds.settingsMostroNodePubkey),
                              const SizedBox(height: 2),
                              Text(
                                S.of(context)!.tapToSelectNode,
                                style: TextStyle(
                                  color: AppTheme.colors(context).textSecondary,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else
                        Expanded(
                          child: Text(
                            S.of(context)!.selectMostroNode,
                            style: TextStyle(
                              color: AppTheme.colors(context).textSecondary,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      Icon(
                        Icons.arrow_drop_down,
                        color: AppTheme.colors(context).textSecondary,
                      ),
                    ],
                  ),
                ),
              ).withAutomationId(AutomationIds.settingsMostroNode,
                  merge: false),
            ),
            const SizedBox(height: 12),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _switchingServerNode ? null : _addServerNode,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.colors(context).inputBackground,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppTheme.colors(context).accent.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        LucideIcons.plus,
                        color: AppTheme.colors(context).accent,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        S.of(context)!.addYourServer,
                        style: TextStyle(
                          color: AppTheme.colors(context).accentText,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ).withAutomationId(AutomationIds.settingsMostroNodeAdd,
                  merge: false),
            ),
            Container(
              margin: const EdgeInsets.only(top: 16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.colors(context).inputBackground,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.colors(context).divider),
              ),
              child: Text(
                S.of(context)!.communityDisclaimerBody,
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.colors(context).textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Opens the "add server" dialog directly, then connects the newly added
  /// node so the user's own daemon is actually used (not just listed).
  Future<void> _addServerNode() async {
    final pubkeysBefore =
        ref.read(mostroNodesProvider).map((n) => n.pubkey).toSet();
    await AddCustomNodeDialog.show(context, ref);
    if (!mounted) return;

    final pubkeysAfter =
        ref.read(mostroNodesProvider).map((n) => n.pubkey).toSet();
    final newPubkeys = pubkeysAfter.difference(pubkeysBefore);
    if (newPubkeys.isEmpty) return;

    await _selectServerNode(newPubkeys.first);
  }

  /// Selects [pubkey] as the active Mostro node and re-runs the restore
  /// process (relay reconnection + session restore), mirroring the node
  /// selector's switch flow.
  Future<void> _selectServerNode(String pubkey) async {
    if (_switchingServerNode) return;
    setState(() => _switchingServerNode = true);

    final colors = AppTheme.colors(context);
    final notifier = ref.read(mostroNodesProvider.notifier);
    final oldPubkey = ref.read(settingsProvider).mostroPublicKey;

    try {
      await notifier.selectNode(pubkey);

      if (oldPubkey != pubkey) {
        final restoreService = ref.read(restoreServiceProvider);
        final success = await restoreService.initRestoreProcess();
        if (!mounted) return;
        if (!success) {
          SnackBarHelper.showTopSnackBar(
            context,
            S.of(context)!.errorSwitchingNode,
            backgroundColor: colors.danger,
          );
          return;
        }
      }

      if (!mounted) return;
      final nodeName = notifier.selectedNode?.displayName ?? pubkey;
      SnackBarHelper.showTopSnackBar(
        context,
        S.of(context)!.nodeSwitchedSuccess(nodeName),
        backgroundColor: colors.success,
      );
    } catch (e) {
      logger.w('Server node switch failed', error: e);
      if (mounted) {
        SnackBarHelper.showTopSnackBar(
          context,
          S.of(context)!.errorSwitchingNode,
          backgroundColor: colors.danger,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _switchingServerNode = false);
      }
    }
  }

  Widget _buildCurrencySelector(BuildContext context) {
    final currenciesAsync = ref.watch(currencyCodesProvider);
    final settings = ref.watch(settingsProvider);
    final selectedFiatCode = settings.defaultFiatCode;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(8),
      ),
      child: currenciesAsync.when(
        loading: () => const Center(
          child: SizedBox(
            height: 24,
            width: 24,
            child: CircularProgressIndicator(),
          ),
        ),
        error: (error, stackTrace) => Row(
          children: [
            Text(S.of(context)!.errorLoadingCurrencies),
            TextButton(
              onPressed: () => ref.refresh(currencyCodesProvider),
              child: Text(S.of(context)!.retry),
            ),
          ],
        ),
        data: (currencies) {
          String displayText;
          if (selectedFiatCode != null) {
            final selectedCurrency = currencies[selectedFiatCode];
            displayText = selectedCurrency != null
                ? '${selectedCurrency.emoji.isNotEmpty ? selectedCurrency.emoji : '🏳️'} $selectedFiatCode - ${selectedCurrency.name}'
                : selectedFiatCode;
          } else {
            displayText = S.of(context)!.noCurrencySelected;
          }

          return InkWell(
            onTap: () async {
              final selectedCode = await CurrencySelectionDialog.show(
                context,
                ref,
                title: S.of(context)!.defaultFiatCurrency,
                currentSelection: selectedFiatCode,
              );
              if (selectedCode != null && context.mounted) {
                ref
                    .read(settingsProvider.notifier)
                    .updateDefaultFiatCode(selectedCode);
              }
            },
            child: Padding(
              padding: const EdgeInsets.all(12.0),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          S.of(context)!.defaultFiatCurrency,
                          style: TextStyle(
                            color: AppTheme.colors(context).textInactive,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          displayText,
                          style: TextStyle(
                            color: AppTheme.colors(context).textPrimary,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.arrow_drop_down,
                    color: AppTheme.colors(context).textInactive,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showInfoDialog(BuildContext context, String title, String content) {
    showDialog(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: AppTheme.colors(context).cardBackground,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
          ),
          title: Text(
            title,
            style: TextStyle(
              color: AppTheme.colors(context).textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          content: Text(
            content,
            style: TextStyle(
              color: AppTheme.colors(context).textSecondary,
              fontSize: 14,
              height: 1.5,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(
                S.of(context)!.ok,
                style: TextStyle(
                  color: AppTheme.colors(context).accentText,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
