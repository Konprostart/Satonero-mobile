import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:dart_nostr/nostr/model/event/event.dart';
import 'package:dart_nostr/nostr/model/request/filter.dart';
import 'package:dart_nostr/nostr/model/request/request.dart';
import 'package:satonero_mobile/data/models/nostr_event.dart';
import 'package:satonero_mobile/data/repositories/order_repository_interface.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';

const orderEventKind = 38383;
const infoEventKind = 38385;
const orderFilterDurationHours = 48;

/// How old a kind-38385 info event may be and still count as the connected
/// node's current status.
///
/// The node republishes its info event every `publish_mostro_info_interval`
/// (300 s in the shipped daemon config) on the relays it is configured with.
/// A relay the node no longer publishes to keeps one copy forever, and that
/// copy describes an escrow mode, order limits, PoW and protocol version the
/// node may no longer run — reporting it as current would send orders on
/// settings the node does not accept. Generous on purpose: a node restart or a
/// slow relay must not turn into a false "node unavailable".
const mostroInfoMaxAge = Duration(hours: 6);

/// How long a send path waits for the node's kind-38385 info event before
/// falling back to defaults. The info event normally arrives with the initial
/// order subscription; this only bounds a cold start against a slow relay and
/// stays well under the 10s orphan-session cleanup timer.
const mostroInstanceWaitTimeout = Duration(seconds: 3);

class OpenOrdersRepository implements OrderRepository<NostrEvent> {
  final NostrService _nostrService;
  NostrEvent? _mostroInstance;
  Settings _settings;

  final StreamController<List<NostrEvent>> _eventStreamController =
      StreamController.broadcast();

  /// Emits the connected node's kind-38385 info event whenever it is (re)loaded.
  /// Consumers (e.g. the transport resolver in [SubscriptionManager]) listen to
  /// this to react when the node's `protocol_version` becomes known, since the
  /// info event arrives asynchronously after the initial subscription.
  final StreamController<NostrEvent> _mostroInstanceController =
      StreamController.broadcast();
  final Map<String, NostrEvent> _events = {};
  StreamSubscription<NostrEvent>? _subscription;

  /// Polls for NostrService readiness when the repository is built before
  /// init() completes, so the order subscription can be opened once Nostr is up.
  Timer? _initRetryTimer;

  /// Coalesces stream emissions: during a 48 h replay burst every relay copy
  /// used to trigger a full-list emission (and downstream sort/filter).
  static const Duration emitDebounce = Duration(milliseconds: 50);
  Timer? _emitTimer;

  /// Timestamp of the newest event *received* on the current relay set (not
  /// necessarily one that superseded a cached copy — a stale copy carries an
  /// older created_at and cannot move the maximum anyway). While the
  /// in-memory cache survives, a resubscription only needs the window after
  /// this point: kind 38383 is addressable, so any change to an order carries
  /// a newer created_at, and unchanged orders are already cached. Reset
  /// (null) when the cache stops being known-complete: cache cleared, node
  /// switched, or the relay set changed.
  DateTime? _lastEventAt;
  @visibleForTesting
  static const Duration resumeOverlap = Duration(minutes: 10);

  /// Relays that signalled EOSE for the *current* subscription, and whether
  /// that covered every live relay.
  ///
  /// Resuming from [_lastEventAt] is only sound when the replay it was
  /// collected from actually finished. A REQ cancelled mid-replay (a
  /// `reloadData` on foreground resume while the cold-start window is still
  /// streaming) has already set [_lastEventAt] from the first event it saw,
  /// and relays commonly serve stored events newest-first — so the entire
  /// undelivered tail is older than that point and a narrowed window would
  /// drop it permanently. Until EOSE is in, the cold-start lookback applies.
  final Set<String> _eosedRelays = {};
  bool _replayComplete = false;

  /// Watches for relays joining the set. A relay connected after the REQ was
  /// opened carries orders this cache has never seen, so the cache is no
  /// longer complete for the set about to be queried and the next
  /// resubscription must go back to the full lookback. Narrowing without this
  /// would remove the last automatic recovery path for orders that live only
  /// on a late-connected relay (see
  /// docs/architecture/OPEN_ORDERS_38383_MISSING_BUG_REPORT.md).
  StreamSubscription<int>? _relayGenerationSubscription;

