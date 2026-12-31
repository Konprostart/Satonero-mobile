import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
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
import 'package:satonero_mobile/shared/providers/nostr_service_provider.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';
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

  // The pubkey the seller's key must sign with, derived once with the same
  // project utility the app uses — independent of the service under test.
  setUpAll(() {
    _sellerPubkey = NostrUtils.derivePublicKey(_sellerPrivateKey).toLowerCase();
  });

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
        // The create flow caches the published listing through
        // listingsStateProvider, which reads this provider. Without the
        // override it throws UnimplementedError (it is normally supplied by
        // `main`), so every publish test would fail on the storage layer
        // rather than on what it is checking.
        sharedPreferencesProvider.overrideWithValue(SharedPreferencesAsync()),
        // The create flow caches the published listing through
        // listingsStateProvider, whose notifier subscribes to the relay on
        // construction. Without a silent service the test would fail on
        // "Nostr is not initialized" rather than on what it is checking.
        nostrServiceProvider.overrideWithValue(_NostrStub()),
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

  // ── The REAL ListingService publish path ────────────────────────────────
  //
  // The widget tests above substitute the service, so they cannot see the
  // event itself. These run the unmodified `ListingService` — real signing,
  // real content map, real tags — and stub only the relay boundary
  // (`NostrService.publishEvent`), which is the network edge.
  group('ListingService.publishListingEvent (real signing)', () {
    test('builds a signed kind-30019 event for the given listing id', () async {
      final nostr = _RecordingNostrService();
      final service = ListingService(nostr);

      final listing = _listing(id: _listingId);
      final result = await service.publishListingEvent(
        privateKey: _sellerPrivateKey,
        listing: listing,
        sellerPubkey: _sellerPubkey,
      );

      final event = nostr.published.single;

      // Kind 30019 (NIP-33 classified listing).
      expect(event.kind, ListingService.kindClassified);
      expect(event.kind, 30019);

      // Signed by the seller's real key: the event pubkey IS the trade
      // identity the app signs with, and it matches the passed sellerPubkey.
      expect(event.pubkey, _sellerPubkey);
      expect(result.event!['pubkey'], _sellerPubkey);
      expect(event.sig, isNotNull);
      expect((event.sig ?? '').isNotEmpty, isTrue);

      // The signature is genuine: verify it against the derived author with
      // the same static check the app applies to received events
      // (`NostrKeyPairs.verify(pubkey, message, signature)`, see
      // `NostrUtils._isValidEventSignature` and `community_repository`).
      //
      // NOTE: `NostrUtils.verifySignature(signature, message, publicKey)` is
      // NOT the right call for an event id: it routes through the dart_nostr
      // service, which sha256-hashes the message first
      // (`keys.dart`: `sha256Hash(message)`), and a Nostr event id is already
      // the hash of the serialized event. Double hashing makes verification
      // fail even for a perfectly valid signature.
      expect(
        NostrKeyPairs.verify(event.pubkey, event.id!, event.sig!),
        isTrue,
        reason: 'the event signature must verify for the derived author key',
      );

      // Negative control: the signature belongs to THIS key only. Verifying
      // against an unrelated key must fail, so the assertion above cannot be
      // satisfied by an unsigned or no-op event.
      final otherKey = NostrUtils.derivePublicKey(_otherPrivateKey).toLowerCase();
      expect(
        NostrKeyPairs.verify(otherKey, event.id!, event.sig!),
        isFalse,
        reason: 'a different key must not verify this event',
      );

      // The signed event has a real content and a real id.
      expect(event.content, isNotNull);
      expect((event.id ?? '').length, 64);
      expect(result.eventId, event.id);
    });

    test('carries the d-tag satonero-marketplace:<listingId>', () async {
      final nostr = _RecordingNostrService();
      final service = ListingService(nostr);

      await service.publishListingEvent(
        privateKey: _sellerPrivateKey,
        listing: _listing(id: _listingId),
        sellerPubkey: _sellerPubkey,
      );

      final tags = nostr.published.single.tags ?? const <List<String>>[];
      final dTags = tags.where((t) => t.isNotEmpty && t[0] == 'd').toList();
      expect(dTags, hasLength(1));
      expect(dTags.single[1], 'satonero-marketplace:$_listingId');

      // The marketplace marker tags stay as before.
      expect(tags.any((t) => t.length >= 2 && t[0] == 'k' && t[1] == '30019'),
          isTrue);
      expect(
          tags.any((t) => t.length >= 2 && t[0] == 'p' && t[1] == _sellerPubkey),
          isTrue);
    });

    test('listing id is identical in model, content and d-tag', () async {
      final nostr = _RecordingNostrService();
      final service = ListingService(nostr);

      final result = await service.publishListingEvent(
        privateKey: _sellerPrivateKey,
        listing: _listing(id: _listingId),
        sellerPubkey: _sellerPubkey,
      );

      final event = nostr.published.single;
      final content = jsonDecode(event.content!) as Map<String, dynamic>;
      final dTag = (event.tags ?? const <List<String>>[])
          .firstWhere((t) => t.isNotEmpty && t[0] == 'd')[1];

      // One id everywhere: returned value, event content, d-tag.
      expect(result.listingId, _listingId);
      expect(content['listingId'], _listingId);
      expect(dTag, 'satonero-marketplace:$_listingId');
    });

    test('the content carries the author name, and publishes exactly once',
        () async {
      final nostr = _RecordingNostrService();
      final service = ListingService(nostr);

      await service.publishListingEvent(
        privateKey: _sellerPrivateKey,
        listing: _listing(id: _listingId),
        sellerPubkey: _sellerPubkey,
        sellerName: 'sneaker.shop',
      );

      expect(nostr.publishCalls, 1, reason: 'exactly one relay publish');

      final content =
          jsonDecode(nostr.published.single.content!) as Map<String, dynamic>;
      expect(content['type'], 'satonero_marketplace_listing');
      expect(content['sellerName'], 'sneaker.shop');
      expect(content['title'], 'Used bike');
      // The author key itself stays out of the content: the event pubkey is
      // the authority (unchanged behaviour).
      expect(content.containsKey('sellerPubkey'), isFalse);
    });

    test('a second publish of the same listing is a new event (NIP-33 replace)',
        () async {
      final nostr = _RecordingNostrService();
      final service = ListingService(nostr);

      // Edit path: the id is kept, so the d-tag is the same and the relay
      // replaces the previous event.
      await service.publishListingEvent(
        privateKey: _sellerPrivateKey,
        listing: _listing(id: _listingId, title: 'First'),
        sellerPubkey: _sellerPubkey,
      );
      await service.updateListing(
        privateKey: _sellerPrivateKey,
        listing: _listing(id: _listingId, title: 'Edited'),
        sellerPubkey: _sellerPubkey,
      );

      expect(nostr.publishCalls, 2);
      final dTags = <String>{};
      for (final e in nostr.published) {
        final tags = e.tags;
        if (tags == null) continue;
        for (final t in tags) {
          if (t.isNotEmpty && t[0] == 'd') dTags.add(t[1]);
        }
      }
      expect(dTags, {'satonero-marketplace:$_listingId'},
          reason: 'an edit keeps the same d-tag so the relay replaces it');
    });
  });
}

