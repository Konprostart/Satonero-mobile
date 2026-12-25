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
import 'package:satonero_mobile/features/relays/relays_provider.dart';
import 'package:satonero_mobile/features/relays/widgets/relay_selector.dart';
import 'package:satonero_mobile/features/restore/restore_manager.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/features/settings/widgets/settings_row.dart';
import 'package:satonero_mobile/features/telegram/telegram_deep_link.dart';
import 'package:satonero_mobile/features/telegram/telegram_link_provider.dart';
import 'package:satonero_mobile/features/telegram/telegram_link_service.dart';
import 'package:satonero_mobile/features/updater/updater_dialog.dart';
import 'package:satonero_mobile/features/wallet/providers/nwc_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import 'package:satonero_mobile/shared/utils/snack_bar_helper.dart';
import 'package:satonero_mobile/shared/widgets/currency_selection_dialog.dart';
import 'package:satonero_mobile/shared/widgets/language_selector.dart';
import 'package:satonero_mobile/shared/widgets/mostro_switch.dart';
import 'package:satonero_mobile/shared/widgets/trade_history_selector.dart';

/// Settings screen laid out as grouped rows with disclosure panels, following
/// the Mostro reference: a headerless general group, then PAYMENTS, NETWORK,
/// NOTIFICATIONS, PRIVACY and HELP, each a rounded card of rows with an icon,
/// a title, the current value and a chevron. Every Satonero option that was on
/// this screen before is still here with the same behaviour — only the
/// presentation changed.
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

  /// Ids of the rows whose panel is currently open. One row at a time keeps the
  /// screen short, like the sub-pages of the reference design.
  String? _expandedRow;

  static const _rowLanguage = 'language';
  static const _rowAppearance = 'appearance';
  static const _rowFiat = 'fiat';
  static const _rowLightning = 'lightning';
  static const _rowServer = 'server';
  static const _rowRelays = 'relays';
  static const _rowPrivateMode = 'privateMode';
  static const _rowTradeHistory = 'tradeHistory';
  static const _rowTelegram = 'telegram';
  static const _rowDevTools = 'devTools';

  bool _isExpanded(String id) => _expandedRow == id;

  void _toggle(String id) => setState(() {
        _expandedRow = _expandedRow == id ? null : id;
      });

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final settings = ref.read(settingsProvider);
    _lightningAddressController =
        TextEditingController(text: settings.defaultLightningAddress ?? '');
    // Ask the node for the current Telegram link state as soon as Settings
    // opens, so the row reflects the node's truth (including after a restart)
    // instead of showing "Not connected" until a Connect is done.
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
    // linked on the node: refresh so the row shows Connected without the
    // user having to re-enter a token.
    if (state == AppLifecycleState.resumed && mounted) {
      _refreshTelegramStatus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final settings = ref.watch(settingsProvider);
    final s = S.of(context)!;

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
          s.settings,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      backgroundColor: colors.scaffoldBackground,
      body: SingleChildScrollView(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 4,
          bottom: 24 + MediaQuery.of(context).viewPadding.bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsGroup(
              children: [
                _languageRow(context, settings),
                _appearanceRow(context, settings),
                _fiatRow(context, settings),
                SettingsRow(
                  icon: LucideIcons.bell,
                  title: s.pushNotifications,
                  value: settings.pushNotificationsEnabled
                      ? s.privateModeOn
                      : s.privateModeOff,
                  onTap: () => context.push('/notification_settings'),
                ),
              ],
            ),
            SettingsSectionHeader(s.settingsSectionPayments),
            SettingsGroup(
              children: [
                _lightningRow(context, s),
                _nwcWalletRow(context, s),
                SettingsRow(
                  icon: LucideIcons.coins,
                  title: s.cashuMintWallet,
                  onTap: () => context.push('/cashu_wallet'),
                ),
              ],
            ),
            SettingsSectionHeader(s.settingsSectionNetwork),
            SettingsGroup(
              children: [
                _serverRow(context, s),
                _relaysRow(context, s),
              ],
            ),
            SettingsSectionHeader(s.notifications),
            SettingsGroup(children: [_telegramRow(context, s)]),
            SettingsSectionHeader(s.privacy),
            SettingsGroup(
              children: [
                _privateModeRow(context, s),
                _tradeHistoryRow(context, s),
              ],
            ),
            SettingsSectionHeader(s.settingsSectionHelp),
            SettingsGroup(
              children: [
                SettingsRow(
                  icon: LucideIcons.fileText,
                  title: s.logsReport,
                  onTap: () => context.push('/logs'),
                ),
                SettingsRow(
                  icon: LucideIcons.share2,
                  title: s.shareSatoneroTitle,
                  onTap: () => context.push('/share_satonero'),
                ),
                SettingsRow(
                  icon: LucideIcons.download,
                  title: s.updaterMenuTitle,
                  onTap: () => UpdaterDialog.show(context),
                ),
                _devToolsRow(context, s),
                SettingsRow(
                  icon: LucideIcons.lifeBuoy,
                  title: s.support,
                  onTap: () => context.push('/support'),
                ),
                SettingsRow(
                  icon: LucideIcons.info,
                  title: s.about,
                  onTap: () => context.push('/about'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _languageLabel(BuildContext context, String? code) {
    final s = S.of(context)!;
    switch (code) {
      case 'en':
        return s.english;
      case 'es':
        return s.spanish;
      case 'it':
        return s.italian;
      case 'fr':
        return s.french;
      case 'de':
        return s.german;
      case 'pt':
        return s.portuguese;
      case 'nl':
        return s.dutch;
      default:
        return s.systemDefault;
    }
  }

  String _themeLabel(BuildContext context, ThemeModePreference mode) {
    final s = S.of(context)!;
    switch (mode) {
      case ThemeModePreference.system:
        return s.themeSystem;
      case ThemeModePreference.light:
        return s.themeLight;
      case ThemeModePreference.dark:
        return s.themeDark;
      case ThemeModePreference.bitcoin:
        return s.themeBitcoin;
      case ThemeModePreference.zingo:
        return s.themeZingo;
    }
  }

  Widget _languageRow(BuildContext context, Settings settings) {
    final s = S.of(context)!;
    return SettingsRow(
      icon: LucideIcons.globe,
      title: s.language,
      value: _languageLabel(context, settings.selectedLanguage),
      onTap: () => _toggle(_rowLanguage),
      onInfo: () => _showInfoDialog(
        context,
        s.language,
        s.languageInfoText,
      ),
      expanded: _isExpanded(_rowLanguage),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.chooseLanguageDescription,
            style: TextStyle(
              color: AppTheme.colors(context).textSecondary,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 12),
          const LanguageSelector(),
        ],
      ),
    );
  }

  Widget _appearanceRow(BuildContext context, Settings settings) {
    final s = S.of(context)!;
    final themeMode = settings.themeMode;
    return SettingsRow(
      icon: LucideIcons.sunMoon,
      title: s.appearance,
      value: _themeLabel(context, themeMode),
      onTap: () => _toggle(_rowAppearance),
      onInfo: () => _showInfoDialog(
        context,
        s.appearance,
        s.appearanceDescription,
      ),
      expanded: _isExpanded(_rowAppearance),
      child: SizedBox(
        width: double.infinity,
        // Five segments are too wide for a phone in portrait at the default
        // label size: the button scrolls horizontally instead of overflowing.
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<ThemeModePreference>(
            segments: [
              ButtonSegment(
                value: ThemeModePreference.system,
                label: Text(s.themeSystem),
                icon: const Icon(LucideIcons.monitor, size: 16),
              ),
              ButtonSegment(
                value: ThemeModePreference.light,
                label: Text(s.themeLight),
                icon: const Icon(LucideIcons.sun, size: 16),
              ),
              ButtonSegment(
                value: ThemeModePreference.dark,
                label: Text(s.themeDark),
                icon: const Icon(LucideIcons.moon, size: 16),
              ),
              ButtonSegment(
                value: ThemeModePreference.bitcoin,
                label: Text(s.themeBitcoin),
                icon: const Icon(LucideIcons.bitcoin, size: 16),
              ),
              ButtonSegment(
                value: ThemeModePreference.zingo,
                label: Text(s.themeZingo),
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
    );
  }

  Widget _fiatRow(BuildContext context, Settings settings) {
    final s = S.of(context)!;
    return SettingsRow(
      icon: LucideIcons.coins,
      title: s.currency,
      value: settings.defaultFiatCode ?? s.noCurrencySelected,
      onTap: () => _toggle(_rowFiat),
      onInfo: () => _showInfoDialog(context, s.currency, s.currencyInfoText),
      expanded: _isExpanded(_rowFiat),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.setDefaultFiatCurrency,
            style: TextStyle(
              color: AppTheme.colors(context).textSecondary,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 10),
          _buildCurrencySelector(context),
        ],
      ),
    );
  }

  Widget _lightningRow(BuildContext context, S s) {
    final address = ref.watch(settingsProvider).defaultLightningAddress;
    return SettingsRow(
      icon: LucideIcons.zap,
      title: s.defaultLightningAddress,
      value: address,
      onTap: () => _toggle(_rowLightning),
      onInfo: () => _showInfoDialog(
        context,
        s.defaultLightningAddress,
        s.lightningAddressInfoText,
      ),
      expanded: _isExpanded(_rowLightning),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.setDefaultLightningAddress,
            style: TextStyle(
              color: AppTheme.colors(context).textSecondary,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: AppTheme.colors(context).inputBackground,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppTheme.colors(context).divider,
              ),
            ),
            child: TextFormField(
              controller: _lightningAddressController,
              style: TextStyle(color: AppTheme.colors(context).textPrimary),
              onChanged: (value) {
                final cleanValue = value.trim().isEmpty ? null : value.trim();
                ref
                    .read(settingsProvider.notifier)
                    .updateDefaultLightningAddress(cleanValue);
                if (cleanValue == null) {
                  _lightningAddressController.text = '';
                }
              },
              decoration: InputDecoration(
                border: InputBorder.none,
                labelText: s.lightningAddressOptional,
                labelStyle:
                    TextStyle(color: AppTheme.colors(context).textSecondary),
                hintText: s.enterLightningAddress,
                hintStyle:
                    TextStyle(color: AppTheme.colors(context).textSecondary),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 8,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _nwcWalletRow(BuildContext context, S s) {
    final nwcState = ref.watch(nwcProvider);
    final colors = AppTheme.colors(context);
    final isConnected = nwcState.status == NwcStatus.connected;
    return SettingsRow(
      icon: LucideIcons.plug,
      title: s.wallet,
      value: isConnected
          ? (nwcState.walletAlias ?? s.walletConnected)
          : s.walletDisconnected,
      valueColor: isConnected ? null : colors.warning,
      onTap: () => context.push('/wallet_settings'),
    );
  }

  Widget _serverRow(BuildContext context, S s) {
    ref.watch(mostroNodesProvider);
    final notifier = ref.read(mostroNodesProvider.notifier);
    final selectedNode = notifier.selectedNode;
    final colors = AppTheme.colors(context);

    return SettingsRow(
      icon: LucideIcons.server,
      title: s.serverNode,
      value: selectedNode?.displayName ?? s.selectMostroNode,
      onTap: () => _toggle(_rowServer),
      onInfo: () => _showInfoDialog(context, s.serverNode, s.mostroInfoText),
      expanded: _isExpanded(_rowServer),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.serverNodeDescription,
            style: TextStyle(color: colors.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 12),
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => MostroNodeSelector.show(context),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.inputBackground,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.divider),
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
                                      color: colors.textPrimary,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                    ),
                                    maxLines: 1,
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
                                color: colors.textSecondary,
                                fontSize: 12,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ).withAutomationId(
                                AutomationIds.settingsMostroNodePubkey),
                            const SizedBox(height: 2),
                            Text(
                              s.tapToSelectNode,
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else
                      Expanded(
                        child: Text(
                          s.selectMostroNode,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    Icon(
                      Icons.arrow_drop_down,
                      color: colors.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: _switchingServerNode ? null : _addServerNode,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.inputBackground,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: colors.accent.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(LucideIcons.plus, color: colors.accent, size: 18),
                    const SizedBox(width: 8),
                    Text(
                      s.addYourServer,
                      style: TextStyle(
                        color: colors.accentText,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ).withAutomationId(AutomationIds.settingsMostroNodeAdd,
              merge: false),
          const SizedBox(height: 10),
          Text(
            s.communityDisclaimerBody,
            style: TextStyle(color: colors.textSecondary, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _relaysRow(BuildContext context, S s) {
    final relays = ref.watch(relaysProvider);
    final healthy = relays.where((r) => r.isHealthy).length;
    return SettingsRow(
      icon: LucideIcons.radio,
      title: s.relays,
      value: relays.isEmpty ? null : '$healthy/${relays.length}',
      valueColor: relays.isNotEmpty && healthy == relays.length
          ? AppTheme.colors(context).success
          : null,
      onTap: () => _toggle(_rowRelays),
      onInfo: () => _showInfoDialog(context, s.relays, s.relaysInfoText),
      expanded: _isExpanded(_rowRelays),
      child: const RelaySelector(),
    );
  }

  Widget _privateModeRow(BuildContext context, S s) {
    final settings = ref.watch(settingsProvider);
    return SettingsRow(
      icon: LucideIcons.shield,
      title: s.privateModeTitle,
      value: settings.privateMode ? s.privateModeOn : s.privateModeOff,
      onTap: () => _toggle(_rowPrivateMode),
      onInfo: () => _showPrivateModeInfo(context),
      expanded: _isExpanded(_rowPrivateMode),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.privateModeDescription,
            style: TextStyle(
              color: AppTheme.colors(context).textSecondary,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  settings.privateMode
                      ? s.privateModeStatusOn
                      : s.privateModeStatusOff,
                  style: TextStyle(
                    color: AppTheme.colors(context).textSecondary,
                    fontSize: 12,
                  ),
                ),
              ),
              Switch(
                value: settings.privateMode,
                onChanged: (value) async {
                  if (!value) {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: Text(s.privateModeTitle),
                        content: Text(s.privateModeDisableWarning),
                        actions: [
                          TextButton(
                            onPressed: () =>
                                Navigator.of(dialogContext).pop(false),
                            child: Text(s.cancel),
                          ),
                          TextButton(
                            onPressed: () =>
                                Navigator.of(dialogContext).pop(true),
                            child: Text(s.privateModeClose),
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
        ],
      ),
    );
  }

  Widget _tradeHistoryRow(BuildContext context, S s) {
    return SettingsRow(
      icon: LucideIcons.history,
      title: s.tradeHistory,
      onTap: () => _toggle(_rowTradeHistory),
      expanded: _isExpanded(_rowTradeHistory),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.tradeHistoryDescription,
            style: TextStyle(
              color: AppTheme.colors(context).textSecondary,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 10),
          const TradeHistorySelector(),
        ],
      ),
    );
  }

  Widget _telegramRow(BuildContext context, S s) {
    final colors = AppTheme.colors(context);
    final hasBot = _telegramStatus.hasBot;
    return SettingsRow(
      icon: Icons.telegram,
      title: s.telegramNotifications,
      value: hasBot
          ? (_telegramStatus.botUsername != null
              ? '@${_telegramStatus.botUsername}'
              : s.walletConnected)
          : null,
      valueColor: _telegramStatus.linked ? colors.success : null,
      onTap: () => _toggle(_rowTelegram),
      expanded: _isExpanded(_rowTelegram),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  s.telegramNotificationsDescription,
                  style: TextStyle(color: colors.textSecondary, fontSize: 13),
                ),
              ),
              const SizedBox(width: 8),
              MostroSwitch(
                key: const Key('telegramNotificationsSwitch'),
                value: _telegramSwitchValue,
                onChanged: hasBot && !_telegramBusy
                    ? _handleTelegramToggle
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('telegramTokenField'),
            controller: _telegramTokenController,
            obscureText: !_telegramTokenVisible,
            style: TextStyle(color: colors.textPrimary, fontSize: 14),
            decoration: InputDecoration(
              labelText: s.telegramTokenLabel,
              labelStyle: TextStyle(color: colors.textSecondary),
              suffixIcon: IconButton(
                icon: Icon(
                  _telegramTokenVisible ? Icons.visibility_off : Icons.visibility,
                  size: 20,
                  color: colors.textSecondary,
                ),
                onPressed: () {
                  setState(() => _telegramTokenVisible = !_telegramTokenVisible);
                },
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
                child: Text(s.telegramConnect),
              ),
              if (hasBot)
                OutlinedButton(
                  key: const Key('telegramOpenBotButton'),
                  onPressed: _openTelegramBot,
                  child: Text(s.telegramOpenBot),
                ),
              if (_telegramStatus.state != 'none')
                TextButton(
                  key: const Key('telegramDisconnectButton'),
                  onPressed: _linkingTelegram ? null : _disconnectTelegram,
                  child: Text(s.telegramDisconnect),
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
                  : colors.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (_linkingTelegram) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.accent,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  s.telegramLinking,
                  style: TextStyle(color: colors.textSecondary, fontSize: 13),
                ),
              ],
            ),
          ],
          if (!Config.telegramConfigured) ...[
            const SizedBox(height: 8),
            Text(
              s.telegramBotNotConfigured,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 12,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _devToolsRow(BuildContext context, S s) {
    final colors = AppTheme.colors(context);
    return SettingsRow(
      icon: LucideIcons.bug,
      title: s.devTools,
      onTap: () => _toggle(_rowDevTools),
      expanded: _isExpanded(_rowDevTools),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.devToolsWarning,
            style: TextStyle(color: colors.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: () => context.push('/logs'),
            icon: const Icon(LucideIcons.fileText, size: 18),
            label: Text(s.logsReport),
          ),
        ],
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
    final colors = AppTheme.colors(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        color: colors.inputBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.divider),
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
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.all(12.0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      displayText,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.arrow_drop_down,
                    color: colors.textInactive,
                  ),
                ],
              ),
            ),
          );
        },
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

  void _showInfoDialog(BuildContext context, String title, String content) {
    showDialog(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: AppTheme.colors(context).cardBackground,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: AppTheme.colors(context).divider),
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
