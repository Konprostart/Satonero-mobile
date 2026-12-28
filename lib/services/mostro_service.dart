import 'dart:async';
import 'dart:convert';
import 'package:collection/collection.dart';
import 'package:dart_nostr/dart_nostr.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/services/chat_cursor_store.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';
import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/data/enums.dart';
import 'package:satonero_mobile/data/models.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/subscriptions/subscription_manager_provider.dart';
import 'package:satonero_mobile/shared/providers.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/features/key_manager/key_manager_provider.dart';
import 'package:satonero_mobile/features/mostro/mostro_instance.dart';
import 'package:satonero_mobile/features/mostro/transport.dart';
import 'package:satonero_mobile/features/cashu/wallet/cashu_wallet_controller.dart';
import 'package:satonero_mobile/features/cashu/cashu_signing.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';

class MostroService {
  final Ref ref;

  /// Upper bound for one publish attempt.
  ///
  /// dart_nostr's `sendEventToRelaysAsync` completes on the first relay's OK
  /// and its future never completes when no relay acknowledges the event —
  /// with no connected relay there is not even a completer to complete. The
  /// await is therefore bounded here. `Future.timeout` does not cancel the
  /// send, so a timeout is classified as [PublishOutcomeUnknownException]: the
  /// event may already have reached the node, even though no relay confirmed
  /// it. It is never treated as a confirmed failure and nothing is republished
  /// automatically.
  @visibleForTesting
  static Duration publishTimeout = Config.nostrOperationTimeout;

  Settings _settings;
  StreamSubscription<NostrEvent>? _ordersSubscription;

  MostroService(this.ref) : _settings = ref.read(settingsProvider);

  void init() {
    // Cancel any existing subscription to prevent leaks on re-init
    _ordersSubscription?.cancel();

    // Enable Cashu NIP-59 (kind 1059) signature subscription in production.
    ref.read(subscriptionManagerProvider).cashuSignaturesSubscriptionEnabled = true;

    // Subscribe to the orders stream from SubscriptionManager
    // The SubscriptionManager will automatically manage subscriptions based on SessionNotifier changes
    _ordersSubscription = ref
        .read(subscriptionManagerProvider)
        .orders
        .listen(
          _onData,
          onError: (error, stackTrace) {
            logger.e(
              'Error in orders subscription',
              error: error,
              stackTrace: stackTrace,
            );
          },
          cancelOnError: false,
        );
  }

  void dispose() {
    _ordersSubscription?.cancel();
    logger.i('MostroService disposed');
  }

  //IMPORTANT : The app always use trade index 1 for restore-related messages
  // When subscribtions are created from restore process for real orders, restore related messages may be avoided
  bool _isRestorePayload(Map<String, dynamic> json) {
    // Check if this is a restore-specific payload that should be ignored
    // These payloads are only used during restore process via temporary trade key

    // Safely get wrapper and validate it's a Map
    final wrapper = json['restore'] ?? json['order'];
    if (wrapper == null) return false;
    if (wrapper is! Map<String, dynamic>) return false;

    // Safely get payload and validate it's a Map
    final payloadValue = wrapper['payload'];
    if (payloadValue == null) return false;
    if (payloadValue is! Map<String, dynamic>) return false;

    final payload = payloadValue;

    // RestoreData: has 'restore_data' wrapper with 'orders' and 'disputes' arrays
    if (payload.containsKey('restore_data')) {
      return true;
    }

    // LastTradeIndexResponse: has 'trade_index' field
    if (payload.containsKey('trade_index')) {
      return true;
    }

    // OrdersResponse: has 'orders' array with OrderDetail objects
    // OrderDetail has buyer_trade_pubkey/seller_trade_pubkey fields
    if (payload.containsKey('orders')) {
      final ordersValue = payload['orders'];

      // Validate orders is a List
      if (ordersValue is! List) return false;

      // Check first element if list is not empty
      if (ordersValue.isNotEmpty) {
        final firstOrderValue = ordersValue[0];

        // Validate first element is a Map
        if (firstOrderValue is! Map<String, dynamic>) return false;

        // Check for restore-specific fields
        if (firstOrderValue.containsKey('buyer_trade_pubkey') ||
            firstOrderValue.containsKey('seller_trade_pubkey')) {
          return true;
        }
      }
    }

    return false;
  }

