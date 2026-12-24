import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/data/enums.dart';
import 'package:satonero_mobile/data/models.dart';
import 'package:satonero_mobile/shared/providers.dart';
import 'package:satonero_mobile/features/mostro/transport.dart';
import 'package:satonero_mobile/features/order/models/create_order_attempt.dart';
import 'package:satonero_mobile/features/order/notifiers/abstract_mostro_notifier.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/features/order/models/order_state.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/services/mostro_service.dart';

class AddOrderNotifier extends AbstractMostroNotifier {
  late final MostroService mostroService;

  /// Correlation state for the create attempt in flight.
  ///
  /// Every incoming answer is judged by this object before it may touch the
  /// notifier, so a relay replay of an older create's `cant-do`/`new-order` can
  /// neither reject nor confirm the attempt the user is waiting on (see
  /// [CreateOrderAttempt]). A retry replaces it, and with it the `request_id`.
  @visibleForTesting
  CreateOrderAttempt attempt = CreateOrderAttempt();

  AddOrderNotifier(super.orderId, super.ref) {
    mostroService = ref.read(mostroServiceProvider);
    subscribe();
  }

  /// The id this attempt puts on the wire; the node echoes it on its answer.
  int get requestId => attempt.requestId;

  @override
  void subscribe() {
    subscription = ref.listen(
      addOrderEventsProvider(requestId),
      (_, next) {
        next.when(
          data: (msg) {
            if (msg != null) handleAnswer(msg);
          },
          error: (error, stack) => handleError(error, stack),
          loading: () {},
        );
      },
    );
  }

  /// Applies one incoming answer to this attempt, ignoring everything that is
  /// not its own.
  ///
  /// The storage stream already selects on `request_id`; this is the second
  /// line of defence the create flow depends on. Whatever route a message took,
  /// a reply that is not this attempt's own answer may never confirm it, reject
  /// it, trigger a retry or move the user off the screen — a stale `cant-do`
  /// would otherwise make the user retry and publish a duplicate ad, and a
  /// stale `new-order` would report an order that was never created.
  @visibleForTesting
  void handleAnswer(MostroMessage msg) {
    final verdict = attempt.verdictFor(msg);
    if (!verdict.isAccepted) {
      logger.w(
        'AddOrderNotifier: ignoring ${msg.action} (requestId '
        '${msg.requestId ?? 0}) for attempt ${attempt.requestId}: '
        '${verdict.name}',
      );
      return;
    }

    if (verdict == CreateOrderVerdict.bondStep) {
      _handleMakerBondInvoice(msg);
      return;
    }
    if (verdict == CreateOrderVerdict.confirmation) {
      if (attempt.settle(verdict)) unawaited(_confirmOrder(msg));
      return;
    }
    if (verdict == CreateOrderVerdict.refusal) {
      if (attempt.settle(verdict)) _handleRefusal(msg);
    }
  }

  /// A refusal that belongs to this attempt: the node rejected exactly this
  /// create, so acting on it is safe.
  void _handleRefusal(MostroMessage msg) {
    // Cancel timer on ANY response from Mostro
    AbstractMostroNotifier.cancelSessionTimeoutCleanupForRequestId(requestId);

    unawaited(handleEvent(msg));

    // Reset for retry if out_of_range_sats_amount, or cleanup for terminal
    // errors. Both outcomes are this attempt's own answer, so a stale refusal
    // can neither trigger a retry (which would publish the ad twice) nor pull
    // the user off a create that is still in flight.
    final cantDo = msg.getPayload<CantDo>();
    if (cantDo?.cantDoReason == CantDoReason.outOfRangeSatsAmount) {
      _resetForRetry();
    } else if (cantDo?.cantDoReason == CantDoReason.invalidFiatCurrency ||
        cantDo?.cantDoReason == CantDoReason.invalidTradeIndex) {
      _cleanupSessionAndNavigateBack();
    }
  }

  Future<void> _confirmOrder(MostroMessage message) async {
    // Cancel timeout timer - order was successfully created
    AbstractMostroNotifier.cancelSessionTimeoutCleanupForRequestId(requestId);
    
    state = state.updateWith(message);
    session.orderId = message.id;
    // Order confirmed (bond locked and published, or no bond): persist for real.
    session.bondPending = false;
    ref.read(sessionNotifierProvider.notifier).saveSession(session);
    ref.read(orderNotifierProvider(message.id!).notifier).subscribe();
    ref.read(navigationProvider.notifier).go(
          '/order_confirmed/${message.id!}',
        );
    ref.invalidateSelf();
  }

