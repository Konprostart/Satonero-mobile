import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/features/subscriptions/subscription_manager_provider.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';
import 'package:satonero_mobile/shared/providers/nostr_service_provider.dart';

/// Safety net for relay connectivity.
///
/// Periodically checks whether any relay is alive. When none are (cold start
/// where discovered relays never connect, or every discovered relay dropped at
/// runtime), it engages the defensive bootstrap relays and re-establishes the
/// subscriptions so the app keeps receiving events.
///
/// All recovery is additive (it never disconnects), reusing the proven
/// `subscribeAll()` path. Engaging bootstrap on a false positive only costs an
/// idle socket, so the check is intentionally biased toward acting.
class RelayHealthMonitor {
  final Ref ref;
  Timer? _timer;
  bool _recovering = false;

  /// Exponential backoff between recovery attempts while an outage persists:
  /// each attempt is a full CLOSE+REQ fan-out, and re-running it on every
  /// 6-second tick against relays that stay down is a resubscription storm.
  static const Duration initialBackoff = Config.relayDiscoveryTimeout;
  static const Duration maxBackoff = Duration(minutes: 5);
  Duration _backoff = initialBackoff;
  Duration? _nextAttemptAfter;

  /// Monotonic time source for the backoff deadline. The wall clock is not
  /// usable here: a backward correction (manual change or an NTP sync during
  /// the outage) would park the deadline in the future and suppress recovery
  /// for far longer than [maxBackoff].
  final Stopwatch _elapsed = Stopwatch()..start();

  RelayHealthMonitor(this.ref) {
    _timer = Timer.periodic(Config.relayDiscoveryTimeout, (_) => _check());
    ref.onDispose(() => _timer?.cancel());
  }

  /// Runs a single health check synchronously. Exposed for tests so the
  /// periodic timer does not need to be awaited; [elapsed] injects the
  /// monotonic clock reading.
  @visibleForTesting
  Future<void> checkNow({Duration? elapsed}) => _check(elapsed: elapsed);

  /// Re-arms the backoff so the next check recovers immediately.
  ///
  /// A healthy tick is the only other reset, and it cannot fire while the
  /// outage lasts. After a long stretch in the background with no network the
  /// backoff sits at [maxBackoff], so without this a foreground return with
  /// working network could wait up to five minutes for the safety net to try
  /// again. Called from the foreground transition.
  void resetBackoff() {
    _backoff = initialBackoff;
    _nextAttemptAfter = null;
  }

  /// The relays the service operates. Best-effort: an uninitialized service or
  /// a test double without a stub for the getter must not fail a health tick.
  Set<String> _serviceRelays(NostrService nostrService) {
    try {
      return nostrService.activeRelays;
    } catch (e) {
      logger.d('Active relay set unavailable; using the configured relays: $e');
      return const <String>{};
    }
  }

  /// Backoff for retrying a relay whose WebSocket handshake never completed,
  /// and the monotonic deadline for the next attempt. Its own schedule on
  /// purpose: it runs while the app is otherwise healthy and must not disturb
  /// the outage backoff above.
  Duration _relayRetryBackoff = Config.relayConnectRetryInitialBackoff;
  Duration? _nextRelayRetryAfter;

  /// Re-attempts the handshake of every relay the service could not connect,
  /// doubling the delay between attempts up to the cap; the schedule resets
  /// once nothing is unreachable.
  ///
  /// Best-effort by construction: a test double without stubs for the relay
  /// retry surface must not fail a health tick.
  Future<void> _retryUnreachableRelays(
    NostrService nostrService,
    Duration tick,
  ) async {
    try {
      final unreachable = nostrService.unreachableRelays;
      if (unreachable.isEmpty) {
        _relayRetryBackoff = Config.relayConnectRetryInitialBackoff;
        _nextRelayRetryAfter = null;
        return;
      }
      if (_nextRelayRetryAfter != null && tick < _nextRelayRetryAfter!) return;

      _nextRelayRetryAfter = tick + _relayRetryBackoff;
      final doubled = _relayRetryBackoff * 2;
      _relayRetryBackoff = doubled > Config.relayConnectRetryMaxBackoff
          ? Config.relayConnectRetryMaxBackoff
          : doubled;

      logger.i('Still no handshake from ${unreachable.join(', ')}; retrying');
      await nostrService.retryUnreachableRelays();
    } catch (e) {
      logger.d('Handshake retry skipped: $e');
    }
  }

  Future<void> _check({Duration? elapsed}) async {
    if (_recovering) return;

    final nostrService = ref.read(nostrServiceProvider);
    if (!nostrService.isInitialized) return;

    final tick = elapsed ?? _elapsed.elapsed;

    // A relay whose handshake never completed is retried here, with its own
    // backoff, whether or not the app still has a live relay: the failure is
    // invisible to the service (see [NostrService.unreachableRelays]) and the
    // outage branch below reaches for the bootstrap relays instead of the ones
    // that failed. Without this, a relay that started answering again would
    // only be picked up on the next app start.
    await _retryUnreachableRelays(nostrService, tick);

    // Only relays from the operating set count as healthy: the user's saved
    // relays plus the relays the service actually operates (that list completed
    // with the node's relay pair). The service's set has to be part of this —
    // a fresh install saves only the primary relay, so while the primary
    // refuses new handshakes (HTTP 503) the fallback the service adds is the
    // relay keeping the node reachable; ignoring it would report an outage and
    // churn subscriptions on every tick. A live bootstrap-only socket still
    // must not mask a dead operating layer, which is why the bootstrap set
    // itself is not consulted here.
    final operatingRelays = <String>{
      ...ref.read(settingsProvider).relays,
      ..._serviceRelays(nostrService),
    };
    final hasLiveOperatingRelay =
        nostrService.connectedRelays.any(operatingRelays.contains);
    if (hasLiveOperatingRelay) {
      // Healthy: arm the next outage for an immediate first attempt. Note this
      // exit is unreachable while `settings.relays` is empty (cold start before
      // kind-10002 discovery): there is no operating relay to be alive, so the
      // backoff only grows. That is why [resetBackoff] exists.
      resetBackoff();
      return;
    }

    if (_nextAttemptAfter != null && tick < _nextAttemptAfter!) return;
    _nextAttemptAfter = tick + _backoff;
    final doubled = _backoff * 2;
    _backoff = doubled > maxBackoff ? maxBackoff : doubled;

    _recovering = true;
    try {
      logger.w('No live operating relay; engaging bootstrap relays');
      await nostrService.ensureBootstrapConnectivity();

      // Re-issue subscriptions so they reach the newly connected relays
      // (additive init does not replay REQs to relays added afterwards).
      final subscriptionManager = ref.read(subscriptionManagerProvider);
      subscriptionManager.subscribeAll();

      // Re-establish relay-list discovery so the app can recover its relays.
      final mostroPubkey = ref.read(settingsProvider).mostroPublicKey;
      if (mostroPubkey.isNotEmpty) {
        subscriptionManager.subscribeToMostroRelayList(mostroPubkey);
      }
    } catch (e, stackTrace) {
      logger.e('Relay health recovery failed',
          error: e, stackTrace: stackTrace);
    } finally {
      _recovering = false;
    }
  }
}

final relayHealthMonitorProvider = Provider<RelayHealthMonitor>(
  (ref) => RelayHealthMonitor(ref),
);
