import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/core/config/communities.dart';
import 'package:satonero_mobile/data/models/enums/storage_keys.dart';
import 'package:satonero_mobile/data/repositories/open_orders_repository.dart';
import 'package:satonero_mobile/features/community/community.dart';
import 'package:satonero_mobile/features/community/providers/community_selector_provider.dart';
import 'package:satonero_mobile/features/community/screens/community_selector_screen.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_notifier.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../mocks.mocks.dart';

/// A test-only community. It is not a Mostro daemon and never appears in
/// the production community list.
const _communityPubkey =
    '4444444444444444444444444444444444444444444444444444444444444444';

/// The upstream Mostro daemon that Skip used to select implicitly.
const _upstreamPubkey =
    '82fa8cb978b43c79b2156585bac2c011176a21d2aead6d9f7c575c005be88390';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('fresh install defaults', () {
    test('the Satonero public node and its primary relay are the default',
        () async {
      expect(Config.mostroPubKey, Config.defaultMostroPubKey);
      expect(Config.mostroPubKey, satoneroNodePubkey);
      expect(Config.mostroPubKey, isNot(_upstreamPubkey));
      expect(Config.primaryRelay, 'wss://relay.damus.io');
      expect(Config.bootstrapRelays, [
        'wss://relay.damus.io',
        'wss://nos.lol',
      ]);

      final notifier = SettingsNotifier(SharedPreferencesAsync());
      await notifier.init();

      expect(notifier.state.mostroPublicKey, satoneroNodePubkey);
      expect(notifier.state.mostroPublicKey, isNot(_upstreamPubkey));
      expect(notifier.state.relays, [Config.primaryRelay]);
    });

    test('the upstream Mostro daemon stays a separate, labelled community',
        () {
      final mostro = trustedCommunities
          .firstWhere((c) => c.pubkey == _upstreamPubkey);
      expect(mostro.region.toLowerCase(), contains('mostro'));
      // The Satonero entry is its own distinct entry, listed first.
      expect(trustedCommunities.first.pubkey, satoneroNodePubkey);
      expect(trustedCommunities.first.region, 'Satonero');
    });
  });

  group('order subscription', () {
    late MockNostrService nostr;

    setUp(() {
      nostr = MockNostrService();
      when(nostr.isInitialized).thenReturn(true);
      when(nostr.relayGenerationStream)
          .thenAnswer((_) => const Stream<int>.empty());
      when(nostr.subscribeToEvents(any, onEose: anyNamed('onEose')))
          .thenAnswer((_) => const Stream<NostrEvent>.empty());
    });

    test('issues no REQ while no daemon is selected', () {
      OpenOrdersRepository(
        nostr,
        Settings(relays: const [], fullPrivacyMode: false, mostroPublicKey: ''),
      );

      verifyNever(nostr.subscribeToEvents(any, onEose: anyNamed('onEose')));
    });

    test('issues a REQ once an explicit daemon is configured', () {
      // Positive control: proves the verifyNever above can actually fail.
      OpenOrdersRepository(
        nostr,
        Settings(
          relays: const [],
          fullPrivacyMode: false,
          mostroPublicKey: _communityPubkey,
        ),
      );

      verify(nostr.subscribeToEvents(any, onEose: anyNamed('onEose')))
          .called(1);
    });
  });

  group('community selector', () {
    late ProviderContainer container;

    /// Reads the persisted "community selected" flag through real async I/O,
    /// so the assertion does not depend on the provider's init timing.
    Future<bool?> persistedCommunitySelected(WidgetTester tester) =>
        tester.runAsync<bool?>(() => SharedPreferencesAsync()
            .getBool(SharedPreferencesKeys.communitySelected.value));

    Future<void> pumpSelector(WidgetTester tester) async {
      container = ProviderContainer(overrides: [
        sharedPreferencesProvider
            .overrideWithValue(SharedPreferencesAsync()),
        communityListProvider.overrideWith((ref) async => [
              Community(
                pubkey: _communityPubkey,
                region: 'Argentina',
                name: 'Test AR',
                hasTradeInfo: true,
              ),
            ]),
      ]);
      final router = GoRouter(
        initialLocation: '/community_selector',
        routes: [
          GoRoute(
            path: '/community_selector',
            builder: (_, __) => const CommunitySelectorScreen(),
          ),
          GoRoute(
            path: '/',
            builder: (_, __) => const Scaffold(body: Text('HOME')),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: router,
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Accept the disclaimer shown on the first frame.
      final ctx = tester.element(find.byType(CommunitySelectorScreen));
      await tester.tap(find.text(S.of(ctx)!.communityDisclaimerAccept));
      await tester.pumpAndSettle();
    }

    testWidgets('Skip selects the Satonero node, never the upstream Mostro daemon',
        (tester) async {
      await pumpSelector(tester);
      final ctx = tester.element(find.byType(CommunitySelectorScreen));

      await tester.tap(find.text(S.of(ctx)!.skipForNow));
      await tester.pumpAndSettle();
      await tester.tap(find.text(S.of(ctx)!.communityDisclaimerAccept));
      await tester.pumpAndSettle();

      expect(container.read(settingsProvider).mostroPublicKey,
          satoneroNodePubkey);
      expect(container.read(settingsProvider).mostroPublicKey,
          isNot(_upstreamPubkey));
      expect(await persistedCommunitySelected(tester), isTrue);
      expect(find.text('HOME'), findsOneWidget);
    });

    testWidgets('cancelling the Skip confirmation keeps the user on selector',
        (tester) async {
      await pumpSelector(tester);
      final ctx = tester.element(find.byType(CommunitySelectorScreen));

      await tester.tap(find.text(S.of(ctx)!.skipForNow));
      await tester.pumpAndSettle();
      await tester.tap(find.text(S.of(ctx)!.cancel));
      await tester.pumpAndSettle();

      expect(find.byType(CommunitySelectorScreen), findsOneWidget);
      expect(container.read(settingsProvider).mostroPublicKey,
          satoneroNodePubkey);
      expect(await persistedCommunitySelected(tester), isNot(true));
    });

    testWidgets('explicit community selection still connects to that daemon',
        (tester) async {
      await pumpSelector(tester);
      final ctx = tester.element(find.byType(CommunitySelectorScreen));

      await tester.tap(find.text('Test AR'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(S.of(ctx)!.done));
      await tester.pumpAndSettle();

      expect(container.read(settingsProvider).mostroPublicKey,
          _communityPubkey);
      expect(await persistedCommunitySelected(tester), isTrue);
      expect(find.text('HOME'), findsOneWidget);
    });
  });
}
