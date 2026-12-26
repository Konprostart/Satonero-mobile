import 'dart:async';

import 'package:collection/collection.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/foundation.dart';
import 'package:dart_nostr/nostr/model/ease.dart';
import 'package:dart_nostr/nostr/model/ok.dart';
import 'package:dart_nostr/nostr/model/relay_informations.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/data/models/order.dart';
import 'package:satonero_mobile/data/models/enums/order_type.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/services/deep_link_service.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';

/// A publish attempt that definitely did not leave the device: the request
/// never reached a relay (Nostr not initialised, empty relay list, or the
/// create flow's preparation failed first). A caller may clean up after it.
class PublishNotSentException implements Exception {
  const PublishNotSentException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A publish attempt whose delivery outcome is unknown.
///
/// The send timed out waiting for a relay OK. `Future.timeout` does not cancel
/// the original send, so the event may already have reached the node: this is
/// not a confirmed failure. Callers keep the session and the `request_id`
/// correlation alive for a bounded window and must never republish on it.
class PublishOutcomeUnknownException implements Exception {
  const PublishOutcomeUnknownException([this.eventId]);

  final String? eventId;

  @override
  String toString() =>
      'PublishOutcomeUnknownException(${eventId ?? 'unknown event'})';
}

class NostrService {
  Settings? _settings;
  final Nostr _nostr = Nostr.instance;

  bool _isInitialized = false;

  /// Relays from which we have received data (proven alive). Maintained from
  /// the relay connection callbacks; used to detect "no live relay" situations.
  final Set<String> _connectedRelays = {};

  /// Bumped every time a relay transitions to alive: first data after the
  /// initial connect, after a silent socket reconnect (retryOnClose), or from
  /// a relay added later by the kind 10002 sync. dart_nostr sends a REQ only
  /// to the sockets registered at subscription time and never replays it on
  /// reconnect, so each bump means some relay may be missing the app's open
  /// subscriptions until they are re-issued.
  int _relayGeneration = 0;
  final StreamController<int> _relayGenerationController =
      StreamController<int>.broadcast();

  /// Per-relay probes waiting for a dropped socket to come back. A relay with
  /// no REQs sends nothing, so `onRelayListening` alone can never observe the
  /// reconnect this class exists to repair — the registry has to be polled.
  final Map<String, Timer> _reconnectProbes = {};

  /// How often a dropped relay is polled for reconnection, and for how many
  /// attempts before giving up. dart_nostr makes one immediate reconnect
  /// attempt per drop (bounded by [Config.relayConnectionTimeout]), so a
  /// probe outliving that window can never observe a success; longer outages
  /// are covered by the relay health monitor and foreground resume.
  /// Overridable in tests.
  @visibleForTesting
  Duration reconnectProbeInterval = const Duration(seconds: 2);
  static const int _maxReconnectProbes = 10; // 20 s per drop

  /// Test seam for the socket-open check, which otherwise reads the global
  /// [Nostr.instance] registry.
  @visibleForTesting
  bool Function(String relayUrl)? relaySocketProbeOverride;

  NostrService();

  /// Safe getter for settings with fallback
  Settings get settings =>
      _settings ??
      Settings(relays: [], fullPrivacyMode: false, mostroPublicKey: '');

  /// Relays currently considered alive (have sent us data since connecting).
  Set<String> get connectedRelays => Set.unmodifiable(_connectedRelays);

  /// Number of relays currently considered alive.
  int get liveRelayCount => _connectedRelays.length;

  /// Monotonic counter of relay come-alive transitions. Part of the
  /// subscription filter identity so a REQ is re-issued when the relay layer
  /// changed even though the filter content did not.
  int get relayGeneration => _relayGeneration;

  /// Emits after every [relayGeneration] bump.
  Stream<int> get relayGenerationStream => _relayGenerationController.stream;

  /// Records [relayUrl] as alive and bumps the generation on the transition
  /// from unknown/disconnected to alive.
  void _markRelayAlive(String relayUrl) {
    if (_connectedRelays.add(relayUrl)) {
      _relayGeneration++;
      if (!_relayGenerationController.isClosed) {
        _relayGenerationController.add(_relayGeneration);
      }
    }
  }

