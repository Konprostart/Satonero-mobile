import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';

/// A Telegram control reply must never reach the order/notification pipeline.
///
/// The app sends its control messages as an ordinary `SendDm`, and the node
/// answers with `Message::new_dm`, so a control reply is indistinguishable from
/// an admin or dispute DM by shape alone. Only the marker inside the text body
/// tells them apart, and getting this wrong surfaces a "new message" alert for
/// the app's own linking traffic.
void main() {
  Map<String, dynamic> dmWith(String text) => {
        'dm': {
          'version': 2,
          'action': 'send-dm',
          'payload': {'text_message': text},
        },
      };

  group('NostrUtils.isTelegramControl', () {
    test('recognises a control reply addressed to the app', () {
      final body = dmWith(jsonEncode({
        'satonero_telegram': 'v1',
        'ok': true,
        'op': 'status',
        'status': {'state': 'linked'},
      }));

      expect(NostrUtils.isTelegramControl(body), isTrue);
    });

    test('recognises the app\'s own outbound request shape', () {
      final body = dmWith(jsonEncode({
        'satonero_telegram': 'v1',
        'op': 'connect',
        'token': '123:abc',
      }));

      expect(NostrUtils.isTelegramControl(body), isTrue);
    });

    test('a genuine admin DM is not swallowed', () {
      // Admin and dispute conversations use the same `send-dm` envelope but
      // carry plain text, not a control body.
      final body = dmWith('Hola, soy el administrador de esta disputa.');

      expect(NostrUtils.isTelegramControl(body), isFalse);
      expect(NostrUtils.isDmPayload(body), isTrue);
    });

    test('text that merely mentions the marker is not a control message', () {
      final body = dmWith('The satonero_telegram field is documented here');

      expect(NostrUtils.isTelegramControl(body), isFalse);
    });

    test('malformed JSON is not mistaken for a control message', () {
      final body = dmWith('{"satonero_telegram": ');

      expect(NostrUtils.isTelegramControl(body), isFalse);
    });

    test('an ordinary order message is untouched', () {
      final order = {
        'order': {
          'version': 2,
          'action': 'add-invoice',
          'payload': {'payment_request': 'lnbc1'},
        },
      };

      expect(NostrUtils.isTelegramControl(order), isFalse);
      expect(NostrUtils.isDmPayload(order), isFalse);
    });
  });
}
