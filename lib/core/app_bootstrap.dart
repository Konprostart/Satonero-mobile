import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:satonero_mobile/core/app.dart';
import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/firebase_options.dart';
import 'package:satonero_mobile/core/push_registration_wiring.dart';
import 'package:satonero_mobile/features/relays/relay.dart';
import 'package:satonero_mobile/features/auth/providers/auth_notifier_provider.dart';
import 'package:satonero_mobile/features/relays/relays_provider.dart';
import 'package:satonero_mobile/features/settings/settings_notifier.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/background/background_service.dart';
import 'package:satonero_mobile/features/notifications/services/background_notification_service.dart';
import 'package:satonero_mobile/services/fcm_service.dart';
import 'package:satonero_mobile/services/push_notification_service.dart';
import 'package:satonero_mobile/shared/providers/background_service_provider.dart';
import 'package:satonero_mobile/shared/providers/providers.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';
import 'package:satonero_mobile/shared/utils/biometrics_helper.dart';
import 'package:satonero_mobile/shared/utils/notification_permission_helper.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/services/private_mode_proxy.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timeago/timeago.dart' as timeago;

/// Builds every dependency, seeds optional test relays and runs the app.
///
/// `seedRelays` is non-empty only for the Mortsom test entry point
/// (`lib/main_mortsom.dart`): on the first launch of a fresh install the
/// list becomes the user relays, so relay discovery starts from the local
/// test relay instead of the public bootstrap relays.
Future<void> bootstrapAndRun({List<String> seedRelays = const []}) async {
  WidgetsFlutterBinding.ensureInitialized();

  initIsolateLogReceiver();

  await requestNotificationPermissionIfNeeded();

  final biometricsHelper = BiometricsHelper();
  final sharedPreferences = SharedPreferencesAsync();
  final secureStorage = const FlutterSecureStorage();

  final mostroDatabase = await openMostroDatabase('mostro.db');
  final eventsDatabase = await openMostroDatabase('events.db');

  // SettingsNotifier.init() runs the legacy daemon migration first.
  final settings = SettingsNotifier(sharedPreferences);
  await settings.init();
  if (Config.legacyBuildPinRejected) {
    logger.w('MOSTRO_PUB_KEY is the legacy upstream daemon and was rejected; '
        'no daemon is configured until the user selects one.');
  }
  await seedTestRelays(settings, seedRelays);
  applyPrivateModeProxy(settings.settings.privateMode);

  await initializeNotifications();

  _initializeTimeAgoLocalization();

  final backgroundService = createBackgroundService(settings.settings);
  await backgroundService.init();

  // Initialize FCM (skip on Linux)
  final pushServices = await _initializeFirebaseMessaging(
    sharedPreferences,
    privateMode: settings.settings.privateMode,
  );

  final container = ProviderContainer(
    overrides: [
      settingsProvider.overrideWith((b) => settings),
      backgroundServiceProvider.overrideWithValue(backgroundService),
      biometricsHelperProvider.overrideWithValue(biometricsHelper),
      sharedPreferencesProvider.overrideWithValue(sharedPreferences),
      secureStorageProvider.overrideWithValue(secureStorage),
      mostroDatabaseProvider.overrideWithValue(mostroDatabase),
      eventDatabaseProvider.overrideWithValue(eventsDatabase),
      if (pushServices != null) ...[
        fcmServiceProvider.overrideWithValue(pushServices.fcmService),
        pushNotificationServiceProvider
            .overrideWithValue(pushServices.pushService),
      ],
    ],
  );

  settings.hasActiveSessions = () => container.read(sessionNotifierProvider).isNotEmpty;

  // Initialize relay sync on app start
  _initializeRelaySynchronization(container);

  // Connect push notification service with session notifier and settings
  if (pushServices != null) {
    _initializePushNotificationIntegration(container, pushServices);
  }

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const SatoneroApp(),
    ),
  );
}