  /// Maker anti-abuse bond: Mostro parked the order at WaitingMakerBond and is
  /// asking the maker to pay a bond before publishing it. Show the pay-bond
  /// screen and keep this notifier alive — the bond bolt11 and the publication
  /// ack both return on this requestId, so _confirmOrder fires once the bond
  /// locks. The session stays in memory only (ephemeral) until then.
  void _handleMakerBondInvoice(MostroMessage message) {
    // A response arrived: stop the create-order timeout cleanup.
    AbstractMostroNotifier.cancelSessionTimeoutCleanupForRequestId(requestId);

    state = state.updateWith(message);
    session.orderId = message.id;
    session.bondPending = true;
    ref.read(sessionNotifierProvider.notifier).registerSessionInMemory(session);
    ref.read(navigationProvider.notifier).go('/pay_bond/${message.id!}');
  }

  Future<void> submitOrder(Order order) async {
    final message = MostroMessage<Order>(
      action: Action.newOrder,
      id: null,
      requestId: requestId,
      payload: order,
    );

    // A node-switch restore resets all sessions (RestoreService._clearAll).
    // Serialize the whole create critical section (session creation + publish)
    // with the restore behind the shared session lock so the new session cannot
    // be wiped by an interleaving reset (TOCTOU-safe): while we hold the lock no
    // reset runs, and if a restore is in progress we block until it releases.
    await ref.read(sessionLifecycleLockProvider).withSessionLock(() async {
      final sessionNotifier = ref.read(sessionNotifierProvider.notifier);
      session = await sessionNotifier.newSession(
        requestId: requestId,
        role: order.kind == OrderType.buy ? Role.buyer : Role.seller,
      );

      // Start the create-answer deadline. Timing out reports the create as
      // unconfirmed (never as a success), and marks the attempt so a refusal
      // arriving after the deadline cannot reopen what the user was told.
      AbstractMostroNotifier.startSessionTimeoutCleanupForRequestId(
        requestId,
        ref,
        onTimeout: attempt.markTimedOut,
      );

      // The transport the node speaks also decides whether an answer's own
      // `created_at` can bound the replay window: kind-14 timestamps are real,
      // gift-wrap ones are randomized ±48 h and cannot be trusted for that.
      final transport = await mostroService.submitOrder(message);
      attempt.markPublished(
        timestampsTrustworthy: transport == Transport.nip44,
      );
      state = state.updateWith(message);
    });
  }

  /// Reset notifier state for retry after out_of_range_sats_amount error
  void _resetForRetry() {
    logger.i(
        'Resetting AddOrderNotifier for retry after out_of_range_sats_amount');

    // A retry is a NEW request: a fresh, unique request_id and fresh attempt
    // state, so an answer to the refused attempt — or a relay replay of it —
    // cannot settle the retry, and the node sees a first-time request rather
    // than a repeat that could publish the ad twice.
    AbstractMostroNotifier.cancelSessionTimeoutCleanupForRequestId(requestId);
    attempt = CreateOrderAttempt();

    // Reset state to initial clean state
    state = OrderState(
      action: Action.newOrder,
      status: Status.pending,
      order: null,
    );

    // Re-subscribe with new requestId
    subscription?.close();
    subscribe();
  }

  /// Clean up session and navigate back for terminal errors
  void _cleanupSessionAndNavigateBack() {
    logger.i('Cleaning up session and navigating back after terminal error');
    
    // Delete the session from SessionNotifier
    ref.read(sessionNotifierProvider.notifier).deleteSessionByRequestId(requestId);
    
    // Navigate back to home/order book
    ref.read(navigationProvider.notifier).go('/');
    
    // Invalidate this provider to clean up
    ref.invalidateSelf();
  }
  
  @override
  void dispose() {
    // Cancel timer for requestId when notifier is disposed
    AbstractMostroNotifier.cancelSessionTimeoutCleanupForRequestId(requestId);
    super.dispose();
  }
}