  /// Whether dart_nostr currently holds an open websocket for [relayUrl].
  /// True only after `onConnectionSuccess` re-registered the channel, i.e.
  /// after a reconnect actually completed.
  bool _isRelaySocketOpen(String relayUrl) {
    final override = relaySocketProbeOverride;
    if (override != null) {
      return override(relayUrl);
    }
    try {
      return _nostr.services.relays.nostrRegistry
          .isRelayRegisteredAndConnectedSuccesfully(relayUrl);
    } catch (_) {
      return false;
    }
  }

  /// Polls the registry until the dropped [relayUrl] is connected again, then
  /// marks it alive (bumping [relayGeneration]). An idle reconnected socket
  /// carries no REQs and therefore sends no data, so waiting for
  /// `onRelayListening` would deadlock: the REQ replay is what would produce
  /// the first frame. Bounded so a relay that stays down does not keep a
  /// timer forever.
  @visibleForTesting
  void watchRelayReconnect(String relayUrl) {
    _reconnectProbes.remove(relayUrl)?.cancel();
    var attempts = 0;
    _reconnectProbes[relayUrl] = Timer.periodic(reconnectProbeInterval, (t) {
      attempts++;
      if (_isRelaySocketOpen(relayUrl)) {
        t.cancel();
        _reconnectProbes.remove(relayUrl);
        _markRelayAlive(relayUrl);
      } else if (attempts >= _maxReconnectProbes) {
        t.cancel();
        _reconnectProbes.remove(relayUrl);
        logger.w('Relay $relayUrl did not reconnect; probe abandoned');
      }
    });
  }

  /// Relays to connect to: the configured relays, or the defensive bootstrap
  /// relays as a fail-safe when none are configured (cold start before any kind
  /// 10002 discovery), so init never fails on an empty list.
  ///
  /// A list that names one of [Config.nodeRelays] is completed with the rest of
  /// the pair. A fresh install saves only the primary relay, and while that
  /// relay refuses new WebSocket handshakes (the primary answers them with
  /// HTTP 503 through Cloudflare) the node is reachable through the fallback
  /// alone — connecting to the saved list as-is left the fallback unused and
  /// the node invisible. The saved list is never rewritten here: the user keeps
  /// seeing and editing exactly the relays they configured.
  @visibleForTesting
  static List<String> effectiveRelays(List<String> configured) {
    if (configured.isEmpty) return Config.discoveryRelays;
    if (!configured.any(Config.nodeRelays.contains)) return configured;

    return <String>[
      ...configured,
      ...Config.nodeRelays.where((relay) => !configured.contains(relay)),
    ];
  }

  /// Relays from the active set whose WebSocket handshake never completed.
  ///
  /// dart_nostr's `connectRelay` logs a failed handshake and returns normally
  /// (`shouldIgnoreConnectionException` defaults to true and `init` never
  /// passes it), so nothing throws, `onRelayConnectionError` is never called,
  /// and — because `retryOnError` only applies to the listener that starts
  /// *after* a successful handshake — the relay is never retried. An HTTP 503
  /// on the upgrade request therefore left the app permanently on whichever
  /// relays happened to answer. Recording the failures here makes them visible
  /// and retryable; the retry itself runs through [retryUnreachableRelays],
  /// driven by the relay health monitor, so this service owns no timer that
  /// would have to outlive every widget that built it.
  final Set<String> _unreachableRelays = {};

  /// Runs the reconnect attempt. Overridable in tests, which have no sockets.
  @visibleForTesting
  Future<void> Function(List<String> relays)? relayReconnectOverride;

  /// Relays whose WebSocket handshake has not completed; empty while every
  /// relay in the active set is connected.
  Set<String> get unreachableRelays => Set.unmodifiable(_unreachableRelays);

  /// Relays this service operates: the configured relays completed with the
  /// node's relay pair (see [effectiveRelays]). A consumer deciding whether the
  /// app still has a working relay must use this set rather than the saved
  /// list, or a live fallback relay would look like an outage.
  Set<String> get activeRelays => Set.unmodifiable(settings.relays);

  /// Test seam: behaves as if [init] had just completed with [relays] as the
  /// saved list, then records which of them never completed a handshake,
  /// without opening a socket.
  @visibleForTesting
  void probeRelayHandshakesForTest(List<String> relays) {
    _settings = Settings(
      relays: relays,
      fullPrivacyMode: false,
      mostroPublicKey: '',
    );
    _isInitialized = true;
    _superviseRelayConnectivity(relays);
  }

