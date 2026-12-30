import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/data/enums.dart';
import 'package:satonero_mobile/data/models.dart';
import 'package:satonero_mobile/shared/providers.dart';
import 'package:satonero_mobile/features/subscriptions/subscription_manager_provider.dart';
import 'package:satonero_mobile/features/order/models/create_order_attempt.dart';
import 'package:satonero_mobile/features/order/notifiers/abstract_mostro_notifier.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/features/order/models/order_state.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_escrow_prefill.dart';
import 'package:satonero_mobile/services/mostro_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';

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

  /// Marketplace listing this create came from, when opened "With Escrow" from
  /// a listing. Null for an ordinary Add-Order (behaviour unchanged).
  ///
  /// It is deliberately NOT part of the protected Order payload: the link is
  /// recorded in the app's own preferences once the node confirms the order
  /// and assigns its real id.
  String? marketplaceListingId;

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
    _closeCreateAnswerSubscription();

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
    _closeCreateAnswerSubscription();
    
    state = state.updateWith(message);
    session.orderId = message.id;
    // Order confirmed (bond locked and published, or no bond): persist for real.
    session.bondPending = false;
    ref.read(sessionNotifierProvider.notifier).saveSession(session);
    // Marketplace escrow purchase: remember which listing this order belongs
    // to. Only a really created order (real id from the node) is linked; an
    // ordinary Add-Order has no listing id and skips this entirely.
    final listingId = marketplaceListingId;
    if (listingId != null && listingId.isNotEmpty && message.id != null) {
      await linkMarketplaceOrderFromRef(
        ref,
        listingId: listingId,
        orderId: message.id!,
      );
    }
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
    // The bond ack and the publication ack still arrive on this requestId;
    // the standing subscription keeps carrying them, so the one-purpose
    // live-only REQ is no longer needed.
    _closeCreateAnswerSubscription();

    state = state.updateWith(message);
    session.orderId = message.id;
    session.bondPending = true;
    ref.read(sessionNotifierProvider.notifier).registerSessionInMemory(session);
    ref.read(navigationProvider.notifier).go('/pay_bond/${message.id!}');
  }

  Future<void> submitOrder(Order order) async {
    // Capture the attempt this call publishes for. A refusal arriving while the
    // publish await runs can replace [attempt] with a retry attempt; this call
    // must not set a timer or touch state for the new one.
    final publishedAttempt = attempt;
    final requestId = publishedAttempt.requestId;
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

      // Step 1 - make the orders REQ for this trade key active first. Anything
      // that fails here is definite: nothing was sent, so the ephemeral session
      // can be dropped and the failure reported to the screen.
      final bool subscribed;
      try {
        subscribed = await ref
            .read(subscriptionManagerProvider)
            .ensureOrdersSubscription();
      } catch (e) {
        await sessionNotifier.deleteSessionByRequestId(requestId);
        rethrow;
      }
      if (!subscribed) {
        await sessionNotifier.deleteSessionByRequestId(requestId);
        throw const PublishNotSentException(
          'Orders subscription is not active',
        );
      }

      // The standing orders filter carries a `since` cursor (last daemon event
      // minus the overlap, or the session start minus the overlap). A create
      // answer is additionally awaited on a live-only (`limit: 0`) REQ for
      // this trade key, like Mostro's daemon-message subscription: the relay
      // then returns no stored events, so no `since` cutoff can drop the
      // genuine reply and replayed history cannot reach the attempt. Its
      // events go into the same orders stream, so decrypt, storage and the
      // `request_id` correlation are unchanged.
      final bool listening;
      try {
        listening = await ref
            .read(subscriptionManagerProvider)
            .subscribeCreateOrderAnswer(session.tradeKey.public);
      } catch (e) {
        await sessionNotifier.deleteSessionByRequestId(requestId);
        rethrow;
      }
      if (!listening) {
        await sessionNotifier.deleteSessionByRequestId(requestId);
        throw const PublishNotSentException(
          'Create-answer subscription is not active',
        );
      }

      // Step 2 - publish. Three outcomes, kept apart on purpose:
      //    - success: arm the answer deadline and wait for the node;
      //    - definite failure (PublishNotSentException or an error before the
      //      send): clean this request's session and rethrow;
      //    - unknown (PublishOutcomeUnknownException: the relay never
      //      acknowledged): the event may have reached the node, so the
      //      session and its request_id correlation stay alive for a bounded
      //      window and a late answer can still settle it. Never republish.
      try {
        await mostroService.submitOrder(message);
      } on PublishOutcomeUnknownException {
        if (!identical(attempt, publishedAttempt) ||
            publishedAttempt.isSettled) {
          logger.w(
            'Publish was not acknowledged after the attempt was already '
            'settled; keeping that outcome',
          );
          return;
        }
        AbstractMostroNotifier.startSessionTimeoutCleanupForRequestId(
          requestId,
          ref,
          timeout: AbstractMostroNotifier.publishOutcomeUnknownWindow,
          onTimeout: publishedAttempt.markTimedOut,
        );
        rethrow;
      } catch (e) {
        // A definite failure: the event never reached a relay. Drop only this
        // request's ephemeral session — and never a session whose attempt
        // already got its answer while this future was completing.
        if (identical(attempt, publishedAttempt) &&
            !publishedAttempt.isSettled) {
          await sessionNotifier.deleteSessionByRequestId(requestId);
          _closeCreateAnswerSubscription();
          rethrow;
        }
        logger.w(
          'Publish failed after the attempt was already settled: $e',
        );
        return;
      }

      // The node can answer as soon as its relay forwards the request, which
      // may be before the relay's OK reaches us. If the attempt was settled
      // while the publish future was completing (handleAnswer already updated
      // the state, persisted the session and navigated), or a retry replaced
      // it, leave that outcome alone and arm no deadline for an answer that
      // already arrived.
      if (!identical(attempt, publishedAttempt) || publishedAttempt.isSettled) {
        return;
      }

      state = state.updateWith(message);

      // The request is on the wire: start the create-answer deadline. Timing
      // out reports the create as unconfirmed (never as a success), and marks
      // the attempt so a refusal arriving after the deadline cannot reopen
      // what the user was told.
      AbstractMostroNotifier.startSessionTimeoutCleanupForRequestId(
        requestId,
        ref,
        onTimeout: publishedAttempt.markTimedOut,
      );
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
    _closeCreateAnswerSubscription();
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
    _closeCreateAnswerSubscription();
    
    // Navigate back to home/order book
    ref.read(navigationProvider.notifier).go('/');
    
    // Invalidate this provider to clean up
    ref.invalidateSelf();
  }
  
  /// Closes the one-purpose live-only REQ opened for this attempt's answer.
  /// Safe when the manager is gone or no REQ was opened.
  void _closeCreateAnswerSubscription() {
    try {
      ref.read(subscriptionManagerProvider).cancelCreateOrderAnswer();
    } catch (e) {
      logger.w('Could not close the create-answer subscription: $e');
    }
  }

  @override
  void dispose() {
    // Cancel timer for requestId when notifier is disposed
    AbstractMostroNotifier.cancelSessionTimeoutCleanupForRequestId(requestId);
    _closeCreateAnswerSubscription();
    super.dispose();
  }
}
