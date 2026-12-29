import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:app_links/app_links.dart';
import 'package:satonero_mobile/core/app_routes.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/shared/widgets/bitcoin_backdrop.dart';
import 'package:satonero_mobile/core/deep_link_handler.dart';
import 'package:satonero_mobile/core/deep_link_interceptor.dart';
import 'package:satonero_mobile/features/auth/providers/auth_notifier_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/features/auth/notifiers/auth_state.dart';
import 'package:satonero_mobile/services/lifecycle_manager.dart';
import 'package:satonero_mobile/features/notifications/services/background_notification_service.dart';
import 'package:satonero_mobile/shared/providers/app_init_provider.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/shared/notifiers/locale_notifier.dart';
import 'package:satonero_mobile/features/community/providers/community_selector_provider.dart';
import 'package:satonero_mobile/features/walkthrough/providers/first_run_provider.dart';
import 'package:satonero_mobile/features/restore/restore_overlay.dart';
import 'package:satonero_mobile/shared/widgets/nwc_notification_listener.dart';
import 'package:satonero_mobile/shared/widgets/test_environment_banner.dart';

class SatoneroApp extends ConsumerStatefulWidget {
  const SatoneroApp({super.key});

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  @override
  ConsumerState<SatoneroApp> createState() => _SatoneroAppState();
}

class _SatoneroAppState extends ConsumerState<SatoneroApp> {
  GoRouter? _router;
  bool _deepLinksInitialized = false;
  bool _notificationLaunchHandled = false;
  DeepLinkInterceptor? _deepLinkInterceptor;
  StreamSubscription<String>? _customUrlSubscription;

  @override
  void initState() {
    super.initState();
    ref.read(lifecycleManagerProvider);
    _initializeDeepLinkInterceptor();
    _processInitialDeepLink();
  }

  /// Initialize the deep link interceptor
  void _initializeDeepLinkInterceptor() {
    _deepLinkInterceptor = DeepLinkInterceptor();
    _deepLinkInterceptor!.initialize();

    // Listen for intercepted custom URLs
    _customUrlSubscription = _deepLinkInterceptor!.customUrlStream.listen(
      (url) async {
        debugPrint('Intercepted custom URL: $url');

        // Process the URL through our deep link handler
        if (_router != null) {
          try {
            final uri = Uri.parse(url);
            final deepLinkHandler = ref.read(deepLinkHandlerProvider);
            await deepLinkHandler.handleInitialDeepLink(uri, _router!);
          } catch (e) {
            debugPrint('Error handling intercepted URL: $e');
          }
        }
      },
      onError: (error) {
        debugPrint('Error in custom URL stream: $error');
      },
    );
  }