  /// Records which relays did not complete their handshake during init.
  void _superviseRelayConnectivity(List<String> relays) {
    _unreachableRelays
      ..clear()
      ..addAll(relays.where((relay) => !_isRelaySocketOpen(relay)));
    if (_unreachableRelays.isEmpty) return;

    logger.w(
      'No WebSocket handshake from ${_unreachableRelays.join(', ')}; the relay '
      'health monitor will retry them',
    );
  }

  /// Re-attempts the handshake for the relays that never connected.
  ///
  /// The retry is driven from outside — [RelayHealthMonitor] calls this on its
  /// own tick, with a backoff — because a failed handshake leaves nothing to
  /// react to: no exception, no callback, no socket. dart_nostr skips relays it
  /// already considers connected, so this is additive and never drops a working
  /// connection. A relay that answers is marked alive, which bumps
  /// [relayGeneration] and makes SubscriptionManager replay the open REQs — the
  /// kind-38385 info request included — onto it, so the node recovers by itself
  /// instead of staying blank until the user clears data or reinstalls.
  Future<void> retryUnreachableRelays() async {
    if (!_isInitialized) return;
    final relays = settings.relays;
    if (relays.isEmpty || _unreachableRelays.isEmpty) return;

    logger.i('Retrying the WebSocket handshake with ${relays.length} relay(s)');

    try {
      final reconnect = relayReconnectOverride;
      if (reconnect != null) {
        await reconnect(relays);
      } else {
        await _nostr.services.relays.init(
          relaysUrl: relays,
          connectionTimeout: Config.relayConnectionTimeout,
          shouldReconnectToRelayOnNotice: true,
          retryOnClose: true,
          retryOnError: true,
          onRelayListening: _onRelayListening,
          onRelayConnectionError: _onRelayConnectionError,
          onRelayConnectionDone: _onRelayConnectionDone,
        );
      }
    } catch (e) {
      logger.w('Relay handshake retry failed: $e');
    }

    for (final relay in relays) {
      if (!_isRelaySocketOpen(relay)) continue;
      if (_unreachableRelays.remove(relay)) {
        logger.i('Relay $relay completed its handshake again');
      }
      _markRelayAlive(relay);
    }

    if (_unreachableRelays.isEmpty) {
      logger.i('Every relay in the active set is connected again');
    }
  }

  /// Forgets the recorded handshake failures; used when the service disconnects
  /// from its relays.
  void _clearRelayConnectivityState() => _unreachableRelays.clear();

  void _onRelayListening(
    String relayUrl,
    dynamic receivedData,
    dynamic channel,
  ) {
    // Any data from a relay proves it is alive.
    _markRelayAlive(relayUrl);
    _unreachableRelays.remove(relayUrl);
    if (receivedData is NostrEvent) {
      logger.d('Event from $relayUrl: ${receivedData.id}');
    } else if (receivedData is NostrNotice) {
      logger.i('Notice from $relayUrl: ${receivedData.message}');
    } else if (receivedData is NostrEventOkCommand) {
      logger.d(
        'OK from $relayUrl: ${receivedData.eventId} (accepted: ${receivedData.isEventAccepted})',
      );
    } else if (receivedData is NostrRequestEoseCommand) {
      logger.d(
        'EOSE from $relayUrl for subscription: ${receivedData.subscriptionId}',
      );
    } else if (receivedData is NostrCountResponse) {
      logger.d('Count from $relayUrl: ${receivedData.count}');
    }
  }

  void _onRelayConnectionError(String relay, Object? error, dynamic channel) {
    _connectedRelays.remove(relay);
    _unreachableRelays.add(relay);
    logger.w('Failed to connect to relay $relay: $error');
    // retryOnError reconnects silently; watch for the new socket so the open
    // REQs get replayed onto it. The retry list keeps the relay in the relay
    // health monitor's retry loop while it stays unreachable.
    watchRelayReconnect(relay);
  }

  void _onRelayConnectionDone(String relay, dynamic socket) {
    // Fired when the relay websocket is closed (disconnected).
    _connectedRelays.remove(relay);
    logger.i('Relay disconnected (socket closed): $relay');
    // retryOnClose reconnects silently; watch for the new socket so the open
    // REQs get replayed onto it.
    watchRelayReconnect(relay);
  }