/// Seeds `relays` as user relays when the settings hold no relay yet.
/// Idempotent: a second launch keeps whatever the user configured.
Future<void> seedTestRelays(
    SettingsNotifier settings, List<String> relays) async {
  if (relays.isEmpty || settings.settings.relays.isNotEmpty) {
    return;
  }
  await settings.updateRelays(relays);
  await settings.updateUserRelays(
    relays
        .map((url) => Relay(url: url, source: RelaySource.user).toJson())
        .toList(),
  );
}

/// Initialize relay synchronization on app startup
void _initializeRelaySynchronization(ProviderContainer container) {
  try {
    // Read the relays provider to trigger initialization of RelaysNotifier
    // This will automatically start sync with the configured Mostro instance
    container.read(relaysProvider);
  } catch (e) {
    // Log error but don't crash app if relay sync initialization fails
    logger.e('Failed to initialize relay synchronization', error: e);
  }
}

/// Initialize push notification integration with session notifier and settings
void _initializePushNotificationIntegration(
  ProviderContainer container,
  _PushServices pushServices,
) {
  try {
    wirePushRegistration(
      sessions: container.read(sessionNotifierProvider.notifier),
      settings: container.read(settingsProvider.notifier),
      pushService: pushServices.pushService,
      fcmService: pushServices.fcmService,
    );

    logger.i('Push notification integration initialized');
  } catch (e) {
    logger.e('Failed to initialize push notification integration', error: e);
  }
}

/// Initialize timeago localization for supported languages
void _initializeTimeAgoLocalization() {
  // Set Spanish locale for timeago
  timeago.setLocaleMessages('es', timeago.EsMessages());

  // Set Italian locale for timeago
  timeago.setLocaleMessages('it', timeago.ItMessages());

  // Set German locale for timeago
  timeago.setLocaleMessages('de', timeago.DeMessages());

  // Set French locale for timeago
  timeago.setLocaleMessages('fr', timeago.FrMessages());

  // Set Portuguese locale for timeago
  timeago.setLocaleMessages('pt', timeago.PtBrMessages());

  // Set Dutch locale for timeago
  timeago.setLocaleMessages('nl', timeago.NlMessages());

  // Serbian (Latin) uses the Croatian/Bosnian timeago tables; timeago has no
  // separate Serbian class and the phrasing matches Latin Serbian.
  timeago.setLocaleMessages('sr', timeago.HrMessages());
  timeago.setLocaleMessages('sr_Latn', timeago.HrMessages());

  // English is already the default, no need to set it
}

/// Result of Firebase/push notification initialization
class _PushServices {
  final FCMService fcmService;
  final PushNotificationService pushService;

  _PushServices({required this.fcmService, required this.pushService});
}

/// Initialize Firebase Cloud Messaging and Push Notification Service
/// Returns the initialized services, or null if not supported/failed
Future<_PushServices?> _initializeFirebaseMessaging(
    SharedPreferencesAsync prefs, {bool privateMode = false}) async {
  try {
    if (privateMode) {
      logger.i('Private Mode enabled - skipping Firebase/FCM initialization');
      return null;
    }

    // Skip Firebase initialization on Linux (not supported)
    if (!kIsWeb && Platform.isLinux) {
      logger.i('Firebase not supported on Linux - skipping FCM initialization');
      return null;
    }

    // Satonero ships no Firebase project or push server. Push is opt-in via
    // --dart-define values; never fall back to Mostro-owned infrastructure.
    if (!DefaultFirebaseOptions.isConfigured || !Config.pushConfigured) {
      logger.i(
          'Satonero push not configured (FIREBASE_* / PUSH_SERVER_URL); '
          'push disabled');
      return null;
    }

    final fcmService = FCMService(prefs);
    await fcmService.initialize();

    // Initialize Push Notification Service (for encrypted token registration)
    final pushService = PushNotificationService(fcmService: fcmService);
    await pushService.initialize();

    // Settings and token-refresh callbacks are wired once the ProviderContainer
    // exists, in _initializePushNotificationIntegration

    return _PushServices(fcmService: fcmService, pushService: pushService);
  } catch (e) {
    // Log error but don't crash app if FCM initialization fails
    logger.e('Failed to initialize Firebase Cloud Messaging', error: e);
    return null;
  }
}