  /// Debounce for the re-subscribe a relay generation change triggers. A burst
  /// of relays coming alive at once (a reconnect storm, several kind-10002
  /// relays) must produce one REQ, not one per relay.
  @visibleForTesting
  static Duration relayResubscribeDebounce = const Duration(milliseconds: 350);

  /// Minimum spacing between two on-demand kind-38385 REQs, so the form, the
  /// restore flow and the send paths awaiting the info at once cannot multiply
  /// the REQ on every relay.
  @visibleForTesting
  static Duration infoRequestMinInterval = const Duration(seconds: 2);

  /// Lifetime of the one-shot info REQ's listener.
  @visibleForTesting
  static Duration infoRequestLifetime = const Duration(seconds: 8);

  Timer? _relayResubscribeTimer;
  StreamSubscription<NostrEvent>? _infoRequestSubscription;
  Timer? _infoRequestTimeout;
  DateTime? _lastInfoRequestAt;
  bool _disposed = false;

  static const _initRetryInterval = Duration(milliseconds: 200);
  static const _maxInitRetries = 150; // ~30s before giving up

  NostrEvent? get mostroInstance => _mostroInstance;

  Stream<NostrEvent> get mostroInstanceStream =>
      _mostroInstanceController.stream;

  /// Returns the node's kind-38385 info event, waiting up to [timeout] for it
  /// if it has not arrived yet.
  ///
  /// The info event carries both the PoW difficulty and the `protocol_version`
  /// that selects the outbound transport, so a send issued before it lands
  /// would have to guess both. Guessing the transport wrong is unrecoverable:
  /// the node ignores the envelope it does not speak and nothing retries the
  /// action. Send paths await this instead; a timeout still falls back to the
  /// caller's defaults (PoW 0, [resolveTransport]'s v2 default) so an
  /// unreachable node degrades rather than blocks the UI.
  Future<NostrEvent?> awaitMostroInstance({
    Duration timeout = mostroInstanceWaitTimeout,
  }) async {
    final cached = _mostroInstance;
    if (cached != null) return cached;
    if (_mostroInstanceController.isClosed) return null;

    // Nothing cached: ask the connected relays for it now instead of waiting
    // for a copy the standing subscription may never receive (the relay it
    // reached can be refusing new connections while another one serves the
    // node). A timeout still returns null so the caller degrades instead of
    // blocking the form.
    _requestFreshMostroInfo();

    try {
      return await _mostroInstanceController.stream.first.timeout(timeout);
    } on TimeoutException {
      logger.w(
        'Mostro instance info did not arrive within '
        '${timeout.inSeconds}s; proceeding with defaults',
      );
      return null;
    } catch (e) {
      logger.w('Failed while waiting for Mostro instance info: $e');
      return null;
    }
  }

  OpenOrdersRepository(this._nostrService, this._settings) {
    _relayGenerationSubscription =
        _nostrService.relayGenerationStream.listen((generation) {
      if (_disposed) return;
      if (_lastEventAt != null || _replayComplete) {
        logger.i('Relay set changed; order cache is no longer known complete '
            'for it, falling back to the cold-start lookback');
      }
      _lastEventAt = null;
      _replayComplete = false;
      // A relay that just came alive - first connect, a recovered handshake
      // after the relay refused one (HTTP 503), or a relay added from the
      // node's kind-10002 list - has no REQ on its socket: dart_nostr sends a
      // REQ only to the sockets registered at subscription time and never
      // replays it. Without re-issuing, the node's info event and its orders
      // never arrive over the new relay, and the create-order form stays
      // blocked until the app restarts. Debounced so one reconnect produces
      // one REQ.
      _scheduleResubscribe(generation);
    });
    // Subscribe to orders and initialize data
    _subscribeToOrders();
    // Immediately emit current (possibly empty) cache so UI doesn't remain in loading state
    _emitEvents();
  }

