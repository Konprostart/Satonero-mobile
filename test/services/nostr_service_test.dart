import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/services/nostr_service.dart';

void main() {
  group('NostrService relay health surface', () {
    test('a fresh service reports no live relays', () {
      final service = NostrService();

      expect(service.isInitialized, isFalse);
      expect(service.liveRelayCount, 0);
      expect(service.connectedRelays, isEmpty);
    });

    test('settings getter falls back to an empty relay list', () {
      final service = NostrService();

      expect(service.settings.relays, isEmpty);
    });

    test('connectedRelays is an unmodifiable view', () {
      final service = NostrService();

      expect(
        () => service.connectedRelays.add('wss://relay.example.com'),
        throwsUnsupportedError,
      );
    });
  });

  group('cold-start relay fail-safe', () {
    test('falls back to bootstrap relays when none are configured', () {
      expect(NostrService.effectiveRelays(const []), Config.bootstrapRelays);
    });

    test('keeps the configured relays when present', () {
      const configured = ['wss://a.example.com', 'wss://b.example.com'];
      expect(NostrService.effectiveRelays(configured), configured);
    });
  });

  group('bootstrap relay configuration', () {
    test('bootstrap relays are non-empty secure websocket urls', () {
      expect(Config.bootstrapRelays, isNotEmpty);
      for (final url in Config.bootstrapRelays) {
        expect(url.startsWith('wss://'), isTrue, reason: '$url must be wss://');
      }
    });

    test('primary relay is listed first with a fallback behind it', () {
      expect(Config.bootstrapRelays.first, Config.primaryRelay);
      expect(Config.primaryRelay, 'wss://relay.damus.io');
      expect(Config.fallbackRelay, 'wss://nos.lol');
      expect(Config.bootstrapRelays, contains(Config.fallbackRelay));
      expect(Config.bootstrapRelays.length, greaterThanOrEqualTo(2),
          reason: 'one unreachable relay must not leave a fresh install '
              'with no relay to discover from');
    });

    test('an unavailable primary relay still leaves the fallback usable', () {
      // A fresh install seeds only the primary relay in Settings. That relay
      // answers new WebSocket upgrades with HTTP 503, so the fallback has to be
      // connected as well — otherwise the node is invisible even though the
      // fallback is healthy.
      final seeded = <String>[Config.primaryRelay];
      final effective = NostrService.effectiveRelays(seeded);
      expect(effective, [Config.primaryRelay, Config.fallbackRelay]);
      expect(seeded, [Config.primaryRelay],
          reason: 'the saved list itself is never rewritten');

      // With nothing configured at all, discovery falls back to the full
      // bootstrap list, which carries the fallback relay.
      final fallback = NostrService.effectiveRelays(const <String>[]);
      expect(fallback, Config.bootstrapRelays);
      expect(fallback, contains(Config.fallbackRelay));
    });

    test('relay discovery timeout is a positive grace period', () {
      expect(Config.relayDiscoveryTimeout, greaterThan(Duration.zero));
    });
  });

  group('relay selection completes the node relay pair', () {
    test('adds the fallback when only the primary relay is saved', () {
      expect(
        NostrService.effectiveRelays(const [Config.primaryRelay]),
        [Config.primaryRelay, Config.fallbackRelay],
      );
    });

    test('adds the primary when only the fallback relay is saved', () {
      expect(
        NostrService.effectiveRelays(const [Config.fallbackRelay]),
        [Config.fallbackRelay, Config.primaryRelay],
      );
    });

    test('leaves a relay list that is the user\'s own alone', () {
      const own = ['wss://relay.example.com', 'ws://192.168.1.10:7000'];

      expect(NostrService.effectiveRelays(own), own);
    });
  });

  group('relay connect supervision', () {
    const primary = Config.primaryRelay;
    const fallback = Config.fallbackRelay;

    late NostrService service;
    late Set<String> openRelays;
    late List<List<String>> reconnectAttempts;

    setUp(() {
      service = NostrService();
      openRelays = <String>{};
      reconnectAttempts = <List<String>>[];
      service
        ..relaySocketProbeOverride = openRelays.contains
        ..relayReconnectOverride =
            ((relays) async => reconnectAttempts.add(relays))
        ..connectRetryInitialBackoff = const Duration(milliseconds: 10)
        ..connectRetryMaxBackoff = const Duration(milliseconds: 20);
    });

    tearDown(() => service.stopConnectivitySupervision());

    /// Polls for [condition] instead of sleeping a fixed span: the retry loop
    /// is timer driven and a loaded machine delivers those late.
    Future<void> waitUntil(bool Function() condition) async {
      final stopwatch = Stopwatch()..start();
      while (!condition() && stopwatch.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(condition(), isTrue);
    }

    test('records the relays that never completed a handshake', () {
      service.beginConnectivitySupervisionForTest(const [primary, fallback]);

      expect(service.unreachableRelays, {primary, fallback});
    });

    test('leaves relays whose handshake completed alone', () async {
      openRelays.addAll(const [primary, fallback]);

      service.beginConnectivitySupervisionForTest(const [primary, fallback]);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(service.unreachableRelays, isEmpty);
      expect(reconnectAttempts, isEmpty);
    });

    test('stops retrying for good once supervision is stopped', () async {
      // What disconnect and provider disposal rely on: an attempt that is
      // already in flight when the schedule is stopped must not arm the next
      // one, or the timer outlives the widget tree (or container) that owned it.
      service.beginConnectivitySupervisionForTest(const [primary]);
      await waitUntil(() => reconnectAttempts.length >= 1);

      service.stopConnectivitySupervision();
      final attempts = reconnectAttempts.length;
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(reconnectAttempts, hasLength(attempts));
      expect(service.unreachableRelays, isEmpty);
    });

    test('retries a relay that refuses the upgrade until it answers again',
        () async {
      // Cloudflare answers the primary relay's upgrade request with HTTP 503.
      service.beginConnectivitySupervisionForTest(const [primary, fallback]);
      await waitUntil(() => reconnectAttempts.length >= 2);
      expect(service.unreachableRelays, {primary, fallback});

      // Both relays answer: the next attempt finds an open socket, so the app
      // recovers by itself and replays its subscriptions there.
      openRelays.addAll(const [primary, fallback]);
      await waitUntil(() => service.unreachableRelays.isEmpty);

      expect(service.connectedRelays, containsAll(const [primary, fallback]));
      expect(service.relayGeneration, 2,
          reason: 'each recovered relay bumps the generation once');

      // Retrying stops once the whole active set is connected again.
      final attempts = reconnectAttempts.length;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(reconnectAttempts, hasLength(attempts));
      expect(service.connectRetryAttempt, 0);
    });
  });
}
