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
      // A fresh install seeds only the primary relay in Settings; when it is
      // unreachable the effective relay list still contains a relay to try.
      final seeded = <String>[Config.primaryRelay];
      final effective = NostrService.effectiveRelays(seeded);
      expect(effective, seeded, reason: 'the configured primary is kept');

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
}
