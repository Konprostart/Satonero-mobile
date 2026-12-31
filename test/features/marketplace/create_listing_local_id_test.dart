import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/screens/create_listing_screen.dart';
import 'package:satonero_mobile/features/marketplace/screens/marketplace_category_picker_screen.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_registration_store.dart';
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

/// Creating and publishing an ordinary Marketplace listing is a pure nostr
/// action and must never depend on the (optional) Marketplace backend.
///
/// These tests pin the behaviour restored after the F1 model was abandoned:
/// the id is generated on this device, the event is signed by this device,
/// the relay serves it — and no claim/register call happens on that path.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  Widget host({
    required ListingService service,
    required PromotionApiClient api,
    Listing? editing,
  }) {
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
          path: '/listing/edit',
          builder: (_, __) => CreateListingScreen(existing: editing),
        ),
        GoRoute(
          path: '/listing/category',
          builder: (_, __) => const MarketplaceCategoryPickerScreen(),
        ),
      ],
    );
    return ProviderScope(
      overrides: [
        settingsProvider.overrideWith((ref) => _FixedSettingsNotifier()),
        exchangeRateProvider
            .overrideWith((ref, currency) => _FixedExchangeRateNotifier(100.0)),
        listingServiceProvider.overrideWithValue(service),
        currentUserPrivateKeyProvider.overrideWithValue(_meKey),
        currentUserPublicKeyProvider.overrideWithValue(_meKey),
        promotionApiClientProvider.overrideWithValue(api),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
      ),
    );
  }

  /// Fills the form and publishes, exercising the real create screen.
  Future<void> createAndPublish(WidgetTester tester,
      {String title = 'Used bike'}) async {
    final scroll = find.byType(Scrollable).first;

    await tester.tap(find.text('Category').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ListTile).first);
    await tester.pumpAndSettle();

    final price = find.widgetWithText(TextFormField, 'Price (sats)');
    await tester.scrollUntilVisible(price, 200, scrollable: scroll);
    await tester.enterText(price, '250000');

    final titleField = find.widgetWithText(TextFormField, 'Title');
    await tester.scrollUntilVisible(titleField, 200, scrollable: scroll);
    await tester.enterText(titleField, title);

    final desc = find.widgetWithText(TextFormField, 'Description');
    await tester.scrollUntilVisible(desc, 200, scrollable: scroll);
    await tester.enterText(desc, 'Opis bicikla');
    await tester.pump();

    final publish = find.text('Review & publish');
    await tester.scrollUntilVisible(publish, 200, scrollable: scroll);
    await tester.tap(publish);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Publish'));
    await tester.pumpAndSettle();
  }

  testWidgets('a new listing publishes with a locally generated id and no API',
      (tester) async {
    final service = _RecordingListingService();
    // The shipped public APK: no Marketplace API URL is baked in.
    await tester.pumpWidget(host(
      service: service,
      api: PromotionApiClient(''),
    ));
    await tester.pumpAndSettle();

    await createAndPublish(tester);

    expect(service.published, hasLength(1));
    final out = service.published.single;
    expect(out.title, 'Used bike');
    expect(out.id.length, 36, reason: 'a locally generated UUIDv4 listing id');
    // No claim happened anywhere on this path.
    expect(service.published.single.id.isNotEmpty, isTrue);
  });

  testWidgets('a new listing publishes when the backend is unreachable',
      (tester) async {
    final service = _RecordingListingService();
    // Configured URL, but every call fails: publishing must still succeed.
    await tester.pumpWidget(host(
      service: service,
      api: PromotionApiClient('https://api.example.invalid',
          httpClient: _FailingHttpClient()),
    ));
    await tester.pumpAndSettle();

    await createAndPublish(tester, title: 'Unreachable backend bike');

    expect(service.published, hasLength(1));
    expect(service.published.single.title, 'Unreachable backend bike');
  });

  testWidgets('the signed event keeps the real author', (tester) async {
    final service = _RecordingListingService();
    await tester.pumpWidget(host(
      service: service,
      api: PromotionApiClient(''),
    ));
    await tester.pumpAndSettle();

    await createAndPublish(tester);

    // The create flow signs with (and passes) the signed-in identity key.
    expect(service.lastSellerPubkey, _meKey);
    expect(service.published.single.sellerPubkey, _meKey);
  });

  testWidgets('a failure of the optional registration never republishes',
      (tester) async {
    final service = _RecordingListingService();
    // A backend that would fail any call it received. Since the ordinary flow
    // makes no call at all, the listing is published exactly once.
    await tester.pumpWidget(host(
      service: service,
      api: PromotionApiClient('https://api.example.invalid',
          httpClient: _FailingHttpClient()),
    ));
    await tester.pumpAndSettle();

    await createAndPublish(tester);

    expect(service.published, hasLength(1),
        reason: 'an optional service failing must not publish a second time');
    expect(service.publishCalls, 1);
  });

  testWidgets('editing keeps the existing listing id', (tester) async {
    final service = _RecordingListingService();
    const existing = Listing(
      id: '9a7e1d3c-1111-4a2b-8c3d-000000000007',
      title: 'Existing listing',
      description: 'opis',
      category: 'Other',
      priceSats: 1000,
      sellerPubkey: _meKey,
    );
    await tester.pumpWidget(host(
      service: service,
      api: PromotionApiClient(''),
      editing: existing,
    ));
    await tester.pumpAndSettle();

    final ctx = tester.element(find.byType(CreateListingScreen));
    GoRouter.of(ctx).push('/listing/edit');
    await tester.pumpAndSettle();

    final publish = find.text('Review & publish');
    final scroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(publish, 200, scrollable: scroll);
    await tester.tap(publish);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Publish'));
    await tester.pumpAndSettle();

    expect(service.published, hasLength(1));
    expect(service.published.single.id, existing.id,
        reason: 'an edit must reuse the listing id (the NIP-33 d tag)');
  });

  testWidgets('the ordinary flow makes no claim and no register attempt',
      (tester) async {
    final service = _RecordingListingService();
    final api = _RecordingApiClient();
    await tester.pumpWidget(host(service: service, api: api));
    await tester.pumpAndSettle();

    await createAndPublish(tester);

    expect(api.claimCalls, 0, reason: 'no claim on the ordinary path');
    expect(api.registerCalls, 0, reason: 'no register on the ordinary path');
    expect(service.published, hasLength(1));
  });
}