  Future<void> init(Settings settings) async {
    if (!Config.verboseLogging) {
      // dart_nostr ships with logging enabled and builds 2-3 full-payload
      // strings per relay frame for dart:developer.log.
      _nostr.disableLogs();
    }
    final relays = effectiveRelays(settings.relays);
    if (settings.relays.isEmpty) {
      logger.w(
        'No relays configured; falling back to bootstrap relays for discovery',
      );
    }
    final effectiveSettings = settings.copyWith(relays: relays);

    logger.i(
        'Initializing NostrService with relays: ${effectiveSettings.relays}');
    _settings = effectiveSettings;

    try {
      await _nostr.services.relays.init(
        relaysUrl: effectiveSettings.relays,
        connectionTimeout: Config.relayConnectionTimeout,
        shouldReconnectToRelayOnNotice: true,
        retryOnClose: true,
        retryOnError: true,
        onRelayListening: _onRelayListening,
        onRelayConnectionError: _onRelayConnectionError,
        onRelayConnectionDone: _onRelayConnectionDone,
      );

      // dart_nostr reports a failed handshake to nobody (see
      // [_unreachableRelays]), so the service records and retries it.
      _superviseRelayConnectivity(effectiveSettings.relays);

      // Relays that just connected for the first time (cold start, or added
      // later by the kind 10002 sync via additive init) also start with no
      // REQs on their socket; watching them bumps the generation once the
      // registry confirms the connection.
      for (final relay in effectiveSettings.relays) {
        if (!_connectedRelays.contains(relay)) {
          watchRelayReconnect(relay);
        }
      }

      _isInitialized = true;
      logger.i(
        'NostrService initialized successfully with ${effectiveSettings.relays.length} relays',
      );
    } catch (e) {
      _isInitialized = false;
      logger.e('Failed to initialize NostrService: $e');
      rethrow;
    }
  }

  Future<void> updateSettings(Settings newSettings) async {
    // Compare the relay sets this service operates, not the raw saved lists:
    // completing the node's relay pair (see [effectiveRelays]) means two
    // different saved lists can map to the same active set, and re-connecting
    // for that is pointless churn. The saved settings stay the user's own.
    final requestedRelays = effectiveRelays(newSettings.relays);
    if (!ListEquality().equals(settings.relays, requestedRelays)) {
      logger.i(
        'Updating relays from ${settings.relays} to ${newSettings.relays}',
      );

      if (newSettings.relays.isEmpty) {
        logger.w('Warning: Attempting to update with empty relay list');
        return;
      }

      // Additive init: dart_nostr skips already-connected relays, so existing
      // connections and active subscriptions remain untouched. Only new relays
      // get connected. _isInitialized stays true throughout.
      final previousSettings = _settings;
      try {
        await init(newSettings);
        logger.i('Successfully added new relays: ${newSettings.relays}');
      } catch (e) {
        // init() failed on new relays but existing connections are still live.
        // Restore previous settings and keep the service operational.
        logger.w(
          'Failed to connect to new relays, current relays remain active: $e',
        );
        _settings = previousSettings;
        _isInitialized = true;
      }
    } else {
      logger.d('Relay list unchanged, skipping update');
    }
  }

  Future<RelayInformations?> getRelayInfo(String relayUrl) async {
    return await Nostr.instance.services.relays.relayInformationsDocumentNip11(
      relayUrl: relayUrl,
    );
  }

  Future<void> publishEvent(NostrEvent event) async {
    if (!_isInitialized) {
      throw const PublishNotSentException(
        'Cannot publish event: Nostr is not initialized. Call init() first.',
      );
    }

    // Defensive check: ensure relay list is not empty
    if (settings.relays.isEmpty) {
      throw const PublishNotSentException(
        'Cannot publish event: No relays configured. Please add at least one relay.',
      );
    }

    try {
      logger.i('Publishing event ${event.id} to relays: ${settings.relays}');

      await guardedPublish(
        () => _nostr.services.relays.sendEventToRelaysAsync(
          event,
          timeout: Config.nostrOperationTimeout,
        ),
      );

      logger.i('Successfully published event ${event.id}');
    } catch (e) {
      logger.w('Failed to publish event ${event.id}: $e');

      // If it's the empty relay list assertion error, provide better context
      if (e.toString().contains('relaysUrl.isNotEmpty')) {
        throw PublishNotSentException(
          'Cannot publish event: Relay list is empty or not properly initialized. Current relays: ${settings.relays}',
        );
      }

      rethrow;
    } finally {
      // dart_nostr registers one OK callback per relay for this event id and
      // never removes them; once our publish attempt is over they are useless.
      discardPublishCallbacks(event.id);
    }
  }