  /// Event ids currently inside [_onData], so copies of the same event racing
  /// in from several relays don't get processed twice while the durable
  /// marker below is not yet written.
  final Set<String> _inFlightEventIds = <String>{};

  /// Durably marks [event] as fully handled. Written only AFTER processing
  /// completes (or the event is conclusively not for this consumer): the
  /// background service suppresses its push notification for any id present
  /// in this store, and a reservation written *before* processing poisoned
  /// the event forever when the first attempt failed mid-way (session not
  /// loaded yet, decrypt error, process death between the reservation and the
  /// message write) — the daemon's message then never notified, was skipped
  /// by every later replay, and the order sat at a stale status across
  /// restarts.
  Future<void> _markEventProcessed(NostrEvent event) async {
    final eventId = event.id!;
    await ref.read(eventStorageProvider).putItem(eventId, {
      'id': eventId,
      'created_at': event.createdAt!.millisecondsSinceEpoch ~/ 1000,
    });
    // Only once the durable marker is written may the cursor move: a failed
    // putItem leaves the event unmarked, and a cursor advanced past it would
    // drop it from every later replay.
    _advanceOrdersCursor(event);
  }

  /// Events seen but deliberately left unmarked (no matching session yet, or
  /// a failure mid-processing), keyed by id. They still need replaying, so
  /// the shared node cursor must not move past the oldest of them.
  final Map<String, DateTime> _retryableEvents = <String, DateTime>{};

  /// How long an unmarked event holds the cursor back. Bounded so an event
  /// that can never be processed (a trade key whose session is gone) cannot
  /// freeze the cursor — and with it the replay window — forever.
  static const _retryHoldWindow = Duration(hours: 1);

  /// Records an event that was not marked processed, so [_advanceOrdersCursor]
  /// keeps the replay window covering it.
  void _holdEventForRetry(NostrEvent event) {
    if (event.kind != 14 || event.id == null || event.createdAt == null) return;
    _pruneExpiredHolds();
    _retryableEvents[event.id!] = event.createdAt!;
  }

  /// Drops holds older than [_retryHoldWindow]. Runs on both the hold and the
  /// advance path: pruning only when an event is accepted would let the map
  /// grow unpruned through a run in which every event is held.
  void _pruneExpiredHolds() {
    _retryableEvents.removeWhere(
      (_, at) => at.isBefore(DateTime.now().subtract(_retryHoldWindow)),
    );
  }

  /// Ids currently holding the cursor back.
  @visibleForTesting
  Set<String> get debugHeldEventIds => _retryableEvents.keys.toSet();

  /// Advances the orders `since` cursor for a processed event.
  ///
  /// Only kind 14 counts: the cursor feeds the NIP-44 filter, and gift wrap
  /// (1059) timestamps are randomized, so letting them move it would push
  /// `since` past kind-14 messages once the node switches transport.
  ///
  /// The cursor is a contiguous watermark: it never moves past an event still
  /// awaiting a retry, otherwise one trade's newer response would evict
  /// another trade's older, still-unprocessed one from the replay window.
  void _advanceOrdersCursor(NostrEvent event) {
    _retryableEvents.remove(event.id);
    if (event.kind != 14) return;
    final accepted = event.createdAt!;
    _pruneExpiredHolds();
    final blocked = _retryableEvents.values.any((at) => !at.isAfter(accepted));
    if (blocked) return;
    unawaited(
      ref
          .read(ordersCursorStoreProvider)
          .advance(_settings.mostroPublicKey, accepted),
    );
  }

  Future<void> _onData(NostrEvent event) async {
    final eventId = event.id!;
    if (!_inFlightEventIds.add(eventId)) return;
    try {
      await _processEvent(event);
    } finally {
      _inFlightEventIds.remove(eventId);
    }
  }