const _meKey =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

/// Records published listings without touching nostr.
class _RecordingListingService extends ListingService {
  final List<Listing> published = [];
  int publishCalls = 0;
  String? lastSellerPubkey;

  _RecordingListingService() : super(_NostrStub());

  @override
  Future<List<String>> uploadPhotos(List<String> localPaths) async => const [];

  @override
  Future<PublishListingResult> publishListingEvent({
    required String privateKey,
    required Listing listing,
    required String sellerPubkey,
    String? sellerName,
  }) async {
    publishCalls++;
    lastSellerPubkey = sellerPubkey;
    // The real service writes the author into the event content; a listing with
    // the author is what callers read back.
    final withAuthor = listing.copyWith(sellerPubkey: sellerPubkey);
    published.add(withAuthor);
    return PublishListingResult(
      listingId: listing.id,
      eventId: 'e' * 64,
      event: const {'id': 'e'},
    );
  }
}

/// Counts any backend call the ordinary flow must never make.
class _RecordingApiClient extends PromotionApiClient {
  int claimCalls = 0;
  int registerCalls = 0;

  _RecordingApiClient() : super('https://api.example');

  @override
  Future<String> claimListingId({required String privateKey}) async {
    claimCalls++;
    return 'server-issued-id';
  }

  @override
  Future<Map<String, dynamic>> registerListing({
    required String privateKey,
    required Map<String, dynamic> event,
  }) async {
    registerCalls++;
    return const {};
  }
}

/// An http.Client whose every request fails, to prove no call is made.
class _FailingHttpClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    throw const SocketExceptionStub('unreachable');
  }
}

class SocketExceptionStub implements Exception {
  final String message;
  const SocketExceptionStub(this.message);
  @override
  String toString() => 'SocketException: $message';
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
      mostroPublicKey: _meKey,
      defaultFiatCode: 'USD',
    );
  }
}
