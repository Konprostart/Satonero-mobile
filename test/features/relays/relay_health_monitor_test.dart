import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/features/relays/relay_health_monitor.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_notifier.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/features/subscriptions/subscription_manager_provider.dart';
import 'package:satonero_mobile/shared/providers/nostr_service_provider.dart';

import '../../mocks.mocks.dart';

/// Settings notifier with a fixed Mostro pubkey and operating relay list.
class _FixedSettingsNotifier extends SettingsNotifier {
  _FixedSettingsNotifier({
    String pubkey = 'test',
    List<String> relays = const [],
  }) : super(MockSharedPreferencesAsync()) {
    state = Settings(
      relays: relays,
      fullPrivacyMode: false,
      mostroPublicKey: pubkey,
    );
  }
}

void main() {
  late MockNostrService nostrService;
  late MockSubscriptionManagerSpy subscriptionManager;

  setUp(() {
    nostrService = MockNostrService();
    subscriptionManager = MockSubscriptionManagerSpy();
    when(nostrService.ensureBootstrapConnectivity()).thenAnswer((_) async {});
    when(nostrService.isInitialized).thenReturn(true);
    when(nostrService.connectedRelays).thenReturn(<String>{});
  });

  ProviderContainer buildContainer({
    String pubkey = 'test',
    List<String> relays = const [],
  }) {
    final container = ProviderContainer(overrides: [
      nostrServiceProvider.overrideWithValue(nostrService),
      subscriptionManagerProvider.overrideWithValue(subscriptionManager),
      settingsProvider.overrideWith(
          (ref) => _FixedSettingsNotifier(pubkey: pubkey, relays: relays)),
    ]);
    addTearDown(container.dispose);
    return container;
  }

  group('RelayHealthMonitor', () {
    test('engages bootstrap and re-subscribes when no operating relay is alive',
        () async {
      // Operating relay configured but not connected.
      when(nostrService.connectedRelays).thenReturn(<String>{});

      final monitor = buildContainer(relays: ['wss://discovered.example.com'])
          .read(relayHealthMonitorProvider);
      await monitor.checkNow();

      verify(nostrService.ensureBootstrapConnectivity()).called(1);
      verify(subscriptionManager.subscribeAll()).called(1);
      verify(subscriptionManager.subscribeToMostroRelayList('test')).called(1);
    });

    test('holds an exponential backoff while the outage persists', () async {
      when(nostrService.connectedRelays).thenReturn(<String>{});
      final monitor = buildContainer(relays: ['wss://discovered.example.com'])
          .read(relayHealthMonitorProvider);
      const t0 = Duration.zero;

      await monitor.checkNow(elapsed: t0);
      verify(subscriptionManager.subscribeAll()).called(1);
      clearInteractions(subscriptionManager);
      clearInteractions(nostrService);
      when(nostrService.isInitialized).thenReturn(true);
      when(nostrService.connectedRelays).thenReturn(<String>{});
      when(nostrService.ensureBootstrapConnectivity())
          .thenAnswer((_) async {});

      // Next periodic tick, still down: within the backoff window, no re-run.
      await monitor.checkNow(elapsed: t0 + const Duration(seconds: 1));
      verifyNever(subscriptionManager.subscribeAll());

      // After the first backoff interval elapses, it retries once...
      await monitor.checkNow(
          elapsed: t0 +
              RelayHealthMonitor.initialBackoff +
              const Duration(seconds: 1));
      verify(subscriptionManager.subscribeAll()).called(1);
      clearInteractions(subscriptionManager);
      clearInteractions(nostrService);
      when(nostrService.isInitialized).thenReturn(true);
      when(nostrService.connectedRelays).thenReturn(<String>{});
      when(nostrService.ensureBootstrapConnectivity())
          .thenAnswer((_) async {});

      // ...and the second window is wider than the first.
      await monitor.checkNow(
          elapsed: t0 +
              RelayHealthMonitor.initialBackoff * 2 +
              const Duration(seconds: 2));
      verifyNever(subscriptionManager.subscribeAll());
    });

    test('a healthy check resets the backoff', () async {
      when(nostrService.connectedRelays).thenReturn(<String>{});
      final monitor = buildContainer(relays: ['wss://discovered.example.com'])
          .read(relayHealthMonitorProvider);
      const t0 = Duration.zero;
      await monitor.checkNow(elapsed: t0);
      clearInteractions(subscriptionManager);
      clearInteractions(nostrService);
      when(nostrService.isInitialized).thenReturn(true);
      when(nostrService.ensureBootstrapConnectivity())
          .thenAnswer((_) async {});

      // Relay comes back: healthy tick resets the backoff...
      when(nostrService.connectedRelays)
          .thenReturn({'wss://discovered.example.com'});
      await monitor.checkNow(elapsed: t0 + const Duration(seconds: 1));

      // ...so a new outage right after recovers immediately.
      when(nostrService.connectedRelays).thenReturn(<String>{});
      await monitor.checkNow(elapsed: t0 + const Duration(seconds: 2));
      verify(subscriptionManager.subscribeAll()).called(1);
    });

    test('drives the backoff from its own monotonic clock, not the wall clock',
        () async {
      // Without an injected reading the monitor must use its internal
      // Stopwatch: two back-to-back checks are one backoff window apart in
      // monotonic terms, so the second is skipped regardless of what the
      // device wall clock does in between (a backward correction during an
      // outage must not park the deadline in the future).
      when(nostrService.connectedRelays).thenReturn(<String>{});
      final monitor = buildContainer(relays: ['wss://discovered.example.com'])
          .read(relayHealthMonitorProvider);

      await monitor.checkNow();
      verify(subscriptionManager.subscribeAll()).called(1);
      clearInteractions(subscriptionManager);

      await monitor.checkNow();
      verifyNever(subscriptionManager.subscribeAll());
    });

    test('caps the backoff at maxBackoff', () async {
      when(nostrService.connectedRelays).thenReturn(<String>{});
      final monitor = buildContainer(relays: ['wss://discovered.example.com'])
          .read(relayHealthMonitorProvider);

      // Ten attempts, each far past its window, so the backoff saturates.
      var t = Duration.zero;
      var lastAttempt = t;
      for (var i = 0; i < 10; i++) {
        await monitor.checkNow(elapsed: t);
        lastAttempt = t;
        t += const Duration(hours: 1);
      }
      clearInteractions(subscriptionManager);

      // Uncapped, doubling would put the next window ~1.7h out. It must be
      // exactly maxBackoff: just under is skipped...
      await monitor.checkNow(
          elapsed: lastAttempt +
              RelayHealthMonitor.maxBackoff -
              const Duration(seconds: 1));
      verifyNever(subscriptionManager.subscribeAll());

      // ...and just over retries.
      await monitor.checkNow(
          elapsed: lastAttempt +
              RelayHealthMonitor.maxBackoff +
              const Duration(seconds: 1));
      verify(subscriptionManager.subscribeAll()).called(1);
    });

    test('resetBackoff re-arms an immediate attempt', () async {
      // The healthy tick is the only other reset, and it is unreachable while
      // the outage lasts: after a long background stretch with no network the
      // backoff sits at the cap, so a foreground return would otherwise wait
      // up to five minutes for the safety net to try again.
      when(nostrService.connectedRelays).thenReturn(<String>{});
      final monitor = buildContainer(relays: ['wss://discovered.example.com'])
          .read(relayHealthMonitorProvider);
      const t0 = Duration.zero;

      await monitor.checkNow(elapsed: t0);
      clearInteractions(subscriptionManager);

      // Inside the backoff window: nothing happens...
      await monitor.checkNow(elapsed: t0 + const Duration(seconds: 1));
      verifyNever(subscriptionManager.subscribeAll());

      // ...until the reset, which recovers on the very next check.
      monitor.resetBackoff();
      await monitor.checkNow(elapsed: t0 + const Duration(seconds: 2));
      verify(subscriptionManager.subscribeAll()).called(1);
    });

    test('stays idle while an operating relay is alive', () async {
      when(nostrService.connectedRelays)
          .thenReturn({'wss://discovered.example.com'});

      final monitor = buildContainer(relays: ['wss://discovered.example.com'])
          .read(relayHealthMonitorProvider);
      await monitor.checkNow();

      verifyNever(nostrService.ensureBootstrapConnectivity());
      verifyNever(subscriptionManager.subscribeAll());
    });

    test(
        'still recovers when only a bootstrap relay is alive '
        '(does not mask a dead discovered layer)', () async {
      // A bootstrap relay is connected, but the operating (discovered) relay is
      // not. The watchdog must NOT treat this as healthy.
      when(nostrService.connectedRelays).thenReturn({'wss://relay.damus.io'});

      final monitor = buildContainer(relays: ['wss://discovered.example.com'])
          .read(relayHealthMonitorProvider);
      await monitor.checkNow();

      verify(nostrService.ensureBootstrapConnectivity()).called(1);
      verify(subscriptionManager.subscribeAll()).called(1);
    });

    test('does nothing before NostrService is initialized', () async {
      when(nostrService.isInitialized).thenReturn(false);

      final monitor = buildContainer(relays: ['wss://discovered.example.com'])
          .read(relayHealthMonitorProvider);
      await monitor.checkNow();

      verifyNever(nostrService.ensureBootstrapConnectivity());
      verifyNever(subscriptionManager.subscribeAll());
    });

    test('skips relay-list re-subscription when no Mostro is configured',
        () async {
      final monitor =
          buildContainer(pubkey: '').read(relayHealthMonitorProvider);
      await monitor.checkNow();

      verify(nostrService.ensureBootstrapConnectivity()).called(1);
      verify(subscriptionManager.subscribeAll()).called(1);
      verifyNever(subscriptionManager.subscribeToMostroRelayList(any));
    });

    test('counts a live fallback relay the service added as healthy',
        () async {
      // A fresh install saves only the primary relay, and that relay answers
      // new WebSocket upgrades with HTTP 503: the fallback the service connects
      // to is the relay keeping the node reachable. That must not read as "no
      // operating relay is alive".
      when(nostrService.activeRelays).thenReturn(
        {Config.primaryRelay, Config.fallbackRelay},
      );
      when(nostrService.connectedRelays).thenReturn({Config.fallbackRelay});

      final monitor = buildContainer(relays: [Config.primaryRelay])
          .read(relayHealthMonitorProvider);
      await monitor.checkNow();

      verifyNever(nostrService.ensureBootstrapConnectivity());
      verifyNever(subscriptionManager.subscribeAll());
    });

    test('retries a relay that never completed its handshake, with backoff',
        () async {
      // The service cannot see a failed handshake (dart_nostr swallows it and
      // never retries), so the watchdog drives the retry: immediately on the
      // first tick, then further apart. It must not disturb the outage backoff,
      // and a live fallback relay still counts as healthy throughout.
      when(nostrService.activeRelays).thenReturn(
        {Config.primaryRelay, Config.fallbackRelay},
      );
      when(nostrService.connectedRelays).thenReturn({Config.fallbackRelay});
      when(nostrService.unreachableRelays).thenReturn({Config.primaryRelay});
      when(nostrService.retryUnreachableRelays()).thenAnswer((_) async {});

      final monitor = buildContainer(relays: [Config.primaryRelay])
          .read(relayHealthMonitorProvider);
      const t0 = Duration.zero;

      await monitor.checkNow(elapsed: t0);
      verify(nostrService.retryUnreachableRelays()).called(1);
      verifyNever(nostrService.ensureBootstrapConnectivity());

      // Backed off: a tick inside the window must not retry again.
      await monitor.checkNow(elapsed: t0 + Config.relayDiscoveryTimeout);
      verifyNever(nostrService.retryUnreachableRelays());

      // Once the window has passed, the next tick retries again.
      await monitor.checkNow(
        elapsed: t0 + Config.relayConnectRetryInitialBackoff,
      );
      verify(nostrService.retryUnreachableRelays()).called(1);
    });
  });
}
