import 'package:equatable/equatable.dart';

/// User-facing theme preference, persisted independently of Flutter so the
/// settings model stays free of a `material` import and unit-testable.
enum ThemeModePreference { system, light, dark, bitcoin }

/// Parses [name] into a [ThemeModePreference]; defaults to [ThemeModePreference.dark]
/// (the app's historical default) for null or unrecognized values.
ThemeModePreference themeModePreferenceFromName(String? name) {
  switch (name) {
    case 'system':
      return ThemeModePreference.system;
    case 'light':
      return ThemeModePreference.light;
    case 'dark':
      return ThemeModePreference.dark;
    case 'bitcoin':
      return ThemeModePreference.bitcoin;
    default:
      return ThemeModePreference.dark;
  }
}

class Settings extends Equatable {
  final bool fullPrivacyMode;
  final bool privateMode;
  final List<String> relays;
  final String mostroPublicKey;
  final String? defaultFiatCode;
  final String? selectedLanguage; // null means use system locale
  final String? defaultLightningAddress;
  final List<String> blacklistedRelays;
  final List<Map<String, dynamic>> userRelays;
  final bool isLoggingEnabled;
  // Push notification settings
  final bool pushNotificationsEnabled;
  final bool notificationSoundEnabled;
  final bool notificationVibrationEnabled;

  /// Per-category notification switches. Independent of each other and of the
  /// master [pushNotificationsEnabled]; each defaults to on.
  final bool notifyBitcoinTradingEnabled;
  final bool notifyTradeChatEnabled;
  final bool notifyMarketplaceEnabled;
  final bool notifyDisputesAdminEnabled;
  // Telegram notification linking (read-only): whether the user enabled the
  // account link. The daemon sends notifications directly once linked.
  final bool telegramNotificationsEnabled;
  final int? sessionExpirationHours;
  final ThemeModePreference themeMode;

  const Settings({
    required this.relays,
    required this.fullPrivacyMode,
    this.privateMode = false,
    required this.mostroPublicKey,
    this.defaultFiatCode,
    this.selectedLanguage,
    this.defaultLightningAddress,
    this.blacklistedRelays = const [],
    this.userRelays = const [],
    this.isLoggingEnabled = false,
    this.pushNotificationsEnabled = true,
    this.notificationSoundEnabled = true,
    this.notificationVibrationEnabled = true,
    this.notifyBitcoinTradingEnabled = true,
    this.notifyTradeChatEnabled = true,
    this.notifyMarketplaceEnabled = true,
    this.notifyDisputesAdminEnabled = true,
    this.telegramNotificationsEnabled = false,
    this.sessionExpirationHours,
    this.themeMode = ThemeModePreference.dark,
  });

  /// Value equality (deep on lists): the relay sync rewrites settings twice
  /// per kind 10002 event; without this every write rebuilt each watcher.
  @override
  List<Object?> get props => [
        fullPrivacyMode,
        privateMode,
        relays,
        mostroPublicKey,
        defaultFiatCode,
        selectedLanguage,
        defaultLightningAddress,
        blacklistedRelays,
        userRelays,
        isLoggingEnabled,
        pushNotificationsEnabled,
        notificationSoundEnabled,
        notificationVibrationEnabled,
        notifyBitcoinTradingEnabled,
        notifyTradeChatEnabled,
        notifyMarketplaceEnabled,
        notifyDisputesAdminEnabled,
        telegramNotificationsEnabled,
        sessionExpirationHours,
        themeMode,
      ];

