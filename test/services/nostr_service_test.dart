import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:dart_nostr/nostr/model/ok.dart';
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

  group('relay handshake retry', () {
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
        ..relayReconnectOverride = ((relays) async {
          reconnectAttempts.add(relays);
        });
    });

    test('records the relays that never completed a handshake', () {
      service.probeRelayHandshakesForTest(const [primary, fallback]);

      expect(service.unreachableRelays, {primary, fallback});
    });

    test('does not retry while every relay is connected', () async {
      openRelays.addAll(const [primary, fallback]);
      service.probeRelayHandshakesForTest(const [primary, fallback]);

      await service.retryUnreachableRelays();

      expect(service.unreachableRelays, isEmpty);
      expect(reconnectAttempts, isEmpty);
    });

    test('retries a relay that refused the upgrade until it answers', () async {
      // Cloudflare answers the primary relay's upgrade request with HTTP 503,
      // and dart_nostr reports that failure to nobody, so the retry has to be
      // driven from outside the service; the relay health monitor calls it.
      service.probeRelayHandshakesForTest(const [primary, fallback]);
      expect(service.unreachableRelays, {primary, fallback});

      openRelays.add(fallback);
      await service.retryUnreachableRelays();

      expect(reconnectAttempts, hasLength(1));
      expect(service.unreachableRelays, {primary},
          reason: 'a relay that still refuses stays on the retry list');
      expect(service.connectedRelays, contains(fallback));
      expect(service.relayGeneration, 1,
          reason: 'the recovered relay bumps the generation so the open REQs, '
              'the kind-38385 info request included, are replayed onto it');

      openRelays.add(primary);
      await service.retryUnreachableRelays();

      expect(service.unreachableRelays, isEmpty);
      expect(service.connectedRelays, containsAll(const [primary, fallback]));
      expect(service.relayGeneration, 2);
    });
  });

  group('guarded publish zone', () {
    test('a stray dart_nostr timer timeout is captured, never unhandled',
        () async {
      // dart_nostr's sendEventToRelaysAsync schedules an unawaited
      // Future.delayed(timeout, () => throw TimeoutException(...)). Without a
      // guard that throw escapes as an unhandled async error once the timer
      // fires; the guarded zone hands it to onStrayError instead.
      final service = NostrService();
      final stray = <Object>[];

      final result = await service.guardedPublish(
        () {
          unawaited(Future<void>.delayed(const Duration(milliseconds: 5), () {
            throw TimeoutException('the event has timed out');
          }));
          return Future.value(
            const NostrEventOkCommand(eventId: 'e1', isEventAccepted: true),
          );
        },
        onStrayError: stray.add,
      );

      expect(result.isEventAccepted, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(stray, hasLength(1),
          reason: 'the internal dart_nostr timeout was captured, not thrown');
      expect(stray.single, isA<TimeoutException>());
    });

    test('the result future reaches the caller when the send never completes',
        () async {
      // With no relay acknowledging, dart_nostr's future never completes. The
      // guarded zone must leave that as "pending" (the caller bounds it with
      // MostroService.publishTimeout) and still absorb the timer timeout.
      final service = NostrService();
      final stray = <Object>[];
      final completer = Completer<NostrEventOkCommand>();

      final pending = service.guardedPublish(
        () {
          unawaited(Future<void>.delayed(const Duration(milliseconds: 5), () {
            throw TimeoutException('the event has timed out');
          }));
          return completer.future;
        },
        onStrayError: stray.add,
      );

      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(stray, hasLength(1));
      expect(completer.isCompleted, isFalse);

      // A late OK still resolves the publish.
      completer.complete(
        const NostrEventOkCommand(eventId: 'e2', isEventAccepted: true),
      );
      final result = await pending;
      expect(result.eventId, 'e2');
    });

    test('discarding publish callbacks removes only that event id', () {
      // dart_nostr never removes an OK callback on its own: entries for an
      // event whose OK never arrived would stay forever. discardPublishCallbacks
      // drops just the finished event and leaves other events/relays alone.
      final service = NostrService();
      final callbacks =
          Nostr.instance.services.relays.nostrRegistry.okCommandCallBacks;
      callbacks['wss://a'] = {
        'ev-1': (_, __) {},
        'ev-2': (_, __) {},
      };
      callbacks['wss://b'] = {'ev-1': (_, __) {}};

      service.discardPublishCallbacks('ev-1');

      expect(callbacks['wss://a']!.keys, ['ev-2']);
      expect(callbacks.containsKey('wss://b'), isFalse,
          reason: 'an empty relay bucket is removed as well');
      callbacks.remove('wss://a');
    });

    test('a send error is delivered to the caller, not swallowed', () async {
      final service = NostrService();
      final stray = <Object>[];

      await expectLater(
        service.guardedPublish(
          () => Future<NostrEventOkCommand>.error(Exception('relay went away')),
          onStrayError: stray.add,
        ),
        throwsA(isA<Exception>()),
      );
      expect(stray, isEmpty);
    });
  });
}