  Future<void> _processEvent(NostrEvent event) async {
    final eventStore = ref.read(eventStorageProvider);

    if (await eventStore.hasItem(event.id!)) return;

    final sessions = ref.read(sessionNotifierProvider);
    final matchingSession = sessions.firstWhereOrNull(
      (s) => s.tradeKey.public == event.recipient,
    );
    if (matchingSession == null) {
      // Deliberately NOT marked processed: the session may simply not exist
      // yet (startup ordering, a child order being linked), and a later
      // replay must be able to retry this event.
      _holdEventForRetry(event);
      logger.w('No matching session found for recipient: ${event.recipient}');
      return;
    }
    final privateKey = matchingSession.tradeKey.private;

    String? senderPubkey;

    try {
      // Transport branch (§5 Phase A): v1 gift wrap (kind 1059) yields an inner
      // rumor whose content is the message tuple; v2 NIP-44 direct (kind 14)
      // decrypts straight to the tuple. Both converge on jsonDecode below.
      String? content;
      String? decryptedId;
      DateTime? eventCreatedAt;
      if (event.kind == 14) {
        content = await NostrUtils.decryptNIP44DirectEvent(
          event,
          privateKey,
          expectedAuthor: _settings.mostroPublicKey,
        );
        eventCreatedAt = event.createdAt;
        senderPubkey = event.pubkey;
      } else {
        final decryptedEvent = await event.unWrap(privateKey);
        content = decryptedEvent.content;
        decryptedId = decryptedEvent.id;
        senderPubkey = decryptedEvent.pubkey;
        // The wrap's created_at is randomized; the rumor's is the real one.
        eventCreatedAt = decryptedEvent.createdAt ?? event.createdAt;
      }

      if (content == null) {
        _holdEventForRetry(event);
        return;
      }

      final result = jsonDecode(content);

      // Cashu Track B: a direct NIP-59 DM carrying seller P2PK release
      // signatures (not a MostroMessage tuple). Validate and persist them.
      if (result is Map<String, dynamic> &&
          result.containsKey('cashu_signatures')) {
        await _handleCashuReleaseSignatures(
          event: event,
          content: content,
          senderPubkey: senderPubkey,
          matchingSession: matchingSession,
        );
        return;
      }

      // Ensure result is a non-empty List before accessing elements
      if (result is! List || result.isEmpty) {
        logger.w('Received empty or invalid payload, skipping');
        await _markEventProcessed(event);
        return;
      }

      // Skip dispute chat DMs — DisputeChatNotifier handles these
      // via its own adminSharedKey subscription. Telegram control replies
      // share the `send-dm` shape but belong to the Telegram service alone.
      if (NostrUtils.isTelegramControl(result[0])) {
        logger.i('Skipping a Telegram control reply in the order pipeline');
        await _markEventProcessed(event);
        return;
      }
      if (NostrUtils.isDmPayload(result[0])) {
        logger.i('Skipping dispute chat message (handled by DisputeChatNotifier)');
        await _markEventProcessed(event);
        return;
      }

      // Skip restore-specific payloads that arrive as historical events due to temporary subscription
      if (result[0] is Map &&
          _isRestorePayload(result[0] as Map<String, dynamic>)) {
        await _markEventProcessed(event);
        return;
      }

      final msg = MostroMessage.fromJson(result[0]);
      // Ordering key for the order's history: the daemon's event time, not
      // the moment this client happened to decrypt it.
      msg.eventCreatedAt = eventCreatedAt?.millisecondsSinceEpoch;

      final messageStorage = ref.read(mostroStorageProvider);

      // Use the inner rumor id if available (v1), otherwise fall back to the
      // original event id. v2 has no inner rumor, so it always falls back.
      final messageKey =
          decryptedId ??
          event.id ??
          'msg_${DateTime.now().millisecondsSinceEpoch}';
      await messageStorage.addMessage(messageKey, msg);
      logger.i(
        'Received DM, Event ID: ${decryptedId ?? event.id} with payload: $content',
      );

      await _maybeLinkChildOrder(msg, matchingSession);

      // Only now is the event durably done: a crash anywhere above leaves it
      // unmarked, so the next replay retries it (addMessage is idempotent —
      // same key, same message).
      await _markEventProcessed(event);
    } catch (e) {
      // Not marked processed: a later replay gets another chance at a
      // transient failure. A permanently undecryptable event costs one
      // decrypt attempt per replay, which the dedup above bounds to one
      // relay copy at a time.
      _holdEventForRetry(event);
      logger.e('Error processing event', error: e);
    }
  }

