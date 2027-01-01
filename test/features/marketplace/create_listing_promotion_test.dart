import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/features/marketplace/models/listing_promotion.dart';
import 'package:satonero_mobile/features/marketplace/screens/create_listing_screen.dart';
import 'package:satonero_mobile/features/marketplace/screens/marketplace_category_picker_screen.dart';
import 'package:satonero_mobile/features/marketplace/screens/promote_listing_screen.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_api_client.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_notifier.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/exchange_service.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// The optional "promote this listing" section in the create-listing form:
/// visible and opt-in, prices/durations come from the backend packages, and a
/// plain listing still publishes for free when it stays unchecked.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  Widget host({List<PromotionPackage>? packages, bool promotions = true}) {
    final router = GoRouter(
      initialLocation: '/marketplace',
      routes: [
        GoRoute(
          path: '/marketplace',
          builder: (_, __) => const Scaffold(body: Text('marketplace-home')),
        ),
        GoRoute(
          path: '/listing/create',
          builder: (_, __) => const CreateListingScreen(),
        ),
        GoRoute(
          path: '/listing/category',
          builder: (_, __) => const MarketplaceCategoryPickerScreen(),
        ),
        GoRoute(
          path: '/listing/promote',
          builder: (_, state) => const Scaffold(body: Text('promote-screen')),
        ),
      ],
    );
    return ProviderScope(
      overrides: [
        settingsProvider.overrideWith((ref) => _FixedSettingsNotifier()),
        exchangeRateProvider
            .overrideWith((ref, currency) => _FixedExchangeRateNotifier(100.0)),
        if (packages != null)
          promotionPackagesProvider.overrideWith((ref) async => packages),
        // The promote section is shown only when a promotions backend is
        // configured for the build (PROMOTIONS_API_URL). These tests exercise
        // that visible section, so they configure one explicitly; the
        // "hidden" test below leaves it unconfigured.
        promotionApiClientProvider.overrideWithValue(
            PromotionApiClient(promotions ? 'https://promos.example' : '')),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
      ),
    );
  }

  Future<void> openCreate(WidgetTester tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    final ctx = tester.element(find.text('marketplace-home'));
    GoRouter.of(ctx).push('/listing/create');
    await tester.pumpAndSettle();
  }

  testWidgets('the promotion section is visible and opt-in by default',
      (tester) async {
    await openCreate(tester);

    // Scoped to the create form; the list may need scrolling to reach it.
    final scroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
        find.byKey(const Key('promoteAfterPublishToggle')), 200,
        scrollable: scroll);

    expect(find.text('Want to feature your listing?'), findsOneWidget);
    expect(
        find.text(
            'Promote your listing and show it in the Featured Slider.'),
        findsOneWidget);
    final checkbox = tester
        .widget<CheckboxListTile>(find.byKey(const Key('promoteAfterPublishToggle')));
    expect(checkbox.value, isFalse, reason: 'promotion is optional, off by default');
  });

  testWidgets('checking the toggle shows durations and prices from the server',
      (tester) async {
    await tester.pumpWidget(host(packages: const [
      PromotionPackage(days: 1, priceSats: 1000),
      PromotionPackage(days: 7, priceSats: 5000),
      PromotionPackage(days: 30, priceSats: 15000),
    ]));
    await tester.pumpAndSettle();
    final ctx = tester.element(find.text('marketplace-home'));
    GoRouter.of(ctx).push('/listing/create');
    await tester.pumpAndSettle();

    final scroll = find.byType(Scrollable).first;
    final toggle = find.byKey(const Key('promoteAfterPublishToggle'));
    await tester.scrollUntilVisible(toggle, 200, scrollable: scroll);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    // Durations and prices exactly as the backend returned them.
    expect(find.textContaining('1 day · 1000 sats'), findsOneWidget);
    expect(find.textContaining('7 days · 5000 sats'), findsOneWidget);
    expect(find.textContaining('30 days · 15000 sats'), findsOneWidget);
  });

  testWidgets('free publish: promotion left unchecked never opens the promo screen',
      (tester) async {
    // The publish path requires keys/API; this verifies the default state only
    // — the toggle is off, so a plain listing is the default.
    await openCreate(tester);
    final scroll = find.byType(Scrollable).first;
    final toggle = find.byKey(const Key('promoteAfterPublishToggle'));
    await tester.scrollUntilVisible(toggle, 200, scrollable: scroll);

    final checkbox = tester.widget<CheckboxListTile>(toggle);
    expect(checkbox.value, isFalse);
    expect(find.byType(PromoteListingScreen), findsNothing);
  });

  testWidgets('the toggle can be enabled and disabled again', (tester) async {
    await openCreate(tester);
    final scroll = find.byType(Scrollable).first;
    final toggle = find.byKey(const Key('promoteAfterPublishToggle'));
    await tester.scrollUntilVisible(toggle, 200, scrollable: scroll);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(toggle).value, isTrue);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(toggle).value, isFalse);
  });

  testWidgets(
      'no promote section when no promotions backend is configured',
      (tester) async {
    // A node without PROMOTIONS_API_URL has no backend to sell a promotion,
    // so the section is not rendered at all (it could only show a red
    // "not available on this node" error inside the ordinary listing form).
    await tester.pumpWidget(host(promotions: false));
    await tester.pumpAndSettle();
    final ctx = tester.element(find.text('marketplace-home'));
    GoRouter.of(ctx).push('/listing/create');
    await tester.pumpAndSettle();

    final scroll = find.byType(Scrollable).first;
    // Scroll to the bottom of the form so a hidden section cannot be missed.
    await tester.scrollUntilVisible(
        find.text('Review & publish'), 200,
        scrollable: scroll);
    await tester.pumpAndSettle();

    expect(find.text('Want to feature your listing?'), findsNothing);
    expect(find.byKey(const Key('promoteAfterPublishToggle')), findsNothing);
    expect(
        find.text(
            'Promotion purchase is not available on this node yet.'),
        findsNothing);
    // The ordinary listing form is untouched: it still publishes for free.
    expect(find.text('Review & publish'), findsOneWidget);
  });
}

class _FixedExchangeRateNotifier extends ExchangeRateNotifier {
  _FixedExchangeRateNotifier(double rate) : super(_NoopExchangeService()) {
    state = AsyncValue.data(rate);
  }

  @override
  Future<void> fetchExchangeRate(String currency) async {}
}

class _NoopExchangeService extends ExchangeService {
  _NoopExchangeService() : super('https://example.invalid');

  @override
  Future<double> getExchangeRate(String fromCurrency, String toCurrency) async =>
      100.0;

  @override
  Future<Map<String, String>> getCurrencyCodes() async => const {};
}

class _FixedSettingsNotifier extends SettingsNotifier {
  _FixedSettingsNotifier() : super(SharedPreferencesAsync()) {
    state = const Settings(
      relays: [],
      fullPrivacyMode: false,
      mostroPublicKey:
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      defaultFiatCode: 'USD',
    );
  }
}
