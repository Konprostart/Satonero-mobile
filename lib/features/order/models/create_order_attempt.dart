import 'dart:math';

import 'package:satonero_mobile/data/models/enums/action.dart';
import 'package:satonero_mobile/data/models/mostro_message.dart';
import 'package:satonero_mobile/data/models/order.dart';
import 'package:satonero_mobile/data/models/payload.dart';

/// What one incoming message means for a [CreateOrderAttempt].
enum CreateOrderVerdict {
  /// The node accepted this attempt (`new-order` carrying the order).
  confirmation,

  /// The node refused exactly this attempt (`cant-do`).
  refusal,

  /// A step of this attempt that does not settle it: the maker anti-abuse bond
  /// bolt11. The publication ack follows on the same `request_id`.
  bondStep,

  /// Carries another attempt's `request_id`, or none at all. Every create of
  /// the account shares one trade key, so this is what a relay replay of an
  /// older create's answer looks like when the per-trade subscription opens.
  foreignRequestId,

  /// The node's own event time predates this attempt's publish, so the message
  /// was already on the relay when the request went out. Only judgeable on the
  /// v2 transport, whose kind-14 timestamps are real.
  replayedBeforeRequest,

  /// This attempt already has an outcome that must not be overwritten.
  alreadySettled,

  /// Not a create answer at all.
  unrelated,
}

extension CreateOrderVerdictX on CreateOrderVerdict {
  /// Whether the message may be acted on for this attempt.
  bool get isAccepted =>
      this == CreateOrderVerdict.confirmation ||
      this == CreateOrderVerdict.refusal ||
      this == CreateOrderVerdict.bondStep;
}

/// Lifecycle of one create attempt, from publish to its single outcome.
enum CreateOrderAttemptState { awaitingAnswer, confirmed, refused, timedOut }

/// Correlation state for one `new-order` (BUY or SELL ad) attempt.
///
/// The node answers a create with a `new-order` confirmation or a `cant-do`
/// refusal, and both echo the attempt's `request_id` in the outer message kind
/// (the same value the daemon validates with `mostro_core::response`). A relay
/// replays stored kind-14 DMs whenever the per-trade subscription opens, and
/// every create of the account uses the same trade key, so answers to *older*
/// attempts arrive on the same channel as the answer to the current one.
/// Matching on the trade key alone therefore lets a replayed `cant-do` reject an
/// attempt the node actually accepted, or a replayed `new-order` confirm an
/// attempt the node rejected — and both readings make the user retry, which
/// publishes a second ad.
///
/// This class is the single authority on whether an incoming message may settle
/// the attempt it belongs to:
///
/// - the `request_id` must match exactly. A replayed answer carries the id of
///   the attempt it answered, and a missing id parses as `0`, which no generated
///   id can be — so no foreign answer is ever accepted, with or without a
///   timestamp.
/// - the answer may not predate the publish ([publishedAt], minus
///   [replaySkew]): the create-window `since` bound, applied on the v2 transport
///   where the node's `created_at` is real. Gift-wrap (v1) timestamps are
///   randomized ±48 h, so there the `request_id` match is the whole guard and
///   [trustsEventTimestamps] stays false.
/// - an attempt that already has an outcome accepts nothing that would
///   overwrite it, so a second replay cannot flip what the user was shown.
class CreateOrderAttempt {
  CreateOrderAttempt({int? requestId, Random? random})
      : requestId = requestId ?? newRequestId(random: random);

  /// Highest id a create may use: Mostro carries `request_id` as a `u64` while
  /// the app holds it as a signed int, and `Some(0)` cannot be told apart from
  /// a missing id, so the range stays at 31 bits and never includes zero.
  static const int maxRequestId = 0x7FFFFFFF;

  /// Slack for the node's one-second `created_at` resolution and for the
  /// difference between this device's clock and the node's.
  static const Duration replaySkew = Duration(seconds: 5);

  /// A fresh id for a create attempt: non-zero, and not derivable from the
  /// local order id, so it cannot repeat across attempts or sessions.
  static int newRequestId({Random? random}) =>
      (random ?? Random.secure()).nextInt(maxRequestId) + 1;

  /// The id this attempt puts on the wire.
  final int requestId;

  /// When the attempt was published; null until [markPublished] runs.
  DateTime? publishedAt;

