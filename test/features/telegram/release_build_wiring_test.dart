import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Regression guard for the Telegram toggle.
///
/// The switch reads `Config.telegramConfigured`, which is true only when the
/// build was compiled with `--dart-define=TELEGRAM_BOT_USERNAME=…`. Production
/// releases were built without it, so `telegramConfigured` was false and the
/// switch was rendered disabled (`onChanged: null`) — it could never be turned
/// on. This test asserts the release workflow actually passes the define.
void main() {
  group('release workflow passes the Telegram bot username', () {
    late String workflow;

    setUpAll(() {
      final file = File('.github/workflows/release.yml');
      expect(file.existsSync(), isTrue,
          reason: 'release.yml must exist at the repository root');
      workflow = file.readAsStringSync();
    });

    test('the APK build step pins TELEGRAM_BOT_USERNAME', () {
      final lines = workflow
          .split('\n')
          .where((l) => l.contains('flutter build apk'))
          .toList();
      expect(lines, isNotEmpty, reason: 'the APK build step must exist');
      for (final line in lines) {
        expect(
          line,
          contains('--dart-define=TELEGRAM_BOT_USERNAME='),
          reason: 'without the define, Config.telegramConfigured is false and '
              'the Settings switch is dead',
        );
      }
    });

    test('the appbundle build step pins it too', () {
      final lines = workflow
          .split('\n')
          .where((l) => l.contains('flutter build appbundle'))
          .toList();
      expect(lines, isNotEmpty);
      for (final line in lines) {
        expect(line, contains('--dart-define=TELEGRAM_BOT_USERNAME='));
      }
    });

    test('the define is fed from the repository secret', () {
      expect(
        workflow,
        contains(
          '--dart-define=TELEGRAM_BOT_USERNAME'
          '=\${{ secrets.TELEGRAM_BOT_USERNAME }}',
        ),
      );
    });

    test('no build step carries a malformed flag', () {
      // A previous edit produced `---dart-define=`, which Flutter rejects.
      expect(workflow.contains('---dart-define='), isFalse);
    });
  });
}