  /// Handles a direct NIP-59 DM carrying seller Cashu release signatures.
  ///
  /// Validates the sender (must be the seller trade key of the order), the
  /// orderId, and the escrow lock association, then persists the signatures
  /// as a `cashu-pm-signature` message so the buyer UI and redeem flow can
  /// consume them. Duplicate deliveries are ignored.
  Future<void> _handleCashuReleaseSignatures({
    required NostrEvent event,
    required String content,
    required String? senderPubkey,
    required Session matchingSession,
  }) async {
    final orderId = matchingSession.orderId;
    if (orderId == null || orderId.isEmpty) {
      logger.w('Cashu signatures received for session without orderId; holding');
      _holdEventForRetry(event);
      return;
    }

    // Parse signatures.
    CashuSignatures? delivered;
    try {
      delivered = Payload.fromJson(
        jsonDecode(content) as Map<String, dynamic>,
      ) as CashuSignatures;
    } catch (e) {
      logger.w('Invalid CashuSignatures payload: $e');
      await _markEventProcessed(event);
      return;
    }
    if (delivered.signatures.isEmpty) {
      logger.w('Empty CashuSignatures delivery; ignoring');
      await _markEventProcessed(event);
      return;
    }

    final ok = await receiveCashuReleaseSignatures(
      orderId: orderId,
      delivered: delivered,
      senderPubkey: senderPubkey,
    );
    if (ok) {
      await _markEventProcessed(event);
    } else {
      // Validation failed in a way that may be retried later.
      _holdEventForRetry(event);
    }
  }

  /// Links a pending range-order child session to its concrete child order id.
  ///
  /// The trigger is any message carrying an order id, not just the child
  /// new-order confirmation: after a restart (or when the confirmation was
  /// only seen by the background isolate) the first message this notifier sees
  /// for the child trade key can be a later one, and leaving the session
  /// pending would keep the child order out of My Trades. The child trade key
  /// is used by exactly one order, so any id other than the parent's
  /// identifies it.
  Future<void> _maybeLinkChildOrder(
    MostroMessage message,
    Session session,
  ) async {
    final childOrderId = message.id;
    if (childOrderId == null || childOrderId.isEmpty) return;
    if (session.orderId != null || session.parentOrderId == null) return;
    if (childOrderId == session.parentOrderId) return;

    final sessionNotifier = ref.read(sessionNotifierProvider.notifier);
    await sessionNotifier.linkChildSessionToOrderId(
      childOrderId,
      session.tradeKey.public,
    );

    ref.read(orderNotifierProvider(childOrderId).notifier).subscribe();

    logger.i(
      'Linked child order $childOrderId to parent ${session.parentOrderId}',
    );
  }

  Future<Transport> submitOrder(MostroMessage order) => publishOrder(order);

  Future<void> takeBuyOrder(String orderId, int? amount) async {
    final amt = amount != null ? Amount(amount: amount) : null;
    await publishOrder(
      MostroMessage(action: Action.takeBuy, id: orderId, payload: amt),
    );
  }

  Future<void> takeSellOrder(
    String orderId,
    int? amount,
    String? lnAddress,
  ) async {
    final payload = lnAddress != null
        ? PaymentRequest(order: null, lnInvoice: lnAddress, amount: amount)
        : amount != null
        ? Amount(amount: amount)
        : null;

    await publishOrder(
      MostroMessage(action: Action.takeSell, id: orderId, payload: payload),
    );
  }

  /// Submit the seller's 2-of-3 Cashu escrow lock (and optional fee token).
  Future<void> sendCashuEscrow(String orderId, CashuLockProof proof) async {
    await publishOrder(
      MostroMessage(
        action: Action.addCashuEscrow,
        id: orderId,
        payload: proof,
      ),
    );
  }

  /// Seller signs the locked Cashu escrow proof(s) with its trade key and
  /// delivers the resulting P2PK signatures directly to the buyer over a
  /// NIP-59 gift-wrapped DM (no Mostro mediation).
  ///
  /// Returns the collected signatures so callers/tests can inspect them.
  Future<CashuSignatures> signAndSendCashuReleaseSignatures(
    String orderId, {
    CashuLockProof? lock,
    List<String>? proofJsons,
  }) async {
    final session = ref.read(sessionProvider(orderId));
    if (session == null) {
      throw StateError('No session for order $orderId');
    }
    final sellerKey = session.tradeKey.private;
    if (sellerKey.isEmpty) {
      throw StateError('Seller trade key is unavailable');
    }

    // Resolve the lock proof (from history or caller).
    CashuLockProof resolvedLock = lock ?? _lockFromHistory(orderId);
    if (lock == null && resolvedLock.token.isEmpty) {
      // keep going; token may still be empty only in degenerate cases
    }

    final buyerPubkey = resolvedLock.buyerPubkey;
    if (buyerPubkey.isEmpty || buyerPubkey.length != 64) {
      throw ArgumentError('Invalid buyer public key');
    }

    // Resolve proof JSONs.
    List<String> proofs = proofJsons ?? const <String>[];
    if (proofs.isEmpty) {
      // Prefer Rust CBOR decoding for real Cashu tokens.
      try {
        final wallet = ref.read(cashuWalletProvider.notifier);
        final raw = await wallet.decodeTokenProofs(
          mintUrl: resolvedLock.mintUrl,
          token: resolvedLock.token,
        );
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          proofs = decoded.whereType<String>().toList(growable: false);
        }
      } catch (e) {
        logger.w('Rust decode_token_proofs failed: $e');
      }
      // Fallback for JSON-array test tokens.
      if (proofs.isEmpty) {
        final decoded = tryDecodeProofJsonsFromToken(resolvedLock.token);
        if (decoded != null) proofs = decoded;
      }
    }
    if (proofs.isEmpty) {
      throw StateError(
        'No Cashu proof JSONs available to sign for order $orderId',
      );
    }