  /// Subscribes to events matching the given filter.
  void _subscribeToOrders() {
    _subscription?.cancel();
    _initRetryTimer?.cancel();

    // The repository can be built before NostrService.init() completes (the
    // provider build races with app initialization). Subscribing while Nostr is
    // uninitialized throws and poisons the cached provider, so defer until it is
    // ready instead.
    if (!_nostrService.isInitialized) {
      logger.i('Nostr not initialized yet; deferring order subscription');
      _scheduleSubscribeWhenReady();
      return;
    }

    // No daemon selected yet: issue no REQ at all. Without this guard the
    // repository would subscribe with an empty author (or, before the default
    // was removed, to the upstream daemon) on every cold start.
    if (_settings.mostroPublicKey.isEmpty) {
      logger.i('No Mostro daemon selected; order subscription deferred');
      return;
    }

    final coldStart =
        DateTime.now().subtract(Duration(hours: orderFilterDurationHours));
    // Only the replay that actually reached EOSE proves the cache covers
    // everything up to _lastEventAt; anything else falls back to coldStart.
    final resume = _replayComplete ? _lastEventAt?.subtract(resumeOverlap) : null;
    _replayComplete = false;
    _eosedRelays.clear();
    // Narrow resume window while the cache is warm; full lookback otherwise.
    final filterTime =
        (resume != null && resume.isAfter(coldStart)) ? resume : coldStart;

    final orderFilter = NostrFilter(
      kinds: [orderEventKind],
      since: filterTime,
      authors: [_settings.mostroPublicKey],
    );

    // The kind-38385 info event carries the node's order limits, pow and
    // protocol_version, and the add-order form needs its `min_order_amount` /
    // `max_order_amount` before it will accept an amount. It is a single
    // addressable event per node, republished on the node's own relays every
    // `publish_mostro_info_interval`, so asking for it with the order lookback
    // window drops it whenever the last publish predates that window — or when
    // a bootstrap relay only holds an old copy. Ask for it without `since` in
    // its own filter so it is always delivered; orders keep the lookback.
    final infoFilter = NostrFilter(
      kinds: [infoEventKind],
      authors: [_settings.mostroPublicKey],
    );

    final request = NostrRequest(
      filters: [orderFilter, infoFilter],
    );

    _subscription =
        _nostrService.subscribeToEvents(request, onEose: _onEose).listen(
      _handleEvent,
      onError: (error) {
        logger.e('Error in order subscription: $error');
      },
    );

    // Ensure listeners receive at least one snapshot right after (re)subscription
    _emitEvents();
  }

  /// Re-issues the subscription after [relayResubscribeDebounce], collapsing a
  /// burst of relays coming alive into a single REQ.
  void _scheduleResubscribe(int generation) {
    _relayResubscribeTimer?.cancel();
    _relayResubscribeTimer = Timer(relayResubscribeDebounce, () {
      _relayResubscribeTimer = null;
      if (_disposed) return;
      logger.i(
        'Relay generation $generation: re-issuing the order and node-info REQ',
      );
      // _subscribeToOrders cancels the previous subscription first, so the
      // re-issued REQ replaces the old one instead of stacking on top of it.
      _subscribeToOrders();
    });
  }

  /// Handles one event delivered by any of the repository's subscriptions (the
  /// standing order one and the on-demand node-info one).
  void _handleEvent(NostrEvent event) {
    if (_disposed) return;
    _recordEventTime(event);
    if (event.type == 'order') {
      final orderId = event.orderId!;
      // Drop duplicate/stale relay copies: kind 38383 is addressable, only
      // the surviving replacement per order id matters.
      final known = _events[orderId];
      if (known != null && !_supersedes(event, known)) {
        return;
      }
      _events[orderId] = event;
      _scheduleEmit();
    } else if (_isNodeInfoEvent(event)) {
      // Kind 38385 is addressable too, and it carries pow, protocolVersion
      // and the order limits: a stale relay copy must not roll those back.
      final knownInstance = _mostroInstance;
      if (knownInstance != null && !_supersedes(event, knownInstance)) {
        return;
      }
      // A copy the node published long ago is not its current status; drop it
      // rather than report it as one (see [mostroInfoMaxAge]).
      if (!_isCurrentInfo(event)) {
        return;
      }
      logger.i('Mostro instance info loaded: $event');
      _mostroInstance = event;
      if (!_mostroInstanceController.isClosed) {
        _mostroInstanceController.add(event);
      }
    }
  }

