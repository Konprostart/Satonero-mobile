import 'dart:convert';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/core/legacy_daemon_migration.dart';
import 'package:satonero_mobile/data/models/enums/storage_keys.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/services/fcm_service.dart';
import 'package:satonero_mobile/services/private_mode_proxy.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsNotifier extends StateNotifier<Settings> {
  final SharedPreferencesAsync _prefs;
  bool Function()? hasActiveSessions;
  static final String _storageKey = SharedPreferencesKeys.appSettings.value;

  FCMService? _fcmService;
  Future<void> Function()? _registerPushTokens;
  Future<void> Function()? _unregisterPushTokens;

  /// Wires the push toggle to the trades' push registrations. The callbacks
  /// act on the sessions, which this notifier does not own.
  void setPushServices(
    FCMService? fcmService, {
    required Future<void> Function() registerTokens,
    required Future<void> Function() unregisterTokens,
  }) {
    _fcmService = fcmService;
    _registerPushTokens = registerTokens;
    _unregisterPushTokens = unregisterTokens;
  }

  SettingsNotifier(this._prefs, {this.hasActiveSessions})
      : super(_defaultSettings());

  @override
  bool updateShouldNotify(Settings old, Settings current) => old != current;

  static Settings _defaultSettings() {
    return Settings(
      // A fresh install starts on Satonero's primary relay (with the fallback
      // in Config.bootstrapRelays used only if it is unreachable), and on the
      // Satonero public node. Existing installs keep whatever they saved: this
      // is only the value used when nothing is stored yet.
      relays: const [Config.primaryRelay],
      fullPrivacyMode: Config.fullPrivacyMode,
      mostroPublicKey: Config.mostroPubKey,
      selectedLanguage: null,
    );
  }

  Future<void> init() async {
    // Gate: the legacy daemon migration must complete before any settings are
    // read. Every foreground load goes through here, and `bootstrapAndRun`
    // awaits it before the ProviderContainer exists, so no daemon connection,
    // REQ or subscription can start from the legacy pubkey.
    await migrateLegacyUpstreamDaemon(_prefs);
    final settingsJson = await _prefs.getString(_storageKey);
    if (settingsJson != null) {
      try {
        state = Settings.fromJson(jsonDecode(settingsJson));
      } catch (_) {
        state = _defaultSettings();
      }
    } else {
      state = _defaultSettings();
    }
  }

  Future<void> updateRelays(List<String> newRelays) async {
    state = state.copyWith(relays: newRelays);
    await _saveToPrefs();
  }

  Future<void> updatePrivacyMode(bool newValue) async {
    state = state.copyWith(privacyModeSetting: newValue);
    await _saveToPrefs();
  }

  Future<bool> updatePrivateMode(bool newValue) async {
    // Disabling Private Mode is always allowed. Existing sessions and trade
    // keys are preserved; only new traffic may use a direct connection.

    state = state.copyWith(
      privateMode: newValue,
      privacyModeSetting: newValue ? true : state.fullPrivacyMode,
    );
    applyPrivateModeProxy(newValue);

    if (newValue) {
      try {
        await _unregisterPushTokens?.call();
      } catch (_) {}
      if (_fcmService != null) {
        state = state.copyWith(pushNotificationsEnabled: false);
      }
    }

    await _saveToPrefs();
    return true;
  }

  Future<void> updateMostroInstance(String newValue) async {
    final oldPubkey = state.mostroPublicKey;

    if (oldPubkey != newValue) {
      logger.i('Mostro change detected: $oldPubkey → $newValue');

      // COMPLETE RESET: Clear blacklist and user relays when changing Mostro
      state = state.copyWith(
        mostroPublicKey: newValue,
        blacklistedRelays: const [], // Clear blacklist
        userRelays: const [], // Clear user relays
      );

      logger.i('Reset blacklist and user relays for new Mostro instance');
    } else {
      // Only update pubkey if it's the same (without reset)
      state = state.copyWith(mostroPublicKey: newValue);
    }

    await _saveToPrefs();
  }

  Future<void> updateDefaultFiatCode(String newValue) async {
    state = state.copyWith(defaultFiatCode: newValue);
    await _saveToPrefs();
  }

  Future<void> updateSelectedLanguage(String? newValue) async {
    state = state.copyWith(selectedLanguage: newValue);
    await _saveToPrefs();
  }

  Future<void> updateThemeMode(ThemeModePreference newValue) async {
    state = state.copyWith(themeMode: newValue);
    await _saveToPrefs();
    logger.i('Theme mode changed to ${newValue.name}');
  }

  Future<void> updateDefaultLightningAddress(String? newValue) async {
    if (newValue == null || newValue.trim().isEmpty) {
      // Clear the Lightning address
      state = state.copyWith(clearDefaultLightningAddress: true);
    } else {
      // Set the Lightning address
      state = state.copyWith(defaultLightningAddress: newValue.trim());
    }
    await _saveToPrefs();
  }

  /// Add a relay URL to the blacklist to prevent it from being auto-synced from Mostro
  Future<void> addToBlacklist(String relayUrl) async {
    final normalized = _normalizeUrl(relayUrl);
    final currentBlacklist = List<String>.from(state.blacklistedRelays);
    if (!currentBlacklist.contains(normalized)) {
      currentBlacklist.add(normalized);
      state = state.copyWith(blacklistedRelays: currentBlacklist);
      await _saveToPrefs();
      logger.i('Added relay to blacklist: $normalized');
    }
  }

  /// Remove a relay URL from the blacklist, allowing it to be auto-synced again
  Future<void> removeFromBlacklist(String relayUrl) async {
    final normalized = _normalizeUrl(relayUrl);
    final currentBlacklist = List<String>.from(state.blacklistedRelays);
    if (currentBlacklist.remove(normalized)) {
      state = state.copyWith(blacklistedRelays: currentBlacklist);
      await _saveToPrefs();
      logger.i('Removed relay from blacklist: $normalized');
    }
  }

  /// Check if a relay URL is blacklisted
  bool isRelayBlacklisted(String relayUrl) {
    return state.blacklistedRelays.contains(_normalizeUrl(relayUrl));
  }

  /// Normalize relay URL for consistent comparison
  /// Trims whitespace, converts to lowercase, and removes trailing slash
  String _normalizeUrl(String url) {
    var u = url.trim().toLowerCase();
    if (u.endsWith('/')) u = u.substring(0, u.length - 1);
    return u;
  }

  /// Get all blacklisted relay URLs
  List<String> get blacklistedRelays =>
      List<String>.from(state.blacklistedRelays);

  /// Clear all blacklisted relays (reset to allow all auto-sync)
  Future<void> clearBlacklist() async {
    if (state.blacklistedRelays.isNotEmpty) {
      state = state.copyWith(blacklistedRelays: const []);
      await _saveToPrefs();
      logger.i('Cleared all blacklisted relays');
    }
  }

  /// Update user relays list (user-added relays with metadata)
  Future<void> updateUserRelays(
      List<Map<String, dynamic>> newUserRelays) async {
    state = state.copyWith(userRelays: newUserRelays);
    await _saveToPrefs();
    logger.i('Updated user relays: ${newUserRelays.length} relays');
  }

  Future<void> _saveToPrefs() async {
    try {
      final jsonString = jsonEncode(state.toJson());
      await _prefs.setString(_storageKey, jsonString);
    } catch (e, stackTrace) {
      // A failed settings write must never surface as an unhandled async
      // error out of a discarded `update*` future (the toggle handlers are
      // fire-and-forget). Log and continue with the in-memory state.
      logger.e('Failed to persist settings', error: e, stackTrace: stackTrace);
    }
  }

  Future<void> updateLoggingEnabled(bool newValue) async {
    state = state.copyWith(isLoggingEnabled: newValue);
    MemoryLogOutput.isLoggingEnabled = newValue;
    await _saveToPrefs();
  }

  /// Push toggle transitions run one after another. Run concurrently, the
  /// teardown of an earlier "off" would undo the registrations of a later
  /// "on" and delete the token they were made with.
  Future<void> _pushTransition = Future.value();

  @visibleForTesting
  Future<void> get pushTransition => _pushTransition;

  Future<void> updatePushNotificationsEnabled(bool newValue) async {
    state = state.copyWith(pushNotificationsEnabled: newValue);
    // Queued before any await so transitions keep the order of the toggles.
    // The guard keeps one failed transition from skipping every later one.
    _pushTransition = _pushTransition
        .then((_) => _applyPushSetting(newValue))
        .catchError((Object e) {
      logger.w('Push setting transition failed: $e');
    });
    await _saveToPrefs();
    logger.i('Push notifications ${newValue ? 'enabled' : 'disabled'}');
  }

  /// Applies [enabled] unless a later toggle already superseded it; that
  /// toggle's own transition is queued behind this one.
  Future<void> _applyPushSetting(bool enabled) async {
    if (state.pushNotificationsEnabled != enabled) return;
    if (enabled) {
      // Disabling dropped every registration, so re-enabling must restore them.
      try {
        await _registerPushTokens?.call();
      } catch (e) {
        logger.w('Failed to register push tokens: $e');
      }
    } else {
      await _disablePush();
    }
  }

  /// Unregisters every trade, then deletes the FCM token.
  Future<void> _disablePush() async {
    try {
      await _unregisterPushTokens?.call();
    } catch (e) {
      logger.w('Failed to unregister push tokens: $e');
    }

    // Re-enabled during the teardown: the queued enable re-registers with the
    // current token, which must stay valid.
    if (state.pushNotificationsEnabled) return;

    try {
      await _fcmService?.deleteToken();
      logger.i('FCM token deleted');
    } catch (e) {
      logger.w('Failed to delete FCM token: $e');
    }
  }

  Future<void> updateNotificationSoundEnabled(bool newValue) async {
    state = state.copyWith(notificationSoundEnabled: newValue);
    await _saveToPrefs();
  }

  Future<void> updateNotificationVibrationEnabled(bool newValue) async {
    state = state.copyWith(notificationVibrationEnabled: newValue);
    await _saveToPrefs();
  }

  Future<void> updateNotifyBitcoinTradingEnabled(bool newValue) async {
    state = state.copyWith(notifyBitcoinTradingEnabled: newValue);
    await _saveToPrefs();
  }

  Future<void> updateNotifyTradeChatEnabled(bool newValue) async {
    state = state.copyWith(notifyTradeChatEnabled: newValue);
    await _saveToPrefs();
  }

  Future<void> updateNotifyMarketplaceEnabled(bool newValue) async {
    state = state.copyWith(notifyMarketplaceEnabled: newValue);
    await _saveToPrefs();
  }

  Future<void> updateNotifyDisputesAdminEnabled(bool newValue) async {
    state = state.copyWith(notifyDisputesAdminEnabled: newValue);
    await _saveToPrefs();
  }

  Future<void> updateTelegramNotificationsEnabled(bool newValue) async {
    state = state.copyWith(telegramNotificationsEnabled: newValue);
    await _saveToPrefs();
    logger.i('Telegram notifications ${newValue ? 'enabled' : 'disabled'}');
  }

  Future<void> updateSessionExpirationHours(int newValue) async {
    final oldValue = state.sessionExpirationHours;
    state = state.copyWith(sessionExpirationHours: newValue);
    await _saveToPrefs();
    logger.i('Session expiration changed: $oldValue → $newValue hours');
  }

  Settings get settings => state.copyWith();
}