  /// Drops the OK callbacks dart_nostr registered for [eventId] on every relay.
  ///
  /// `okCommandCallBacks` is only cleared as a whole (`clear()`), never per
  /// event: a published event whose OK arrives from one relay keeps the
  /// callbacks of the other relays forever, and an event that never gets an OK
  /// keeps all of them. Nothing reads them after our publish attempt ends, so
  /// they are removed here instead of growing for the app's lifetime. Does not
  /// touch the library itself.
  @visibleForTesting
  void discardPublishCallbacks(String? eventId) {
    if (eventId == null) return;
    try {
      final callbacks = _nostr.services.relays.nostrRegistry.okCommandCallBacks;
      callbacks.removeWhere((_, byEvent) {
        byEvent.remove(eventId);
        return byEvent.isEmpty;
      });
    } catch (e) {
      logger.d('Could not discard OK callbacks for $eventId: $e');
    }
  }

  /// Runs dart_nostr's `sendEventToRelaysAsync` in a guarded zone and exposes
  /// its result (or error) as a future.
  ///
  /// That method schedules `Future.delayed(timeout, () { throw
  /// TimeoutException(...) })` and never listens to it, so when no relay sends
  /// an OK the throw surfaces as an *unhandled* async error in the zone the
  /// call was made from. Running the call in a guarded zone logs that stray
  /// error instead of letting it escape; it carries no delivery verdict —
  /// `MostroService.publishTimeout` decides the outcome of the publish. No
  /// other Nostr operation runs in this zone.
  @visibleForTesting
  Future<NostrEventOkCommand> guardedPublish(
    Future<NostrEventOkCommand> Function() send, {
    void Function(Object error)? onStrayError,
  }) {
    final completer = Completer<NostrEventOkCommand>();
    runZonedGuarded(() {
      Future<NostrEventOkCommand>.sync(send).then(
        (value) {
          if (!completer.isCompleted) completer.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          if (!completer.isCompleted) completer.completeError(error, stack);
        },
      );
    }, (error, stack) {
      onStrayError?.call(error);
      logger.w(
        'Ignoring a stray dart_nostr publish timer error: $error',
      );
    });
    return completer.future;
  }

  Future<List<NostrEvent>> fetchEvents(
    NostrFilter filter, {
    List<String>? specificRelays,
  }) async {
    if (!_isInitialized) {
      throw Exception('Nostr is not initialized. Call init() first.');
    }

    // If specific relays are provided, use the relay-specific fetching logic
    if (specificRelays != null && specificRelays.isNotEmpty) {
      return await _fetchFromSpecificRelays(filter, specificRelays);
    }

    // Default behavior: use all configured relays
    final request = NostrRequest(filters: [filter]);
    return await _nostr.services.relays.startEventsSubscriptionAsync(
      request: request,
      timeout: Config.nostrOperationTimeout,
    );
  }

  /// Opens a REQ. [onEose] fires once per relay that finishes replaying its
  /// stored events, which is the only signal that a replay is complete —
  /// callers that resume from a cursor need it to know the gap was covered.
  Stream<NostrEvent> subscribeToEvents(
    NostrRequest request, {
    void Function(String relay)? onEose,
  }) {
    if (!_isInitialized) {
      throw Exception('Nostr is not initialized. Call init() first.');
    }

    final subscription = _nostr.services.relays.startEventsSubscription(
      request: request,
      onEose: onEose == null ? null : (relay, _) => onEose(relay),
    );

    return subscription.stream;
  }

  Future<void> disconnectFromRelays() async {
    _clearRelayConnectivityState();
    if (!_isInitialized) return;

    await _nostr.services.relays.disconnectFromRelays();
    _isInitialized = false;
    logger.i('Disconnected from all relays');
  }