  /// Asks every relay that is connected right now for the node's kind-38385
  /// info event, once.
  ///
  /// The standing subscription only reaches the relays that were connected when
  /// it was issued; a relay that answered the handshake later (or one that only
  /// holds the event) never sees the REQ, so the info can be missing even
  /// though a reachable relay has it. Rate-limited by [infoRequestMinInterval]
  /// and torn down after [infoRequestLifetime], and the events it yields go
  /// through the same freshness and supersede checks as the standing one.
  void _requestFreshMostroInfo() {
    if (_disposed || !_nostrService.isInitialized) return;
    if (_settings.mostroPublicKey.isEmpty || _mostroInstance != null) return;

    final now = DateTime.now();
    final last = _lastInfoRequestAt;
    if (last != null && now.difference(last) < infoRequestMinInterval) return;
    _lastInfoRequestAt = now;

    final request = NostrRequest(
      filters: [
        NostrFilter(
          kinds: [infoEventKind],
          authors: [_settings.mostroPublicKey],
        ),
      ],
    );

    _infoRequestSubscription?.cancel();
    _infoRequestTimeout?.cancel();
    try {
      _infoRequestSubscription = _nostrService
          .subscribeToEvents(request)
          .listen(_handleEvent, onError: (Object error) {
        logger.e('Error in the on-demand node info subscription: $error');
      });
    } catch (e) {
      logger.w('Could not issue the on-demand node info REQ: $e');
      return;
    }
    _infoRequestTimeout = Timer(infoRequestLifetime, () {
      _infoRequestSubscription?.cancel();
      _infoRequestSubscription = null;
    });
  }

  /// Polls NostrService until it reports initialized, then opens the order
  /// subscription. Bounded so a failed init does not leave a timer running
  /// forever; `reloadData`/`updateSettings` can still re-trigger later.
  void _scheduleSubscribeWhenReady() {
    var attempts = 0;
    _initRetryTimer = Timer.periodic(_initRetryInterval, (timer) {
      attempts++;
      if (_nostrService.isInitialized) {
        timer.cancel();
        _initRetryTimer = null;
        _subscribeToOrders();
      } else if (attempts >= _maxInitRetries) {
        timer.cancel();
        _initRetryTimer = null;
        logger.w(
          'Nostr still not initialized after waiting; order subscription not started',
        );
      }
    });
  }

  /// NIP-01 retention rule for addressable events: the newest `created_at`
  /// wins and, when two copies share the same second, the lexicographically
  /// lower event id does. Relays apply the same rule, so the copy kept here is
  /// the one that actually survives on the relay set rather than whichever
  /// relay happened to answer first.
  static bool _supersedes(NostrEvent candidate, NostrEvent known) {
    final knownAt = known.createdAt;
    if (knownAt == null) return true;
    final candidateAt = candidate.createdAt;
    if (candidateAt == null) return false;
    // compareTo compares the instant only, so a UTC and a local copy of the
    // same second still tie instead of ordering arbitrarily.
    final byTime = candidateAt.compareTo(knownAt);
    if (byTime != 0) return byTime > 0;
    final candidateId = candidate.id;
    final knownId = known.id;
    if (candidateId == null || knownId == null) return false;
    return candidateId.compareTo(knownId) < 0;
  }

  /// Whether [event] is the connected node's own kind-38385 info event.
  ///
  /// The REQ filters on the node's pubkey, but a relay can still hand over an
  /// event it holds under another author (a misconfigured or hostile relay, or
  /// a replay of a different node's info), so the author is checked before the
  /// event can become the node status. Hex pubkeys are compared
  /// case-insensitively: relays echo the `authors` filter in lowercase hex,
  /// while a pubkey typed or pasted in the UI may be uppercase.
  bool _isNodeInfoEvent(NostrEvent event) {
    if (event.kind != infoEventKind) return false;

    final nodePubkey = _settings.mostroPublicKey;
    final author = event.pubkey;
    if (nodePubkey.isEmpty || author.isEmpty) return false;

    return author.toLowerCase() == nodePubkey.toLowerCase();
  }

