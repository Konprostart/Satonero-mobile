import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Wiring guard for the Telegram/order notification boundary.
///
/// The behaviour itself is proven in `telegram_control_isolation_test.dart`.
/// What that test cannot show is whether the two order pipelines actually call
/// the guard: both live inside large services whose entry points depend on the
/// relay, decrypt and storage layers, so a flow test would be mostly fixtures.
/// This asserts the call sites exist instead of pretending a unit test proves
/// the end-to-end path.
void main() {
  group('the order pipelines exclude Telegram control messages', () {
    test('the background notification service checks before notifying', () {
      final source = File(
        'lib/features/notifications/services/background_notification_service.dart',
      ).readAsStringSync();

      final guard = source.indexOf('NostrUtils.isTelegramControl');
      expect(guard, isNonNegative,
          reason: 'a control reply would be rendered as an admin/dispute '
              'notification without this check');

      // The guard must run before the send-dm branch that fabricates one.
      final dmBranch = source.indexOf('NostrUtils.isDmPayload(firstItem)');
      expect(dmBranch, isNonNegative);
      expect(guard, lessThan(dmBranch),
          reason: 'the control check must precede the DM branch');
    });

    test('the foreground order pipeline checks before parsing', () {
      final source =
          File('lib/services/mostro_service.dart').readAsStringSync();

      final guard = source.indexOf('NostrUtils.isTelegramControl');
      expect(guard, isNonNegative);

      final dmBranch = source.indexOf('NostrUtils.isDmPayload(result[0])');
      expect(dmBranch, isNonNegative);
      expect(guard, lessThan(dmBranch));
    });
  });
}
