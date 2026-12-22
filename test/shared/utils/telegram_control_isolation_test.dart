import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';

/// A Telegram control message must never reach the order/notification pipeline,
/// and a genuine admin or dispute DM must never be swallowed by that guard.
///
/// The app sends its control messages as an ordinary `SendDm` under the
/// `order` channel key (`MostroMessage._wrapperKey`), and the node answers
/// under `dm` (`Message::new_dm`). Both directions are covered here, because
/// the two are easy to confuse and confusing them decides whether a user gets
/// a bogus "new message" alert for the app's own linking traffic.
void main() {
  /// Exactly what the app puts on the wire for a control request.
  Map<String, dynamic> outboundControl(Map<String, dynamic> body) => {
        'order': {
          'version': 2,
          'id': '6f9619ff-8b86-d011-b42d-00c04fc964ff',
          'action': 'send-dm',
          'payload': {'text_message': jsonEncode(body)},
        },
      };

  /// Exactly what the daemon answers with.
  Map<String, dynamic> inboundReply(Map<String, dynamic> body) => {
        'dm': {
          'version': 2,
          'action': 'send-dm',
          'payload': {'text_message': jsonEncode(body)},
        },
      };

  Map<String, dynamic> adminDm(String text) => {
        'dm': {
          'version': 2,
          'action': 'send-dm',
          'payload': {'text_message': text},
        },
      };

  group('NostrUtils.isTelegramControl', () {
    test('recognises the app\'s own outbound request under the order wrapper',
        () {
      // The wrapper is `order`, not `dm` — that is what the app actually sends.
      final body = outboundControl({
        'satonero_telegram': 'v1',
        'op': 'connect',
        'token': '123:abc',
      });

      expect(NostrUtils.isTelegramControl(body), isTrue);
      expect(body.containsKey('order'), isTrue);
    });

    test('recognises the node\'s reply under the dm wrapper', () {
      final body = inboundReply({
        'satonero_telegram': 'v1',
        'ok': true,
        'op': 'status',
        'status': {'state': 'linked'},
      });

      expect(NostrUtils.isTelegramControl(body), isTrue);
    });

    test('accepts every op the protocol defines', () {
      for (final op in ['connect', 'status', 'disconnect', 'notifications']) {
        final body = inboundReply({'satonero_telegram': 'v1', 'op': op});
        expect(NostrUtils.isTelegramControl(body), isTrue, reason: op);
      }
    });

    test('rejects a wrong wire version', () {
      final body = inboundReply({'satonero_telegram': 'v2', 'op': 'status'});

      expect(NostrUtils.isTelegramControl(body), isFalse);
    });

    test('rejects a body with no op', () {
      final body = inboundReply({'satonero_telegram': 'v1'});

      expect(NostrUtils.isTelegramControl(body), isFalse);
    });

    test('rejects an unknown op', () {
      final body = inboundReply({'satonero_telegram': 'v1', 'op': 'delete-all'});

      expect(NostrUtils.isTelegramControl(body), isFalse);
    });

    test('a genuine admin DM is not swallowed', () {
      // Same envelope, plain text, no control body.
      final body = adminDm('Hola, soy el administrador de esta disputa.');

      expect(NostrUtils.isTelegramControl(body), isFalse);
      expect(NostrUtils.isDmPayload(body), isTrue);
    });

    test('a control body under a different action is not a control message',
        () {
      // An order (or dispute) carrying the control body must not be
      // reclassified: only `send-dm` is the control channel.
      final body = {
        'order': {
          'version': 2,
          'action': 'add-invoice',
          'payload': {
            'text_message': jsonEncode({
              'satonero_telegram': 'v1',
              'op': 'status',
            }),
          },
        },
      };

      expect(NostrUtils.isTelegramControl(body), isFalse);
    });

    test('a missing action is not a control message', () {
      final body = {
        'dm': {
          'version': 2,
          'payload': {
            'text_message': jsonEncode({
              'satonero_telegram': 'v1',
              'op': 'status',
            }),
          },
        },
      };

      expect(NostrUtils.isTelegramControl(body), isFalse);
    });

    test('a dispute action carrying the control body is not reclassified', () {
      final body = {
        'dispute': {
          'version': 2,
          'action': 'admin-dispute',
          'payload': {
            'text_message': jsonEncode({
              'satonero_telegram': 'v1',
              'op': 'connect',
            }),
          },
        },
      };

      expect(NostrUtils.isTelegramControl(body), isFalse);
    });

    test('admin text that merely quotes the marker is not swallowed', () {
      final body = adminDm(
          'Debug note: {"satonero_telegram":"v1","op":"status"} was seen');

      // Even a full body quoted inside prose must not be treated as control:
      // the text is not valid JSON of the control shape.
      expect(NostrUtils.isTelegramControl(body), isFalse);
    });

    test('malformed JSON is not mistaken for a control message', () {
      final body = adminDm('{"satonero_telegram": ');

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

  group('NostrUtils.isCantDo', () {
    test('recognises the protocol cant-do envelope', () {
      final cantDo = {
        'cant-do': {
          'version': 2,
          'request_id': 7,
          'action': 'cant-do',
          'payload': {'cant_do': 'invalid_payload'},
        },
      };

      expect(NostrUtils.isCantDo(cantDo), isTrue);
    });

    test('a telegram reply is not a cant-do', () {
      final body = inboundReply({'satonero_telegram': 'v1', 'op': 'status'});

      expect(NostrUtils.isCantDo(body), isFalse);
    });

    test('a cant-do is not a telegram control message', () {
      final cantDo = {
        'cant-do': {
          'version': 2,
          'action': 'cant-do',
          'payload': {'cant_do': 'invalid_payload'},
        },
      };

      // The two must never be confused: a trade refusal carries no
      // correlation and must not be read as the answer to a control request.
      expect(NostrUtils.isTelegramControl(cantDo), isFalse);
    });
  });
}