  Settings copyWith({
    List<String>? relays,
    bool? privacyModeSetting,
    bool? privateMode,
    String? mostroPublicKey,
    String? defaultFiatCode,
    String? selectedLanguage,
    String? defaultLightningAddress,
    bool clearDefaultLightningAddress = false,
    List<String>? blacklistedRelays,
    List<Map<String, dynamic>>? userRelays,
    bool? isLoggingEnabled,
    bool? pushNotificationsEnabled,
    bool? notificationSoundEnabled,
    bool? notificationVibrationEnabled,
    bool? notifyBitcoinTradingEnabled,
    bool? notifyTradeChatEnabled,
    bool? notifyMarketplaceEnabled,
    bool? notifyDisputesAdminEnabled,
    bool? telegramNotificationsEnabled,
    int? sessionExpirationHours,
    bool clearSessionExpiration = false,
    ThemeModePreference? themeMode,
  }) {
    return Settings(
      relays: relays ?? this.relays,
      fullPrivacyMode: privacyModeSetting ?? fullPrivacyMode,
      privateMode: privateMode ?? this.privateMode,
      mostroPublicKey: mostroPublicKey ?? this.mostroPublicKey,
      defaultFiatCode: defaultFiatCode ?? this.defaultFiatCode,
      selectedLanguage: selectedLanguage ?? this.selectedLanguage,
      defaultLightningAddress: clearDefaultLightningAddress
          ? null
          : (defaultLightningAddress ?? this.defaultLightningAddress),
      blacklistedRelays: blacklistedRelays ?? this.blacklistedRelays,
      userRelays: userRelays ?? this.userRelays,
      isLoggingEnabled: isLoggingEnabled ?? this.isLoggingEnabled,
      pushNotificationsEnabled:
          pushNotificationsEnabled ?? this.pushNotificationsEnabled,
      notificationSoundEnabled:
          notificationSoundEnabled ?? this.notificationSoundEnabled,
      notificationVibrationEnabled:
          notificationVibrationEnabled ?? this.notificationVibrationEnabled,
      notifyBitcoinTradingEnabled:
          notifyBitcoinTradingEnabled ?? this.notifyBitcoinTradingEnabled,
      notifyTradeChatEnabled:
          notifyTradeChatEnabled ?? this.notifyTradeChatEnabled,
      notifyMarketplaceEnabled:
          notifyMarketplaceEnabled ?? this.notifyMarketplaceEnabled,
      notifyDisputesAdminEnabled:
          notifyDisputesAdminEnabled ?? this.notifyDisputesAdminEnabled,
      telegramNotificationsEnabled:
          telegramNotificationsEnabled ?? this.telegramNotificationsEnabled,
      sessionExpirationHours: clearSessionExpiration
          ? null
          : (sessionExpirationHours ?? this.sessionExpirationHours),
      themeMode: themeMode ?? this.themeMode,
    );
  }

  Map<String, dynamic> toJson() => {
        'relays': relays,
        'fullPrivacyMode': fullPrivacyMode,
        'privateMode': privateMode,
        'mostroPublicKey': mostroPublicKey,
        'defaultFiatCode': defaultFiatCode,
        'selectedLanguage': selectedLanguage,
        'defaultLightningAddress': defaultLightningAddress,
        'blacklistedRelays': blacklistedRelays,
        'userRelays': userRelays,
        'isLoggingEnabled': isLoggingEnabled,
        'pushNotificationsEnabled': pushNotificationsEnabled,
        'notificationSoundEnabled': notificationSoundEnabled,
        'notificationVibrationEnabled': notificationVibrationEnabled,
        'notifyBitcoinTradingEnabled': notifyBitcoinTradingEnabled,
        'notifyTradeChatEnabled': notifyTradeChatEnabled,
        'notifyMarketplaceEnabled': notifyMarketplaceEnabled,
        'notifyDisputesAdminEnabled': notifyDisputesAdminEnabled,
        'telegramNotificationsEnabled': telegramNotificationsEnabled,
        'sessionExpirationHours': sessionExpirationHours,
        'themeMode': themeMode.name,
      };

  factory Settings.fromJson(Map<String, dynamic> json) {
    return Settings(
      relays: (json['relays'] as List<dynamic>?)?.cast<String>() ?? [],
      fullPrivacyMode: json['fullPrivacyMode'] as bool,
      privateMode: json['privateMode'] as bool? ?? false,
      mostroPublicKey: json['mostroPublicKey'],
      defaultFiatCode: json['defaultFiatCode'],
      selectedLanguage: json['selectedLanguage'],
      defaultLightningAddress: json['defaultLightningAddress'],
      blacklistedRelays:
          (json['blacklistedRelays'] as List<dynamic>?)?.cast<String>() ?? [],
      userRelays: (json['userRelays'] as List<dynamic>?)
              ?.cast<Map<String, dynamic>>() ??
          [],
      isLoggingEnabled: json['isLoggingEnabled'] as bool? ?? false,
      pushNotificationsEnabled:
          json['pushNotificationsEnabled'] as bool? ?? true,
      notificationSoundEnabled:
          json['notificationSoundEnabled'] as bool? ?? true,
      notificationVibrationEnabled:
          json['notificationVibrationEnabled'] as bool? ?? true,
      notifyBitcoinTradingEnabled:
          json['notifyBitcoinTradingEnabled'] as bool? ?? true,
      notifyTradeChatEnabled:
          json['notifyTradeChatEnabled'] as bool? ?? true,
      notifyMarketplaceEnabled:
          json['notifyMarketplaceEnabled'] as bool? ?? true,
      notifyDisputesAdminEnabled:
          json['notifyDisputesAdminEnabled'] as bool? ?? true,
      telegramNotificationsEnabled:
          json['telegramNotificationsEnabled'] as bool? ?? false,
      sessionExpirationHours: json['sessionExpirationHours'] as int?,
      themeMode: themeModePreferenceFromName(json['themeMode'] as String?),
    );
  }
}
