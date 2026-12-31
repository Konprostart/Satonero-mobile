import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/screens/create_listing_screen.dart';
import 'package:satonero_mobile/features/marketplace/screens/marketplace_category_picker_screen.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_api_client.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_notifier.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/exchange_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Creating a listing must NOT depend on the Marketplace backend.
///
/// Publishing an ad is a pure nostr action: this device generates the listing
/// id (pre-F1 behaviour), signs the kind-30019 event and the relay serves it.
/// With PROMOTIONS_API_URL unset (the shipped public APK), a new listing must
/// still publish.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('a new listing publishes with a locally generated id and no API',
      (tester) async {
    final published = <Listing>[];
    final service = _RecordingListingService(published);

    final router = GoRouter(
      initialLocation: '/listing/create',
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
      ],
    );

    await tester.pumpWidget(ProviderScope(
      overrides: [
        settingsProvider.overrideWith((ref) => _FixedSettingsNotifier()),
        exchangeRateProvider
            .overrideWith((ref, currency) => _FixedExchangeRateNotifier(100.0)),
        listingServiceProvider.overrideWithValue(service),
        currentUserPrivateKeyProvider.overrideWithValue('aa' * 32),
        currentUserPublicKeyProvider.overrideWithValue('aa' * 32),
        // The shipped public APK: no Marketplace API URL is baked in.
        promotionApiClientProvider.overrideWithValue(PromotionApiClient('')),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
      ),
    ));
    await tester.pumpAndSettle();

    // Fill the required fields.
    final scroll = find.byType(Scrollable).first;

    // Category: open the picker and choose the first entry.
    await tester.tap(find.text('Category').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ListTile).first);
    await tester.pumpAndSettle();

    final priceField = find.widgetWithText(TextFormField, 'Price (sats)');
    await tester.scrollUntilVisible(priceField, 200, scrollable: scroll);
    await tester.enterText(priceField, '250000');

    final titleField = find.widgetWithText(TextFormField, 'Title');
    await tester.scrollUntilVisible(titleField, 200, scrollable: scroll);
    await tester.enterText(titleField, 'Used bike');

    final descField = find.widgetWithText(TextFormField, 'Description');
    await tester.scrollUntilVisible(descField, 200, scrollable: scroll);
    await tester.enterText(descField, 'Opis bicikla');
    await tester.pump();

    // Review & publish -> confirm in the bottom sheet.
    final publish = find.text('Review & publish');
    await tester.scrollUntilVisible(publish, 200, scrollable: scroll);
    await tester.tap(publish);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Publish'));
    await tester.pumpAndSettle();

    // The listing was published without any Marketplace server call.
    expect(published, hasLength(1));
    expect(published.first.title, 'Used bike');
    expect(published.first.id.isNotEmpty, isTrue);
    expect(published.first.id.length, 36,
        reason: 'a locally generated UUIDv4 listing id');
    expect(service.uploadedPhotoCalls, 0);
  });
}

/// Records what the create flow published, without touching nostr.
class _RecordingListingService extends ListingService {
  final List<Listing> published;
  int uploadedPhotoCalls = 0;

  _RecordingListingService(this.published) : super(_NostrStub());

  @override
  Future<List<String>> uploadPhotos(List<String> localPaths) async {
    uploadedPhotoCalls++;
    return const [];
  }

  @override
  Future<PublishListingResult> publishListingEvent({
    required String privateKey,
    required Listing listing,
    required String sellerPubkey,
    String? sellerName,
  }) async {
    published.add(listing);
    return PublishListingResult(
      listingId: listing.id,
      eventId: 'e' * 64,
      event: const {'id': 'e'},
    );
  }
}

class _NostrStub extends NostrService {}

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
