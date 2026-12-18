import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/core/test_environment.dart';
import 'package:satonero_mobile/core/tunnel_relay.dart';

void main() {
  group('isTunnelOnlyRelay', () {
    test('a plain ws:// loopback relay is tunnel-only', () {
      expect(isTunnelOnlyRelay('ws://127.0.0.1:7500'), isTrue);
    });

    test('localhost is loopback too', () {
      expect(isTunnelOnlyRelay('ws://localhost:7500'), isTrue);
    });

    test('loopback is tunnel-only with wss:// as well', () {
      expect(isTunnelOnlyRelay('wss://127.0.0.1:7500'), isTrue);
    });

    test('trailing slash and uppercase scheme still count', () {
      expect(isTunnelOnlyRelay('WS://127.0.0.1:7500/'), isTrue);
    });

    test('a public relay is not tunnel-only', () {
      expect(isTunnelOnlyRelay('wss://relay.satonero.com'), isFalse);
      expect(isTunnelOnlyRelay('wss://nos.lol'), isFalse);
    });

    test('a private LAN host is not loopback', () {
      expect(isTunnelOnlyRelay('ws://192.168.1.103:7000'), isFalse);
      expect(isTunnelOnlyRelay('ws://10.0.2.2:8080'), isFalse);
    });

    test('a non-relay URL is never tunnel-only', () {
      expect(isTunnelOnlyRelay('https://127.0.0.1:7500'), isFalse);
      expect(isTunnelOnlyRelay('not a url'), isFalse);
      expect(isTunnelOnlyRelay(''), isFalse);
    });
  });

  group('firstTunnelOnlyRelay', () {
    test('picks the loopback relay out of a mixed list', () {
      expect(
        firstTunnelOnlyRelay(['wss://nos.lol', 'ws://127.0.0.1:7500']),
        'ws://127.0.0.1:7500',
      );
    });

    test('is null when every relay is a public host', () {
      expect(firstTunnelOnlyRelay(['wss://nos.lol', 'wss://relay.damus.io']),
          isNull);
    });

    test('is null for an empty list', () {
      expect(firstTunnelOnlyRelay(const []), isNull);
    });
  });

  group('tunnelHintFor', () {
    test('names the forwarded port and reaches the loopback relay', () {
      final hint = tunnelHintFor('ws://127.0.0.1:7500');
      expect(hint, isNotNull);
      expect(hint, contains('7500'));
      expect(hint, contains('ssh -N -L 7500:127.0.0.1:7500'));
    });

    test('uses the relay\'s own port', () {
      expect(tunnelHintFor('ws://127.0.0.1:7000'), contains('7000:127.0.0.1:7000'));
    });

    test('is null for a relay that needs no tunnel', () {
      expect(tunnelHintFor('wss://nos.lol'), isNull);
    });
  });

  group('tunnelHint getter', () {
    tearDown(TestEnvironment.disarm);

    test('is null outside the test environment', () {
      expect(tunnelRelayUrl, isNull);
      expect(tunnelHint, isNull);
    });

    test('is null in an armed environment without the compile-time define', () {
      // `flutter test` does not set MORTSOM_TEST_ENV, so `enabled` stays
      // false: an unarmed build never shows tunnel guidance.
      TestEnvironment.arm();
      expect(TestEnvironment.enabled, isFalse);
      expect(tunnelHint, isNull);
    });
  });
}
