import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/data/models/cant_do.dart';
import 'package:satonero_mobile/data/models/enums/action.dart';
import 'package:satonero_mobile/data/models/enums/cant_do_reason.dart';
import 'package:satonero_mobile/data/models/enums/order_type.dart';
import 'package:satonero_mobile/data/models/enums/status.dart';
import 'package:satonero_mobile/data/models/mostro_message.dart';
import 'package:satonero_mobile/data/models/order.dart';
import 'package:satonero_mobile/features/order/models/create_order_attempt.dart';

/// Regression tests for create-order correlation (`new-order` for BUY and SELL).
///
/// A relay replays stored kind-14 DMs when the per-trade subscription opens, and
/// every create of the account uses the same trade key, so answers to *older*
/// attempts arrive on the channel the current attempt listens on. Correlating by
/// trade key let a replayed `cant-do` reject a create the node accepted (the user
/// retries and publishes a second ad) or a replayed `new-order` confirm a create
/// the node rejected. The attempt must settle only on its own answer.
void main() {
  MostroMessage<Order> confirmation(int? requestId, {String id = 'mostro-1'}) =>
      MostroMessage<Order>(
        action: Action.newOrder,
        requestId: requestId,
        id: id,
        payload: Order(
          kind: OrderType.sell,
          status: Status.pending,
          amount: 0,
          fiatCode: 'USD',
          fiatAmount: 100,
          paymentMethod: 'SEPA',
          premium: 0,
        ),
      );

  MostroMessage<CantDo> refusal(
    int? requestId, {
    CantDoReason reason = CantDoReason.invalidFiatCurrency,
  }) =>
      MostroMessage<CantDo>(
        action: Action.cantDo,
        requestId: requestId,
        payload: CantDo(cantDoReason: reason),
      );

  group('create attempt identity', () {
    test('every attempt gets its own non-zero request id', () {
      final ids = <int>{};
      for (var i = 0; i < 200; i++) {
        ids.add(CreateOrderAttempt().requestId);
      }

      expect(ids, hasLength(200),
          reason: 'ids must be unique across attempts, not derived from a '
              'local order id or a timestamp');
      expect(ids.every((id) => id > 0 && id <= CreateOrderAttempt.maxRequestId),
          isTrue,
          reason: 'zero would be indistinguishable from a missing request_id '
              'and must never be handed out');
    });

    test('a retry uses a fresh id, so the refused attempt cannot answer it', () {
      final first = CreateOrderAttempt();
      final retry = CreateOrderAttempt();

      expect(retry.requestId, isNot(first.requestId));
      expect(retry.verdictFor(confirmation(first.requestId)),
          CreateOrderVerdict.foreignRequestId);
    });
  });

  group('create answer correlation', () {
    test("the attempt's own confirmation is accepted", () {
      final attempt = CreateOrderAttempt();

      expect(attempt.verdictFor(confirmation(attempt.requestId)),
          CreateOrderVerdict.confirmation);
      expect(attempt.settle(CreateOrderVerdict.confirmation), isTrue);
      expect(attempt.state, CreateOrderAttemptState.confirmed);
    });

    test("the attempt's own refusal is accepted", () {
      final attempt = CreateOrderAttempt();

      expect(attempt.verdictFor(refusal(attempt.requestId)),
          CreateOrderVerdict.refusal);
      expect(attempt.settle(CreateOrderVerdict.refusal), isTrue);
      expect(attempt.state, CreateOrderAttemptState.refused);
    });

    test('a replayed refusal never rejects the waiting attempt', () {
      final attempt = CreateOrderAttempt();

      // Answers to older creates of the same trade key, as a relay replays
      // them: one with another attempt's id, one with no id at all.
      expect(attempt.verdictFor(refusal(attempt.requestId + 1)),
          CreateOrderVerdict.foreignRequestId);
      expect(attempt.verdictFor(refusal(null)),
          CreateOrderVerdict.foreignRequestId);
      expect(attempt.settle(CreateOrderVerdict.foreignRequestId), isFalse);
      expect(attempt.state, CreateOrderAttemptState.awaitingAnswer);

      // The node's real answer still settles it.
      expect(attempt.verdictFor(confirmation(attempt.requestId)),
          CreateOrderVerdict.confirmation);
    });

    test('a replayed confirmation never confirms the waiting attempt', () {
      final attempt = CreateOrderAttempt();

      expect(attempt.verdictFor(confirmation(attempt.requestId - 1, id: 'old')),
          CreateOrderVerdict.foreignRequestId);
      expect(attempt.verdictFor(confirmation(null, id: 'old')),
          CreateOrderVerdict.foreignRequestId);
      expect(attempt.state, CreateOrderAttemptState.awaitingAnswer,
          reason: 'no success may be reported before this attempt is answered');

      expect(attempt.verdictFor(refusal(attempt.requestId)),
          CreateOrderVerdict.refusal);
      expect(attempt.settle(CreateOrderVerdict.refusal), isTrue);
      expect(attempt.state, CreateOrderAttemptState.refused);
    });

    test('an answer without a request id can never settle an attempt', () {
      final attempt = CreateOrderAttempt();

      expect(attempt.verdictFor(confirmation(null)),
          CreateOrderVerdict.foreignRequestId);
      expect(attempt.verdictFor(refusal(0)),
          CreateOrderVerdict.foreignRequestId,
          reason: 'a missing id parses as 0 and must not match any attempt');
    });

    test('an answer older than five seconds is still accepted', () {
      // The node stamps its answer with its own clock; a difference from the
      // phone's clock (or a slow relay confirming the publish) must never make
      // a valid answer look like a replay. The request_id is the guard.
      final attempt = CreateOrderAttempt();
      final older = confirmation(attempt.requestId)
        ..eventCreatedAt = DateTime.now()
            .subtract(const Duration(minutes: 10))
            .millisecondsSinceEpoch;

      expect(attempt.verdictFor(older), CreateOrderVerdict.confirmation);
      expect(attempt.settle(attempt.verdictFor(older)), isTrue);
      expect(attempt.state, CreateOrderAttemptState.confirmed);
    });

    test('a refusal stamped long before now still settles its own attempt', () {
      final attempt = CreateOrderAttempt();
      final older = refusal(attempt.requestId)
        ..eventCreatedAt = DateTime.now()
            .subtract(const Duration(hours: 2))
            .millisecondsSinceEpoch;

      expect(attempt.verdictFor(older), CreateOrderVerdict.refusal);
    });

    test('a future-dated answer is accepted too (no clock gate)', () {
      final attempt = CreateOrderAttempt();
      final future = confirmation(attempt.requestId)
        ..eventCreatedAt = DateTime.now()
            .add(const Duration(minutes: 10))
            .millisecondsSinceEpoch;

      expect(attempt.verdictFor(future), CreateOrderVerdict.confirmation);
    });

    test('a settled attempt is never settled twice', () {
      final attempt = CreateOrderAttempt();

      expect(
        attempt.settle(attempt.verdictFor(confirmation(attempt.requestId))),
        isTrue,
      );
      expect(attempt.verdictFor(confirmation(attempt.requestId)),
          CreateOrderVerdict.alreadySettled);
      expect(attempt.settle(CreateOrderVerdict.refusal), isFalse);
      expect(attempt.state, CreateOrderAttemptState.confirmed);
    });

    test('after the deadline a refusal cannot reopen the attempt', () {
      final attempt = CreateOrderAttempt();
      attempt.markTimedOut();

      expect(attempt.verdictFor(refusal(attempt.requestId)),
          CreateOrderVerdict.alreadySettled);
      // A confirmation that arrives late still counts: the node really did
      // create the order, and dropping it would make the user create a second.
      expect(attempt.verdictFor(confirmation(attempt.requestId)),
          CreateOrderVerdict.confirmation);
      expect(attempt.settle(CreateOrderVerdict.confirmation), isTrue);
      expect(attempt.state, CreateOrderAttemptState.confirmed);
    });

    test("two concurrent attempts never accept each other's answers", () {
      final buy = CreateOrderAttempt();
      final sell = CreateOrderAttempt();

      expect(buy.verdictFor(confirmation(sell.requestId, id: 'mostro-sell')),
          CreateOrderVerdict.foreignRequestId);
      expect(sell.verdictFor(refusal(buy.requestId)),
          CreateOrderVerdict.foreignRequestId);
      expect(buy.state, CreateOrderAttemptState.awaitingAnswer);
      expect(sell.state, CreateOrderAttemptState.awaitingAnswer);

      expect(buy.verdictFor(confirmation(buy.requestId, id: 'mostro-buy')),
          CreateOrderVerdict.confirmation);
    });

    test('a message that is not a create answer is unrelated', () {
      final attempt = CreateOrderAttempt();

      expect(
        attempt.verdictFor(
          MostroMessage(action: Action.rateUser, requestId: attempt.requestId),
        ),
        CreateOrderVerdict.unrelated,
      );
      expect(attempt.verdictFor(refusal(attempt.requestId)),
          CreateOrderVerdict.refusal);
    });
  });
}