  /// Connects the defensive bootstrap relays without dropping any existing
  /// connection (additive init). Idempotent: returns early when they are
  /// already part of the active relay set. Used as a fallback to keep relay
  /// discovery possible when no discovered relay is reachable.
  Future<void> ensureBootstrapConnectivity() async {
    final current = settings.relays;
    final merged = {...current, ...Config.discoveryRelays}.toList();

    if (ListEquality().equals(current, merged)) {
      logger.d('Bootstrap relays already part of the active relay set');
      return;
    }

    logger.i(
      'Bootstrap: connecting to defensive relays: ${Config.discoveryRelays}',
    );
    await updateSettings(settings.copyWith(relays: merged));
  }

  bool get isInitialized => _isInitialized;

  Future<NostrKeyPairs> generateKeyPair() async {
    final keyPair = NostrUtils.generateKeyPair();
    return keyPair;
  }

  NostrKeyPairs generateKeyPairFromPrivateKey(String privateKey) {
    return NostrUtils.generateKeyPairFromPrivateKey(privateKey);
  }

  String getMostroPubKey() {
    return settings.mostroPublicKey;
  }

  Future<NostrEvent> createNIP59Event(
    String content,
    String recipientPubKey,
    String senderPrivateKey, {
    int difficulty = 0,
  }) async {
    if (!_isInitialized) {
      throw Exception('Nostr is not initialized. Call init() first.');
    }

    return NostrUtils.createNIP59Event(
      content,
      recipientPubKey,
      senderPrivateKey,
      difficulty: difficulty,
    );
  }

  Future<NostrEvent> decryptNIP59Event(
    NostrEvent event,
    String privateKey,
  ) async {
    if (!_isInitialized) {
      throw Exception('Nostr is not initialized. Call init() first.');
    }

    return NostrUtils.decryptNIP59Event(event, privateKey);
  }

  Future<String> createRumor(
    NostrKeyPairs senderKeyPair,
    String wrapperKey,
    String recipientPubKey,
    String content,
  ) async {
    return NostrUtils.createRumor(
      senderKeyPair,
      wrapperKey,
      recipientPubKey,
      content,
    );
  }

  Future<String> createSeal(
    NostrKeyPairs senderKeyPair,
    String wrapperKey,
    String recipientPubKey,
    String encryptedContent,
  ) async {
    return NostrUtils.createSeal(
      senderKeyPair,
      wrapperKey,
      recipientPubKey,
      encryptedContent,
    );
  }

  Future<NostrEvent> createWrap(
    NostrKeyPairs wrapperKeyPair,
    String sealedContent,
    String recipientPubKey,
  ) async {
    return NostrUtils.createWrap(
      wrapperKeyPair,
      sealedContent,
      recipientPubKey,
    );
  }

  void unsubscribe(String id) {
    if (!_isInitialized) {
      throw Exception('Nostr is not initialized. Call init() first.');
    }

    _nostr.services.relays.closeEventsSubscription(id);
  }

  /// Fetches an event by its ID from specified relays or default relays
  /// Returns an Order if the event is a valid NIP-69 order, null otherwise
  Future<Order?> fetchEventById(
    String eventId, [
    List<String>? specificRelays,
  ]) async {
    if (!_isInitialized) {
      throw Exception('Nostr is not initialized. Call init() first.');
    }

    try {
      logger.i('Fetching event with ID: $eventId');

      // Create filter to fetch the specific event
      final filter = NostrFilter(
        ids: [eventId],
        kinds: [38383], // NIP-69 order events
      );

      List<NostrEvent> events;

      if (specificRelays != null && specificRelays.isNotEmpty) {
        // Temporarily connect to specific relays for fetching
        events = await _fetchFromSpecificRelays(filter, specificRelays);
      } else {
        // Use default relays
        events = await fetchEvents(filter);
      }

      if (events.isEmpty) {
        logger.w('No event found with ID: $eventId');
        return null;
      }

      // Find the event with the exact ID
      final event = events.firstWhere(
        (e) => e.id == eventId,
        orElse: () => throw StateError('Event not found'),
      );

      // Validate it's a proper order event
      if (event.kind != 38383) {
        logger.w('Event $eventId is not an order event (kind: ${event.kind})');
        return null;
      }

      // Check if it's from a valid Mostro instance
      if (event.pubkey != settings.mostroPublicKey) {
        logger.w('Event $eventId is not from the configured Mostro instance');
        return null;
      }

      logger.i('Successfully found order event: ${event.id}');
      return Order.fromEvent(event);
    } catch (e) {
      logger.e('Error fetching event by ID: $e');
      return null;
    }
  }

