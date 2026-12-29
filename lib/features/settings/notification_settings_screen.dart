import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:heroicons/heroicons.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/shared/widgets/mostro_switch.dart';
import 'package:satonero_mobile/generated/l10n.dart';

class NotificationSettingsScreen extends ConsumerWidget {
  const NotificationSettingsScreen({super.key});

  bool get _isPlatformSupported {
    if (kIsWeb) return false;
    return Platform.isAndroid || Platform.isIOS;
  }

  /// Whether the push-server-backed delivery path is available. This only
  /// gates the informational "not configured / not supported" banner and the
  /// FCM registration behind the scenes — it must never disable the toggle
  /// itself, otherwise the user cannot switch notifications off when the
  /// build has no push server (Satonero's default).
  bool get _isPushSupported => _isPlatformSupported && Config.pushConfigured;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: HeroIcon(HeroIcons.arrowLeft, color: AppTheme.colors(context).textPrimary),
          onPressed: () => context.pop(),
        ),
        title: Text(
          S.of(context)!.notifications,
          style: TextStyle(
            color: AppTheme.colors(context).textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      backgroundColor: AppTheme.colors(context).scaffoldBackground,
      body: SingleChildScrollView(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: 16 + MediaQuery.of(context).viewPadding.bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildPushNotificationsCard(context, ref, settings),
            const SizedBox(height: 16),
            _buildCategoriesCard(context, ref, settings),
            const SizedBox(height: 16),
            _buildNotificationPreferencesCard(context, ref, settings),
            const SizedBox(height: 16),
            _buildPrivacyInfoCard(context),
          ],
        ),
      ),
    );
  }

  Widget _buildPushNotificationsCard(
    BuildContext context,
    WidgetRef ref,
    settings,
  ) {
    final isEnabled = settings.pushNotificationsEnabled;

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
                Expanded(
                  child: Text(
                    S.of(context)!.pushNotifications,
                    style: TextStyle(
                      color: AppTheme.colors(context).textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                MostroSwitch(
                  value: isEnabled,
                  onChanged: _isPlatformSupported
                      ? (value) {
                          ref
                              .read(settingsProvider.notifier)
                              .updatePushNotificationsEnabled(value);
                        }
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              S.of(context)!.pushNotificationsDescription,
              style: TextStyle(
                color: AppTheme.colors(context).textSecondary,
                fontSize: 14,
              ),
            ),
            if (!_isPushSupported) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.colors(context).inputBackground,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.colors(context).divider),
                ),
                child: Row(
                  children: [
                     Icon(
                      LucideIcons.alertTriangle,
                      color: AppTheme.colors(context).accent,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _isPlatformSupported
                            ? S.of(context)!.pushNotificationsNotConfigured
                            : S.of(context)!.pushNotificationsNotSupported,
                        style:  TextStyle(
                          color: AppTheme.colors(context).accentText,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Per-category switches. Independent of each other and of the master
  /// switch; when the master switch is off they are shown but disabled.
  Widget _buildCategoriesCard(BuildContext context, WidgetRef ref, settings) {
    final master = settings.pushNotificationsEnabled;

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colors(context).cardBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  LucideIcons.list,
                  color: AppTheme.colors(context).accent,
                  size: 24,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    S.of(context)!.notificationCategories,
                    style: TextStyle(
                      color: AppTheme.colors(context).textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              S.of(context)!.notificationCategoriesDescription,
              style: TextStyle(
                color: AppTheme.colors(context).textSecondary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 16),
            _buildPreferenceToggle(
              context: context,
              icon: LucideIcons.bitcoin,
              title: S.of(context)!.notifyBitcoinTrading,
              subtitle: S.of(context)!.notifyBitcoinTradingDescription,
              value: settings.notifyBitcoinTradingEnabled,
              enabled: master,
              onChanged: (value) => ref
                  .read(settingsProvider.notifier)
                  .updateNotifyBitcoinTradingEnabled(value),
            ),
            const SizedBox(height: 12),
            _buildPreferenceToggle(
              context: context,
              icon: LucideIcons.messageCircle,
              title: S.of(context)!.notifyTradeChat,
              subtitle: S.of(context)!.notifyTradeChatDescription,
              value: settings.notifyTradeChatEnabled,
              enabled: master,
              onChanged: (value) => ref
                  .read(settingsProvider.notifier)
                  .updateNotifyTradeChatEnabled(value),
            ),
            const SizedBox(height: 12),
            _buildPreferenceToggle(
              context: context,
              icon: LucideIcons.store,
              title: S.of(context)!.notifyMarketplace,
              subtitle: S.of(context)!.notifyMarketplaceDescription,
              value: settings.notifyMarketplaceEnabled,
              enabled: master,
              onChanged: (value) => ref
                  .read(settingsProvider.notifier)
                  .updateNotifyMarketplaceEnabled(value),
            ),
            const SizedBox(height: 12),
            _buildPreferenceToggle(
              context: context,
              icon: LucideIcons.shield,
              title: S.of(context)!.notifyDisputesAdmin,
              subtitle: S.of(context)!.notifyDisputesAdminDescription,
              value: settings.notifyDisputesAdminEnabled,
              enabled: master,
              onChanged: (value) => ref
                  .read(settingsProvider.notifier)
                  .updateNotifyDisputesAdminEnabled(value),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotificationPreferencesCard(
    BuildContext context,
    WidgetRef ref,
    settings,
  ) {
    final pushEnabled = settings.pushNotificationsEnabled;
    final soundEnabled = settings.notificationSoundEnabled;
    final vibrationEnabled = settings.notificationVibrationEnabled;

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
                  LucideIcons.settings,
                  color: AppTheme.colors(context).accent,
                  size: 24,
                ),
                const SizedBox(width: 12),
                Text(
                  S.of(context)!.notificationPreferences,
                  style: TextStyle(
                    color: AppTheme.colors(context).textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _buildPreferenceToggle(
              context: context,
              icon: LucideIcons.volume2,
              title: S.of(context)!.notificationSound,
              subtitle: S.of(context)!.notificationSoundDescription,
              value: soundEnabled,
              enabled: pushEnabled,
              onChanged: (value) {
                ref
                    .read(settingsProvider.notifier)
                    .updateNotificationSoundEnabled(value);
              },
            ),
            const SizedBox(height: 16),
            _buildPreferenceToggle(
              context: context,
              icon: LucideIcons.vibrate,
              title: S.of(context)!.notificationVibration,
              subtitle: S.of(context)!.notificationVibrationDescription,
              value: vibrationEnabled,
              enabled: pushEnabled,
              onChanged: (value) {
                ref
                    .read(settingsProvider.notifier)
                    .updateNotificationVibrationEnabled(value);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPreferenceToggle({
    required BuildContext context,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required bool enabled,
    required ValueChanged<bool> onChanged,
  }) {
    return Opacity(
      opacity: enabled ? 1.0 : 0.5,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppTheme.colors(context).inputBackground,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1)),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: AppTheme.colors(context).accent,
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: AppTheme.colors(context).textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: AppTheme.colors(context).textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            MostroSwitch(
              value: value,
              onChanged: enabled ? onChanged : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrivacyInfoCard(BuildContext context) {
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
                  LucideIcons.shield,
                  color: AppTheme.colors(context).accent,
                  size: 24,
                ),
                const SizedBox(width: 12),
                Text(
                  S.of(context)!.privacyInfo,
                  style: TextStyle(
                    color: AppTheme.colors(context).textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              S.of(context)!.pushNotificationsPrivacyInfo,
              style: TextStyle(
                color: AppTheme.colors(context).textSecondary,
                fontSize: 14,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            _buildPrivacyBullet(
              context,
              LucideIcons.check,
              S.of(context)!.privacyBulletSilentPush,
              AppTheme.colors(context).success,
            ),
            const SizedBox(height: 8),
            _buildPrivacyBullet(
              context,
              LucideIcons.check,
              S.of(context)!.privacyBulletEncryptedTokens,
              AppTheme.colors(context).success,
            ),
            const SizedBox(height: 8),
            _buildPrivacyBullet(
              context,
              LucideIcons.check,
              S.of(context)!.privacyBulletLocalDecryption,
              AppTheme.colors(context).success,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrivacyBullet(
    BuildContext context,
    IconData icon,
    String text,
    Color color,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 18),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: AppTheme.colors(context).textSecondary,
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }
}