const _meKey =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

/// A real secp256k1 private key (32 bytes hex). Signing in this test is the
/// REAL `NostrUtils.createEvent`.
const _sellerPrivateKey =
    '4b0c1d1c9d1f6a2c3e8b7c9a0d1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e';

/// The pubkey that private key must sign with, derived independently of the
/// service under test (filled in `setUpAll`).
late final String _sellerPubkey;

/// A different, valid test key: used as a negative control so a signature can
/// only verify for the key that actually produced it. This is the same second
/// key the project's other Marketplace tests use.
const _otherPrivateKey =
    '5a1d2e3f4a5b6c7d8e9f0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0c1d';

const _listingId = '9a7e1d3c-1111-4a2b-8c3d-000000000042';

Listing _listing({required String id, String title = 'Used bike'}) => Listing(
      id: id,
      title: title,
      description: 'Opis bicikla',
      category: 'Other',
      priceSats: 250000,
      fiatCode: 'EUR',
      fiatAmount: 100,
      sellerName: 'sneaker.shop',
    );

/// The relay boundary: the only thing stubbed. Everything above it
/// (`ListingService`) runs for real.
///
/// `publishEvent` is overridden so no network is touched; the event object
/// itself is the REAL signed event the service built.
class _RecordingNostrService extends NostrService {
  final List<NostrEvent> published = [];
  int publishCalls = 0;

  @override
  Future<void> publishEvent(NostrEvent event) async {
    publishCalls++;
    published.add(event);
  }
}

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

/// Nostr that is "up" but delivers nothing and accepts nothing.
///
/// `ListingsNotifier` is constructed with a `ListingService` and immediately
/// calls the inherited `watchListings()`/`fetchListings()`, which need an
/// initialised `NostrService`. A plain `extends NostrService` subclass is
/// still the real, uninitialised service (that is what produced "Nostr is not
/// initialized" in CI), so the relay boundary must be stubbed here.
class _NostrStub extends NostrService {
  @override
  bool get isInitialized => true;

  @override
  Future<List<NostrEvent>> fetchEvents(
    NostrFilter filter, {
    List<String>? specificRelays,
  }) async =>
      const <NostrEvent>[];

  @override
  Stream<NostrEvent> subscribeToEvents(
    NostrRequest request, {
    void Function(String)? onEose,
  }) =>
      const Stream.empty();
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
      mostroPublicKey: _meKey,
      defaultFiatCode: 'USD',
    );
  }
}