    // Sign each proof with the seller trade key.
    final wallet = ref.read(cashuWalletProvider.notifier);
    final signatures = <CashuProofSignature>[];
    for (final pj in proofs) {
      final signed = await wallet.signProof(
        proofJson: pj,
        secretKeyHex: sellerKey,
      );
      final sig = buildProofSignature(pj, signed);
      if (sig != null) signatures.add(sig);
    }
    final collected = CashuSignatures(signatures);

    // Send directly to the buyer via NIP-59 (no Mostro).
    final nostrService = ref.read(nostrServiceProvider);
    final event = await NostrUtils.createNIP59Event(
      jsonEncode(collected.toJson()),
      buyerPubkey,
      sellerKey,
    );
    await nostrService.publishEvent(event);

    // Never leak the seller key in logs.
    logger.i(
      'Sent ${signatures.length} Cashu release signature(s) to buyer '
      'for order $orderId',
    );

    return collected;
  }

  /// Alias kept for callers that use the shorter name.
  Future<CashuSignatures> signAndSendCashuRelease(String orderId, {
    CashuLockProof? lock,
    List<String>? proofJsons,
  }) =>
      signAndSendCashuReleaseSignatures(orderId, lock: lock, proofJsons: proofJsons);

  /// Alias: send already-collected signatures to the buyer via NIP-59.
  Future<void> sendCashuPmSignature(
    String orderId, {
    required CashuSignatures signatures,
    String? buyerPubkey,
  }) async {
    final session = ref.read(sessionProvider(orderId));
    final sellerKey = session?.tradeKey.private ?? '';
    final lock = _lockFromHistory(orderId);
    final recipient = buyerPubkey ?? lock.buyerPubkey;
    if (recipient.isEmpty) {
      throw StateError('Buyer public key unavailable for order $orderId');
    }
    if (sellerKey.isEmpty) {
      throw StateError('Seller trade key unavailable for order $orderId');
    }
    final nostrService = ref.read(nostrServiceProvider);
    final event = await NostrUtils.createNIP59Event(
      jsonEncode(signatures.toJson()),
      recipient,
      sellerKey,
    );
    await nostrService.publishEvent(event);
  }

  /// Alias used by some callers.
  Future<CashuSignatures> signCashuRelease(String orderId, {
    CashuLockProof? lock,
    List<String>? proofJsons,
  }) =>
      signAndSendCashuReleaseSignatures(orderId, lock: lock, proofJsons: proofJsons);

  /// Alias used by some callers.
  Future<CashuSignatures> signCashuEscrowRelease(String orderId, {
    CashuLockProof? lock,
    List<String>? proofJsons,
  }) =>
      signAndSendCashuReleaseSignatures(orderId, lock: lock, proofJsons: proofJsons);

  /// Public entry point used by tests and callers: validates and persists
  /// delivered seller Cashu release signatures for [orderId].
  ///
  /// Returns `true` when the signatures were accepted and stored (or were
  /// already present), `false` when validation failed.
  Future<bool> receiveCashuReleaseSignatures({
    required String orderId,
    required CashuSignatures delivered,
    required String? senderPubkey,
  }) async {
    if (delivered.signatures.isEmpty) return false;

    final lock = _lockFromHistory(orderId);
    if (lock.buyerPubkey.isEmpty || lock.sellerPubkey.isEmpty) {
      logger.w('No escrow lock found for order $orderId');
      return false;
    }
    if (senderPubkey == null || senderPubkey != lock.sellerPubkey) {
      logger.w(
        'Cashu signatures sender $senderPubkey does not match seller '
        '${lock.sellerPubkey}; rejecting',
      );
      return false;
    }
    if (lock.mintUrl.isEmpty) {
      logger.w('Escrow lock for $orderId has no mint URL; rejecting');
      return false;
    }

    // Dedup.
    final history = ref.read(mostroMessageHistoryProvider(orderId)).valueOrNull ??
        const <MostroMessage>[];
    final existing = <CashuProofSignature>[];
    for (final msg in history) {
      final p = msg.getPayload<CashuSignatures>();
      if (msg.action == Action.cashuPmSignature && p != null) {
        existing.addAll(p.signatures);
      }
    }
    final existingSet = existing.map((s) => '${s.secret}:${s.signature}').toSet();
    final newSigs = delivered.signatures
        .where((s) => !existingSet.contains('${s.secret}:${s.signature}'))
        .toList();
    if (newSigs.isEmpty) {
      logger.i('Duplicate Cashu signatures delivery for $orderId; ignoring');
      return true; // already present counts as accepted
    }

    final messageStorage = ref.read(mostroStorageProvider);
    final messageKey =
        'cashu_sigs_${orderId}_${DateTime.now().millisecondsSinceEpoch}';
    final msg = MostroMessage(
      action: Action.cashuPmSignature,
      id: orderId,
      payload: CashuSignatures(newSigs),
    );
    await messageStorage.addMessage(messageKey, msg);
    logger.i('Stored ${newSigs.length} Cashu release signature(s) for $orderId');
    return true;
  }

  CashuLockProof _lockFromHistory(String orderId) {
    final history =
        ref.read(mostroMessageHistoryProvider(orderId)).valueOrNull ??
            const <MostroMessage>[];
    CashuLockProof? lock;
    for (final msg in history) {
      final p = msg.getPayload<CashuLockProof>();
      if (msg.action == Action.addCashuEscrow && p != null) {
        lock = p;
      }
    }
    return lock ?? const CashuLockProof(
      token: '',
      mintUrl: '',
      buyerPubkey: '',
      sellerPubkey: '',
      mostroPubkey: '',
    );
  }

  Future<void> sendInvoice(String orderId, String invoice, int? amount) async {
    final payload = PaymentRequest(
      order: null,
      lnInvoice: invoice,
      amount: amount,
    );
    await publishOrder(
      MostroMessage(action: Action.addInvoice, id: orderId, payload: payload),
    );
  }

  Future<void> sendBondPayoutInvoice(String orderId, String invoice) async {
    final payload = PaymentRequest(order: null, lnInvoice: invoice);
    await publishOrder(
      MostroMessage(
        action: Action.addBondInvoice,
        id: orderId,
        payload: payload,
      ),
    );
  }

  Future<void> cancelOrder(String orderId) async {
    await publishOrder(MostroMessage(action: Action.cancel, id: orderId));
  }

  Future<void> sendFiatSent(String orderId) async {
    final payload = await _prepareChildOrderIfNeeded(
      orderId,
      callerLabel: 'fiatSent',
    );

    await publishOrder(
      MostroMessage(action: Action.fiatSent, id: orderId, payload: payload),
    );
  }

  Future<void> releaseOrder(String orderId) async {
    final payload = await _prepareChildOrderIfNeeded(
      orderId,
      callerLabel: 'release',
    );

    await publishOrder(
      MostroMessage(action: Action.release, id: orderId, payload: payload),
    );
  }

  Future<Payload?> _prepareChildOrderIfNeeded(
    String orderId, {
    required String callerLabel,
  }) async {
    final order = ref.read(orderNotifierProvider(orderId)).order;
    if (order?.minAmount == null ||
        order?.maxAmount == null ||
        order!.minAmount! >= order.maxAmount!) {
      return null;
    }

    final minAmount = order.minAmount!;
    final maxAmount = order.maxAmount!;
    final selectedAmount = order.fiatAmount;
    final remaining = maxAmount - selectedAmount;

    if (remaining < minAmount) {
      logger.i(
        '[$callerLabel] Range order $orderId exhausted (remaining $remaining < min $minAmount); skipping child preparation.',
      );
      return null;
    }

    final keyManager = ref.read(keyManagerProvider);
    final nextKeyIndex = await keyManager.getNextKeyIndex();
    final nextTradeKey = await keyManager.deriveTradeKeyFromIndex(nextKeyIndex);

    final sessionNotifier = ref.read(sessionNotifierProvider.notifier);
    final currentSession = sessionNotifier.getSessionByOrderId(orderId);
    if (currentSession != null && currentSession.role != null) {
      await sessionNotifier.createChildOrderSession(
        tradeKey: nextTradeKey,
        keyIndex: nextKeyIndex,
        parentOrderId: orderId,
        role: currentSession.role!,
      );
      logger.i(
        '[$callerLabel] Prepared child session for $orderId using key index $nextKeyIndex',
      );
    } else {
      logger.w(
        '[$callerLabel] Unable to prepare child session for $orderId; session or role missing.',
      );
    }

    return NextTrade(key: nextTradeKey.public, index: nextKeyIndex);
  }

  Future<void> disputeOrder(String orderId) async {
    await publishOrder(MostroMessage(action: Action.dispute, id: orderId));
  }

  Future<void> submitRating(String orderId, int rating) async {
    await publishOrder(
      MostroMessage(
        action: Action.rateUser,
        id: orderId,
        payload: RatingUser(userRating: rating),
      ),
    );
  }

  /// Publishes one outbound message and reports the transport it went out on.
  ///
  /// The transport is the create flow's business: the kind-14 (v2) answer
  /// carries a real `created_at` that bounds the replay window, while gift-wrap
  /// timestamps are randomized and cannot be used for that.
  Future<Transport> publishOrder(MostroMessage order) async {
    final session = await _getSession(order);

    // Read PoW difficulty and protocol version from the connected Mostro
    // instance (kind 38385), waiting for it if the info event has not landed
    // yet: an outbound envelope sent on the transport the node does not speak
    // is dropped silently and never retried.
    final mostroInstance =
        await ref.read(orderRepositoryProvider).awaitMostroInstance();
    final difficulty = mostroInstance?.pow ?? 0;
    if (mostroInstance == null) {
      logger.w(
        'Mostro instance info unavailable, sending with PoW 0 — '
        'event may be rejected if node requires PoW',
      );
    }

    // Route through the transport advertised by the connected node (§5 Phase
    // B). Nodes that advertise protocol_version 1 keep the gift-wrap path
    // byte-for-byte.
    final event = await order.wrapForTransport(
      protocolVersion: mostroInstance?.protocolVersion,
      tradeKey: session.tradeKey,
      recipientPubKey: _settings.mostroPublicKey,
      masterKey: session.fullPrivacy ? null : session.masterKey,
      keyIndex: session.fullPrivacy ? null : session.keyIndex,
      difficulty: difficulty,
    );
    logger.i(
      'Sending DM (kind ${event.kind}), Event ID: ${event.id} '
      '(PoW: $difficulty) with payload: ${order.toJson()}',
    );
    final nostrService = ref.read(nostrServiceProvider);
    try {
      await nostrService.publishEvent(event).timeout(publishTimeout);
    } on TimeoutException {
      // The relay never acknowledged in time. `Future.timeout` leaves the
      // send running, so the event may already have reached the node: the
      // delivery outcome is unknown, never a confirmed failure.
      logger.w(
        'Publishing event ${event.id} timed out after $publishTimeout — no '
        'relay acknowledged it; the node may still have received it',
      );
      // The publish attempt is over for us: the OK callbacks the library
      // registered for it are useless and are never removed on their own.
      nostrService.discardPublishCallbacks(event.id);
      throw PublishOutcomeUnknownException(event.id);
    }
    return resolveTransport(mostroInstance?.protocolVersion);
  }

  Future<Session> _getSession(MostroMessage order) async {
    final sessionNotifier = ref.read(sessionNotifierProvider.notifier);
    if (order.requestId != null) {
      final session = sessionNotifier.getSessionByRequestId(order.requestId!);
      if (session == null) {
        throw Exception('No session found for requestId: ${order.requestId}');
      }
      return session;
    } else if (order.id != null) {
      final session = sessionNotifier.getSessionByOrderId(order.id!);
      if (session == null) {
        throw Exception('No session found for orderId: ${order.id}');
      }
      return session;
    }
    throw Exception('Order has neither requestId nor orderId');
  }

  void updateSettings(Settings settings) {
    _settings = settings.copyWith();
  }
}