  /// Whether a kind-38385 copy may be treated as the node's *current* status.
  ///
  /// Only freshness is judged here; among the fresh copies the newest one wins
  /// (see [_supersedes]). An event without a `created_at` cannot be judged and
  /// is dropped, and so is one older than [mostroInfoMaxAge] — it is not
  /// cached, so `mostroInstance` stays empty and the send paths fall back to
  /// their documented defaults rather than using settings the node may no
  /// longer run.
  bool _isCurrentInfo(NostrEvent event) {
    final at = event.createdAt;
    if (at == null) {
      logger.w('Node info event without created_at; ignoring it');
      return false;
    }

    final age = DateTime.now().difference(at);
    if (age > mostroInfoMaxAge) {
      logger.w(
        'Ignoring stale node info from ${event.pubkey} (${age.inHours} h old, '
        'limit ${mostroInfoMaxAge.inHours} h): a relay copy is not the node\'s '
        'current status',
      );
      return false;
    }

    return true;
  }

  /// A relay finished replaying its stored events. Once every live relay has,
  /// the window up to [_lastEventAt] is covered and the next resubscription
  /// may resume from it. If some relay never sends EOSE the flag simply stays
  /// false and the full lookback keeps being used — the safe direction.
  void _onEose(String relay) {
    _eosedRelays.add(relay);
    final live = _nostrService.liveRelayCount;
    if (live > 0 && _eosedRelays.length >= live) {
      _replayComplete = true;
    }
  }

  void _recordEventTime(NostrEvent event) {
    final at = event.createdAt;
    if (at == null) return;
    // A future-dated event (a node clock running ahead) must not advance the
    // watermark: resuming from it would start the window past events that
    // have not been seen. Ignore it rather than clamping to now.
    if (at.isAfter(DateTime.now())) return;
    if (_lastEventAt == null || at.isAfter(_lastEventAt!)) {
      _lastEventAt = at;
    }
  }

  void _emitEvents() {
    _emitTimer?.cancel();
    _emitTimer = null;
    if (!_eventStreamController.isClosed) {
      _eventStreamController.add(_events.values.toList());
    }
  }

  /// Emits once per [emitDebounce] window instead of once per event.
  void _scheduleEmit() {
    _emitTimer ??= Timer(emitDebounce, _emitEvents);
  }

  @override
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _relayGenerationSubscription?.cancel();
    _initRetryTimer?.cancel();
    _emitTimer?.cancel();
    _relayResubscribeTimer?.cancel();
    _relayResubscribeTimer = null;
    _infoRequestSubscription?.cancel();
    _infoRequestSubscription = null;
    _infoRequestTimeout?.cancel();
    _infoRequestTimeout = null;
    _eventStreamController.close();
    _mostroInstanceController.close();
    _events.clear();
  }

  @override
  Future<NostrEvent?> getOrderById(String orderId) {
    return Future.value(_events[orderId]);
  }

  // Stream that immediately emits current cache to every new listener before
  // forwarding live updates.
  Stream<List<NostrEvent>> get eventsStream async* {
    // Emit cached events synchronously.
    yield _events.values.toList();
    // Forward subsequent updates.
    yield* _eventStreamController.stream;
  }

  @override
  Future<void> addOrder(NostrEvent order) {
    _events[order.id!] = order;
    _emitEvents();
    return Future.value();
  }

  @override
  Future<void> deleteOrder(String orderId) {
    _events.remove(orderId);
    _emitEvents();
    return Future.value();
  }

  @override
  Future<List<NostrEvent>> getAllOrders() {
    return Future.value(_events.values.toList());
  }

  @override
  Future<void> updateOrder(NostrEvent order) {
    if (order.id != null && _events.containsKey(order.id)) {
      _events[order.id!] = order;
      _emitEvents();
    }
    return Future.value();
  }

  void updateSettings(Settings settings) {
    if (_settings.mostroPublicKey != settings.mostroPublicKey) {
      logger.i('Mostro instance changed, updating...');
      _settings = settings.copyWith();
      _events.clear();
      _lastEventAt = null;
      _replayComplete = false;
      // Drop the previous node's info so stale data is not reported for the new
      // instance until its kind 38385 is received again.
      _mostroInstance = null;
      _subscribeToOrders();
    } else {
      _settings = settings.copyWith();
    }
  }

  void reloadData() {
    logger.i('Reloading repository data');
    _subscribeToOrders();
    _emitEvents();
  }

  /// Clear in-memory order cache and reload from relays (used during account restore)
  void clearCache() {
    logger.i('Clearing order cache and reloading');
    _events.clear();
    _lastEventAt = null;
    _replayComplete = false;
    _subscribeToOrders(); // Resubscribe to reload orders from relays
  }
}