  /// Fetches order information from an event by extracting the 'd' tag (order ID) and 'k' tag (order type)
  /// This is specifically for deep link handling where the mostro: URL provides order information
  Future<OrderInfo?> fetchOrderInfoByEventId(
    String eventId, [
    List<String>? specificRelays,
  ]) async {
    try {
      logger.i('Fetching order ID from event: $eventId');

      final filter = NostrFilter(
        ids: [eventId],
        kinds: [38383], // NIP-69 order events
      );

      List<NostrEvent> events;

      if (specificRelays != null && specificRelays.isNotEmpty) {
        // Temporarily connect to specific relays for fetching
        events = await _fetchFromSpecificRelays(filter, specificRelays);
      } else {
        // Use default relays
        events = await fetchEvents(filter);
      }

      if (events.isEmpty) {
        logger.w('No event found with ID: $eventId');
        return null;
      }

      // Find the event with the exact ID
      final event = events.firstWhere(
        (e) => e.id == eventId,
        orElse: () => throw StateError('Event not found'),
      );

      // Validate it's a proper order event
      if (event.kind != 38383) {
        logger.w('Event $eventId is not an order event (kind: ${event.kind})');
        return null;
      }

      // Check if it's from a valid Mostro instance
      if (event.pubkey != settings.mostroPublicKey) {
        logger.w('Event $eventId is not from the configured Mostro instance');
        return null;
      }

      // Extract the order ID from the 'd' tag
      final dTag = event.tags
          ?.where((tag) => tag.isNotEmpty && tag[0] == 'd')
          .map((tag) => tag.length > 1 ? tag[1] : null)
          .where((value) => value != null)
          .cast<String>()
          .firstOrNull;

      if (dTag == null || dTag.isEmpty) {
        logger.w('Event $eventId does not contain a valid d tag');
        return null;
      }

      // Extract the order type from the 'k' tag
      final kTag = event.tags
          ?.where((tag) => tag.isNotEmpty && tag[0] == 'k')
          .map((tag) => tag.length > 1 ? tag[1] : null)
          .where((value) => value != null)
          .cast<String>()
          .firstOrNull;

      if (kTag == null || kTag.isEmpty) {
        logger.w('Event $eventId does not contain a valid k tag (order type)');
        return null;
      }

      OrderType orderType;
      try {
        orderType = OrderType.fromString(kTag);
      } catch (e) {
        logger.w('Event $eventId contains invalid order type: $kTag');
        return null;
      }

      logger.i(
        'Successfully extracted order info - ID: $dTag, Type: ${orderType.value} from event: $eventId',
      );
      return OrderInfo(orderId: dTag, orderType: orderType);
    } catch (e) {
      logger.e('Error fetching order ID from event: $e');
      return null;
    }
  }

  /// Fetches events from specific relays temporarily
  Future<List<NostrEvent>> _fetchFromSpecificRelays(
    NostrFilter filter,
    List<String> relays,
  ) async {
    // Capture the FULL settings snapshot before mutating. The `settings`
    // getter reads the live, mutated value, so restoring from it (as the old
    // code did) was a no-op that leaked the temporary relays into the active
    // set forever. Restoring from this snapshot puts the exact prior relay
    // list back.
    final originalSettings = settings;
    try {
      final originalRelays = List<String>.from(originalSettings.relays);

      // Temporarily add specific relays if not already present
      final allRelays = <String>{...originalRelays, ...relays}.toList();

      if (!ListEquality().equals(originalRelays, allRelays)) {
        logger.i('Temporarily connecting to additional relays: $relays');

        await updateSettings(originalSettings.copyWith(relays: allRelays));

        // Fetch the events
        final events = await fetchEvents(filter);

        // Restore original relays
        await updateSettings(originalSettings);

        return events;
      } else {
        // No new relays to add, use normal fetch
        return await fetchEvents(filter);
      }
    } catch (e) {
      logger.e('Error fetching from specific relays: $e');
      // Ensure we restore original settings even on error
      try {
        await updateSettings(originalSettings);
      } catch (restoreError) {
        logger.e('Failed to restore original relay settings: $restoreError');
      }
      rethrow;
    }
  }
}