  /// Process initial deep link before router initialization
  Future<void> _processInitialDeepLink() async {
    try {
      final appLinks = AppLinks();
      final initialUri = await appLinks.getInitialLink();

      if (initialUri != null && initialUri.scheme == 'mostro') {
        // Store the initial mostro URL for later processing
        // and prevent it from being passed to GoRouter
        debugPrint('Initial mostro deep link detected: $initialUri');

        // Schedule the deep link processing after the router is ready
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _handleInitialMostroLink(initialUri);
        });
      }
    } catch (e) {
      debugPrint('Error processing initial deep link: $e');
    }
  }

  /// Handle initial mostro link after router is ready
  Future<void> _handleInitialMostroLink(Uri uri) async {
    try {
      // Wait for router to be ready
      await Future.delayed(const Duration(milliseconds: 100));

      if (_router != null) {
        final deepLinkHandler = ref.read(deepLinkHandlerProvider);
        await deepLinkHandler.handleInitialDeepLink(uri, _router!);
      }
    } catch (e) {
      debugPrint('Error handling initial mostro link: $e');
    }
  }

  @override
  void dispose() {
    _customUrlSubscription?.cancel();
    _deepLinkInterceptor?.dispose();
    // Deep link handler disposal is handled automatically by Riverpod
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final initAsyncValue = ref.watch(appInitializerProvider);

    return initAsyncValue.when(
      data: (_) {
        // Watch providers that affect routing
        ref.watch(firstRunProvider);
        // Refresh router when community selection state resolves
        ref.listen(communitySelectedProvider, (_, __) {
          _router?.refresh();
        });
        // Re-run the routing redirect when first-run state resolves. The router
        // can be built while it is still loading; without this a fresh install
        // could stay on the walkthrough and skip the language selection.
        ref.listen(firstRunProvider, (_, __) {
          _router?.refresh();
        });

        ref.listen<AuthState>(authNotifierProvider, (previous, state) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted) return;
            if (state is AuthAuthenticated ||
                state is AuthRegistrationSuccess) {
              context.go('/');
            } else if (state is AuthUnregistered ||
                state is AuthUnauthenticated) {
              context.go('/');
            }
          });
        });

        // Watch both system locale and the language override. Only the
        // language matters here; watching the whole Settings object rebuilt
        // MaterialApp.router on every relay sync write.
        final systemLocale = ref.watch(systemLocaleProvider);
        final selectedLanguage =
            ref.watch(settingsProvider.select((s) => s.selectedLanguage));
        final themePreference =
            ref.watch(settingsProvider.select((s) => s.themeMode));

        // Initialize router if not already done
        _router ??= createRouter(ref);

        // Initialize deep links after router is created
        if (!_deepLinksInitialized && _router != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            try {
              final deepLinkHandler = ref.read(deepLinkHandlerProvider);
              deepLinkHandler.initialize(_router!);

              _deepLinksInitialized = true;
            } catch (e, stackTrace) {
              // Log the error but don't set _deepLinksInitialized to true
              // This allows retries on subsequent builds
              debugPrint('Failed to initialize deep links: $e');
              debugPrint('Stack trace: $stackTrace');
            }
          });
        }

        // Check if app was launched from a notification tap (terminated state)
        if (!_notificationLaunchHandled && _router != null) {
          _notificationLaunchHandled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            final payload = await getNotificationLaunchOrderId();
            if (!mounted) return;
            if (payload != null && payload.isNotEmpty) {
              final route = resolveNotificationRoute(payload);
              debugPrint(
                  'App launched from notification tap, navigating to: $route');
              _router!.push(route);
            }
          });
        }

        // Bitcoin Mode is a third, fully separate ThemeData. Flutter only has
        // two theme slots (`theme` / `darkTheme`), so it rides `darkTheme`
        // while the app is forced into `ThemeMode.dark` — the choice is made
        // here, not by the platform brightness. Light and Dark keep using the
        // slots exactly as before.
        final isBitcoinMode = themePreference == ThemeModePreference.bitcoin;
        return MaterialApp.router(
          title: 'Satonero',
          theme: AppTheme.lightTheme,
          darkTheme: isBitcoinMode ? AppTheme.bitcoinTheme : AppTheme.darkTheme,
          themeMode: isBitcoinMode
              ? ThemeMode.dark
              : switch (themePreference) {
                  ThemeModePreference.light => ThemeMode.light,
                  ThemeModePreference.dark => ThemeMode.dark,
                  ThemeModePreference.system => ThemeMode.system,
                  // Handled above; a theme preference that is not a valid
                  // ThemeMode falls back to the platform default.
                  ThemeModePreference.bitcoin => ThemeMode.system,
                },
          routerConfig: _router!,
          builder: (context, child) {
            return NwcNotificationListener(
              child: TestEnvironmentBanner(
                child: Stack(
                  children: [
                    // Bitcoin Mode paints its OLED artwork behind every
                    // screen (the scaffold is transparent for that theme).
                    if (isBitcoinMode)
                      const Positioned.fill(child: BitcoinBackdrop()),
                    if (child != null) child,
                    const RestoreOverlay(),
                  ],
                ),
              ),
            );
          },
          // Use language override from settings if available, otherwise let callback handle detection
          locale: selectedLanguage != null
              ? localeFromCode(selectedLanguage)
              : systemLocale,
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: S.supportedLocales,
          localeResolutionCallback: (locale, supportedLocales) {
            // Use the current system locale from our provider
            final deviceLocale = locale ?? systemLocale;

            // A supported locale with a script (e.g. sr-Latn) only wins when
            // the device asks for that same script, so sr-Cyrl is not forced
            // into the Latin translation.
            for (final supportedLocale in supportedLocales) {
              if (supportedLocale.languageCode != deviceLocale.languageCode) {
                continue;
              }
              if (supportedLocale.scriptCode == null ||
                  supportedLocale.scriptCode == deviceLocale.scriptCode) {
                return supportedLocale;
              }
            }

            // Unsupported device language: fall back to English.
            return const Locale('en');
          },
        );
      },
      loading: () => MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        home: Scaffold(
          backgroundColor: AppTheme.colors(context).cardBackground,
          body: const Center(child: CircularProgressIndicator()),
        ),
      ),
      error: (err, stack) => MaterialApp(
        home: Scaffold(
          body: Center(child: Text('Initialization Error: $err')),
        ),
      ),
    );
  }
}

/// Builds a [Locale] from a stored language code such as `en`, `pt` or a
/// script variant like `sr_Latn` (language_Script).
Locale localeFromCode(String code) {
  final parts = code.split('_');
  if (parts.length >= 2 && parts[1].isNotEmpty) {
    return Locale.fromSubtags(
      languageCode: parts[0],
      scriptCode: parts[1],
    );
  }
  return Locale(parts[0]);
}
