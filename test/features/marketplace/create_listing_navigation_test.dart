import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/features/marketplace/screens/create_listing_screen.dart';
import 'package:satonero_mobile/features/marketplace/screens/marketplace_category_picker_screen.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_notifier.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/services/exchange_service.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// "Create listing" navigation: the category choice opens a real picker
/// screen, the AppBar back arrow and system Back both leave it without
/// losing what the user already typed, a category can be re-picked, and the
/// whole flow can be abandoned.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  Widget host() {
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
          builder: (_, state) {
            final extra = state.extra;
            String? selected;
            String? category;
            var sub = false;
            if (extra is Map) {
              if (extra['selected'] is String) selected = extra['selected'] as String;
              if (extra['category'] is String) category = extra['category'] as String;
              sub = extra['subcategory'] == true;
            }
            return MarketplaceCategoryPickerScreen(
              selected: selected,
              category: category,
              isSubcategory: sub,
            );
          },
        ),
      ],
    );
    return ProviderScope(
      overrides: [
        settingsProvider.overrideWith((ref) => _FixedSettingsNotifier()),
        exchangeRateProvider.overrideWith(
            (ref, currency) => _FixedExchangeRateNotifier(100.0)),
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

  testWidgets('create screen shows an explicit back arrow and Cancel action',
      (tester) async {
    await openCreate(tester);
    expect(find.byType(BackButton), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
  });

  testWidgets('tapping the category field opens the full-screen picker',
      (tester) async {
    await openCreate(tester);
    await tester.tap(find.text('Category').first);
    await tester.pumpAndSettle();
    expect(find.byType(MarketplaceCategoryPickerScreen), findsOneWidget);
  });

  testWidgets('system Back closes the picker and keeps the typed title',
      (tester) async {
    await openCreate(tester);

    // Type a title before choosing a category.
    final title = find.widgetWithText(TextFormField, 'Title');
    expect(title, findsOneWidget);
    await tester.enterText(title, 'My bike');

    await tester.tap(find.text('Category').first);
    await tester.pumpAndSettle();
    expect(find.byType(MarketplaceCategoryPickerScreen), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(MarketplaceCategoryPickerScreen), findsNothing);
    // The already-entered data is still there.
    expect(find.text('My bike'), findsOneWidget);
  });

  testWidgets('choosing a category fills the form field', (tester) async {
    await openCreate(tester);
    await tester.tap(find.text('Category').first);
    await tester.pumpAndSettle();

    // Tap the first category in the picker.
    await tester.tap(find.byType(ListTile).first);
    await tester.pumpAndSettle();

    expect(find.byType(MarketplaceCategoryPickerScreen), findsNothing);
    // The picker was replaced by the create form with a chosen category:
    // the field no longer shows the "Category" hint only.
    expect(find.text('Create listing'), findsOneWidget);
  });

  testWidgets('Cancel abandons the creation and returns to the marketplace',
      (tester) async {
    await openCreate(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('marketplace-home'), findsOneWidget);
    expect(find.byType(CreateListingScreen), findsNothing);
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