  /// Whether [publishedAt] may be compared against an answer's own event time.
  /// True only for the v2 (kind-14) transport.
  bool trustsEventTimestamps = false;

  CreateOrderAttemptState state = CreateOrderAttemptState.awaitingAnswer;

  /// Whether this attempt already reached an outcome.
  bool get isSettled => state != CreateOrderAttemptState.awaitingAnswer;

  /// Records the publish, arming the replay bound for the v2 transport.
  void markPublished({DateTime? at, bool timestampsTrustworthy = false}) {
    publishedAt = at ?? DateTime.now();
    trustsEventTimestamps = timestampsTrustworthy;
  }

  /// The create deadline passed without an accepted answer: the attempt is
  /// reported to the user as unconfirmed. A *confirmation* that arrives later is
  /// still taken (the node really did create the order), but no further refusal
  /// can reopen it.
  void markTimedOut() {
    if (state == CreateOrderAttemptState.awaitingAnswer) {
      state = CreateOrderAttemptState.timedOut;
    }
  }

  /// How [message] relates to this attempt.
  CreateOrderVerdict verdictFor(MostroMessage message) {
    final kind = _answerKindOf(message);
    if (kind == _AnswerKind.unrelated) return CreateOrderVerdict.unrelated;

    if (message.requestId != requestId) {
      return CreateOrderVerdict.foreignRequestId;
    }

    if (state == CreateOrderAttemptState.confirmed ||
        state == CreateOrderAttemptState.refused) {
      return CreateOrderVerdict.alreadySettled;
    }
    if (kind == _AnswerKind.refusal &&
        state == CreateOrderAttemptState.timedOut) {
      // The user was already told the create is unconfirmed; a refusal arriving
      // after the deadline is not actionable and must not undo that report.
      return CreateOrderVerdict.alreadySettled;
    }
    if (_predatesPublish(message)) {
      return CreateOrderVerdict.replayedBeforeRequest;
    }

    switch (kind) {
      case _AnswerKind.confirmation:
        return CreateOrderVerdict.confirmation;
      case _AnswerKind.refusal:
        return CreateOrderVerdict.refusal;
      case _AnswerKind.bondStep:
        return CreateOrderVerdict.bondStep;
      case _AnswerKind.unrelated:
        return CreateOrderVerdict.unrelated;
    }
  }

  /// Applies an accepted [verdict] to [state]. Returns false when the verdict
  /// carries no settle-able outcome or the outcome was already reached, so a
  /// caller never navigates twice for one attempt.
  bool settle(CreateOrderVerdict verdict) {
    switch (verdict) {
      case CreateOrderVerdict.confirmation:
        if (state == CreateOrderAttemptState.confirmed) return false;
        if (state == CreateOrderAttemptState.refused) return false;
        state = CreateOrderAttemptState.confirmed;
        return true;
      case CreateOrderVerdict.refusal:
        if (state == CreateOrderAttemptState.confirmed) return false;
        if (state == CreateOrderAttemptState.refused) return false;
        if (state == CreateOrderAttemptState.timedOut) return false;
        state = CreateOrderAttemptState.refused;
        return true;
      case CreateOrderVerdict.bondStep:
      case CreateOrderVerdict.foreignRequestId:
      case CreateOrderVerdict.replayedBeforeRequest:
      case CreateOrderVerdict.alreadySettled:
      case CreateOrderVerdict.unrelated:
        return false;
    }
  }

  bool _predatesPublish(MostroMessage message) {
    if (!trustsEventTimestamps) return false;
    final published = publishedAt;
    final at = message.eventCreatedAt;
    if (published == null || at == null) return false;
    return at < published.subtract(replaySkew).millisecondsSinceEpoch;
  }

  static _AnswerKind _answerKindOf(MostroMessage message) {
    if (message.payload is CantDo) return _AnswerKind.refusal;
    if (message.action == Action.newOrder && message.payload is Order) {
      return _AnswerKind.confirmation;
    }
    if (message.action == Action.payBondInvoice &&
        message.payload is PaymentRequest) {
      return _AnswerKind.bondStep;
    }
    return _AnswerKind.unrelated;
  }
}

enum _AnswerKind { confirmation, refusal, bondStep, unrelated }
