import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/data/models/enums/action.dart';
import 'package:satonero_mobile/data/models/mostro_message.dart';
import 'package:satonero_mobile/data/models/session.dart';
import 'package:satonero_mobile/data/models/text_message.dart';
import 'package:satonero_mobile/features/key_manager/key_manager_provider.dart';
import 'package:satonero_mobile/features/mostro/mostro_instance.dart';
import 'package:satonero_mobile/features/mostro/transport.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/providers/nostr_service_provider.dart';
import 'package:satonero_mobile/shared/providers/order_repository_provider.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';

/// Why a Telegram request failed, so the screen can show an actionable
/// message instead of a generic error.
enum TelegramLinkFailure {
  /// The node did not answer in time.
  timeout,

  /// The token is malformed or Telegram rejected it.
  invalidToken,

  /// The node could not reach Telegram (network / Telegram outage).
  unreachable,

  /// The node refused (Telegram disabled, bad payload).
  unavailable,

  /// The local wallet/identity is not ready.
  notConfigured,

  /// Anything else.
  unexpected,
}

class TelegramLinkException implements Exception {
  const TelegramLinkException(this.message, {this.kind = TelegramLinkFailure.unexpected});
  final String message;
  final TelegramLinkFailure kind;

  @override
  String toString() => 'TelegramLinkException(${kind.name}): $message';
}

/// State of a user's Telegram link, as reported by the node.
class TelegramLinkStatus {
  const TelegramLinkStatus({
    required this.state,
    this.botUsername,
    this.botId,
    this.linked = false,
    this.startLink,
    this.notificationsEnabled = false,
  });

  /// `none`, `pending`, `linked`, `error` or (legacy) `disabled`.
  final String state;
  final String? botUsername;
  final int? botId;
  final bool linked;

  /// The node's real switch for trade notifications. The Settings toggle
  /// must reflect this, not a local-only preference.
  final bool notificationsEnabled;

  bool get hasBot => botUsername != null && botUsername!.isNotEmpty;

  /// True when the node keeps a link for this user but polling stopped on an
  /// error (token revoked, Telegram auth failure). The user can reconnect.
  bool get isError => state == 'error';

  /// The pairing deep link minted by the node: `t.me/<bot>?start=<nonce>`.
  ///
  /// Present only in the reply to the `connect` that created it. The nonce
  /// lives only as long as this object; it is never written to storage or
  /// logged, and a later `status` read never returns one.
  final String? startLink;

  /// Fallback bot URL used only when the node gave no pairing link (already
  /// connected, or an older node).
  Uri? get botLink {
    if (startLink != null && startLink!.isNotEmpty) return Uri.parse(startLink!);
    if (!hasBot) return null;
    final name = botUsername!.startsWith('@')
        ? botUsername!.substring(1)
        : botUsername!;
    return Uri.https('t.me', '/$name');
  }

  static const none = TelegramLinkStatus(state: 'none');

  TelegramLinkStatus copyWith({bool? notificationsEnabled}) {
    return TelegramLinkStatus(
      state: state,
      botUsername: botUsername,
      botId: botId,
      linked: linked,
      startLink: startLink,
      notificationsEnabled:
          notificationsEnabled ?? this.notificationsEnabled,
    );
  }

  factory TelegramLinkStatus.fromJson(Map<String, dynamic> json) {
    return TelegramLinkStatus(
      state: (json['state'] as String?) ?? 'none',
      botUsername: json['bot_username'] as String?,
      botId: (json['bot_id'] as num?)?.toInt(),
      linked: json['linked'] as bool? ?? false,
      startLink: json['start_link'] as String?,
      notificationsEnabled: json['notifications_enabled'] as bool? ?? false,
    );
  }
}

/// Talks to the node over the existing DM channel.
///
/// The token travels inside the normal `SendDm` envelope — the same NIP-44
/// wrap every other direct message uses — so it is never sent as public text
/// and never appears on a relay in the clear. The node authenticates the
/// sender from the signed payload itself, so nothing here may claim an
/// identity.
///
/// ## Correlating a reply with its request
///
/// The node echoes the request's `request_id` in the outer `MessageKind` of
/// both the successful `send-dm` reply and the `cant-do` refusal, so a reply
/// is matched on that id as well as on the `op` and the wire version. A reply
/// carrying another id — or none — is not ours: it cannot settle this request,
/// which is what makes two attempts with the same `op` distinguishable.
///
/// Calls are still serialised so a single client never has two control
/// requests in flight, and a reply published before the request was sent is
/// rejected as a stale relay replay.
class TelegramLinkService {
  TelegramLinkService(this._ref);

  final Ref _ref;

  static const _marker = 'satonero_telegram';
  static const _version = 'v1';

  /// Serialises control requests.
  ///
  /// The node answers on the same DM channel the request was sent from, so two
  /// overlapping requests share one subscription key and can each hear the
  /// other's reply. Running them one at a time keeps every answer matched to
  /// the request that caused it; the `op` check inside the listener is the
  /// second line of defence against a late reply from an earlier attempt.
  Future<void> _queue = Future<void>.value();

  /// A value only this request holds, so a reply's echoed id cannot be
  /// confused with an earlier attempt's.
  ///
  /// The node's `request_id` is a JSON number (`u64` on the wire), and Dart's
  /// JSON decoder keeps `int` exact up to 2^53-1. The value is drawn from a
  /// CSPRNG and masked into that range, so it survives the JSON round trip
  /// exactly and is unique across launches and devices — a clock-based
  /// counter would repeat after a restart or across two devices in the same
  /// second. It stays non-zero because the daemon treats a zero index as
  /// "identity key" elsewhere.
  static const int _maxSafeRequestId = 0x1FFFFFFFFFFFFF; // 2^53 - 1
  final Random _random = Random.secure();

  int _nextRequestId() {
    // `nextInt` is bounded by 2^32, so draw a 32-bit and a 21-bit half and
    // combine them into the 53-bit range. The result is never 0, because the
    // daemon treats a zero index as "identity key" elsewhere.
    final high = _random.nextInt(1 << 32) & 0xFFFFFFFF;
    final low = _random.nextInt(1 << 21) & 0x1FFFFF;
    final value = (high << 21) | low;
    return (value & _maxSafeRequestId) == 0 ? 1 : value & _maxSafeRequestId;
  }

  /// Sends `{"satonero_telegram":"v1","op":...}` to the node and waits for
  /// the reply, which is itself a `TextMessage` DM.
  Future<TelegramLinkStatus> _call(
    String op, {
    String? token,
    bool? enabled,
  }) {
    final result = _queue.then((_) => _callNow(op, token: token, enabled: enabled));
    // Keep the chain alive whatever the previous call did.
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<TelegramLinkStatus> _callNow(
    String op, {
    String? token,
    bool? enabled,
  }) async {
    try {
      return await _runControl(op, token: token, enabled: enabled);
    } on TelegramLinkException {
      rethrow;
    } catch (e) {
      // Preparation (session selection, the node's info event, PoW, the NIP-44
      // wrap) and delivery can throw anything from a platform exception to a
      // crypto error. The screen must still get a message, never a raw error.
      logger.w('telegram: "$op" failed before a reply: $e');
      throw TelegramLinkException(
        'Could not reach the node',
        kind: TelegramLinkFailure.unreachable,
      );
    }
  }

  Future<TelegramLinkStatus> _runControl(
    String op, {
    String? token,
    bool? enabled,
  }) async {
    final keyManager = _ref.read(keyManagerProvider);
    final master = keyManager.masterKeyPair;
    if (master == null) {
      throw const TelegramLinkException(
        'Master key not initialized',
        kind: TelegramLinkFailure.notConfigured,
      );
    }

    final settings = _ref.read(settingsProvider);
    if (settings.mostroPublicKey.isEmpty) {
      throw const TelegramLinkException(
        'Mostro node not configured',
        kind: TelegramLinkFailure.notConfigured,
      );
    }

    // Control messages are not a trade action, so they must not require one.
    // Linking a bot is something a brand-new user does before their first
    // order; demanding a session here is what made `connect` unreachable and
    // the Settings switch dead. A trade session is still preferred when it
    // exists, because it is the key the app already talks to the node with.
    final session = _pickControlSession(_ref.read(sessionNotifierProvider));
    final hasSession = session != null;
    final activeSession = session;

    // Who authors the DM, whether to prove a separate identity, and which key
    // the reply must be addressed to. With no trade session the master key is
    // the only key the app owns: signed by it, with no identity proof, the v2
    // tuple is the `identity == sender` shape the node accepts, `identity`
    // still resolves to the same master pubkey the link row is keyed on, and
    // the node answers on `event.sender` — that master pubkey. No private key
    // leaves the device either way.
    //
    // KNOWN LIMITATION (review finding F2): in FullPrivacy mode a session
    // carries no master key, so the trade key becomes both sender and
    // identity. Trade keys are per-order, and the node keys its
    // `telegram_link` row on that identity, so each trade would own a
    // *different* Telegram link: a bot connected during order A is invisible
    // to order B, and the user appears to have lost the link.
    //
    // Fixing that needs a decision the client cannot take alone: either the
    // protocol gains a stable per-user identity usable in FullPrivacy (the
    // node's column is literally `master_pubkey`), or the node is given an
    // explicit "account identity" for the link row. Introducing the master
    // key here unilaterally would break FullPrivacy's separation, so the
    // session shape is left exactly as it was and the limitation is recorded
    // rather than silently "fixed".
    final senderKey = activeSession == null ? master : activeSession.tradeKey;
    final identitySigner = activeSession != null && !activeSession.fullPrivacy
        ? activeSession.masterKey
        : null;
    final keyIndex = activeSession != null && !activeSession.fullPrivacy
        ? activeSession.keyIndex
        : null;
    final replyPubkey = senderKey.public;

    final body = <String, dynamic>{
      _marker: _version,
      'op': op,
      if (token != null) 'token': token,
      if (enabled != null) 'enabled': enabled,
    };

    // `MessageKind::verify()` in satonero-core requires a `SendDm` to carry an
    // `id` (a UUID) — without one the node drops the control DM silently and
    // the caller can only time out. The id is a correlation handle, not an
    // order reference, so a fresh one per control message is correct.
    // A refusal comes back as a protocol `cant-do`, and that path *does* echo
    // this value (the daemon's `manage_errors` sends the incoming message's
    // `request_id`). A successful reply does not — its body has no
    // correlation id — so this correlates the negative answer only, which is
    // exactly what is needed to stop a refused control request waiting out the
    // whole deadline.
    final requestId = _nextRequestId();

    final message = MostroMessage<TextMessage>(
      action: Action.sendDm,
      id: const Uuid().v4(),
      requestId: requestId,
      payload: TextMessage(message: jsonEncode(body)),
    );

    // The node's kind-38385 info event carries *parameters* — the wire
    // transport and the anti-spam difficulty — never the node's identity. The
    // recipient is `settings.mostroPublicKey`, the pubkey this build already
    // verifies the node against, and every reply is checked against it before
    // it can settle a request (see the reply listener below). Waiting for the
    // event is therefore not a security requirement, and blocking on it made
    // the Telegram card unusable whenever the relays carrying it were refusing
    // connections even though the node itself stayed reachable.
    //
    // `awaitMostroInstance` still bounds that wait to the same short window the
    // trade send paths use, and the advertised values win whenever the event
    // has arrived. When it comes back empty the app's documented defaults
    // apply: `resolveTransport(null)` pins the live v2 transport, and the
    // difficulty falls back to the base `pow` of 0 for a key that already has a
    // trade, or to [Config.telegramFallbackFirstContactPow] for first contact —
    // the difficulty a node that asks for no work accepts. A node with a
    // stiffer first-contact toll drops such a DM silently at its own spam gate;
    // that is the one case where the advertised value is genuinely required,
    // and the caller then reads a timeout rather than a false success.
    final mostroInstance =
        await _ref.read(orderRepositoryProvider).awaitMostroInstance();
    final protocolVersion = mostroInstance?.protocolVersion;

    if (mostroInstance == null) {
      logger.w(
        'telegram: the node has not advertised its kind-38385 settings yet; '
        'sending on the default v2 transport',
      );
    }

    // A sessionless sender is first contact as far as the node's spam gate is
    // concerned, so it mines at the advertised first-contact difficulty (the
    // same lane `restore` uses). A trade key that already has a trade keeps
    // the base `pow` it has always used.
    final difficulty = mostroInstance == null
        ? (hasSession ? 0 : Config.telegramFallbackFirstContactPow)
        : (hasSession
            ? mostroInstance.pow
            : mostroInstance.effectiveFirstContactPow);

    // Linking rides the v2 (kind 14) DM channel: a node advertising the legacy
    // v1 transport has no Telegram support to link to, and its answers arrive
    // as kind-1059 gift wraps this listener does not read. Saying that is
    // better than publishing a request that can only wait out the deadline.
    if (resolveTransport(protocolVersion) != Transport.nip44) {
      throw const TelegramLinkException(
        'This node speaks the legacy protocol; Telegram linking needs a v2 node',
        kind: TelegramLinkFailure.unavailable,
      );
    }

    final event = await message.wrapForTransport(
      protocolVersion: protocolVersion,
      tradeKey: senderKey,
      recipientPubKey: settings.mostroPublicKey,
      masterKey: identitySigner,
      keyIndex: keyIndex,
      difficulty: difficulty,
    );

    final nostrService = _ref.read(nostrServiceProvider);

    // Subscribe BEFORE publishing, and to the same transport the node will
    // answer on: sending first would race the reply we are about to wait for.
    final reply = Completer<Map<String, dynamic>>();

    // If `publishEvent` throws after the listener already completed the
    // completer, nothing would ever await `reply.future` and Dart would report
    // an unhandled async error. Claiming it up front keeps that impossible;
    // the real await below still receives the value or the error.
    unawaited(reply.future.then<void>((_) {}, onError: (Object _) {}));
    StreamSubscription<NostrEvent>? sub;

    // The moment the request is sent. The node stamps its answer itself, and a
    // reply published before we asked cannot be an answer to this request.
    final requestedAt = DateTime.now();

    // Everything from here on is guarded: a node that is not connected, a
    // relay that drops the subscription and a reply that will not decrypt must
    // all surface as a typed failure instead of an unhandled exception or a
    // caller left waiting for the full deadline.
    try {
      sub = nostrService
          .subscribeToEvents(NostrRequest(filters: [
            NostrFilter(
              kinds: [14],
              authors: [settings.mostroPublicKey],
              p: [replyPubkey],
              limit: 0,
            ),
          ]))
          .listen(
        (raw) async {
          try {
            final content = await NostrUtils.decryptNIP44DirectEvent(
              raw,
              senderKey.private,
              expectedAuthor: settings.mostroPublicKey,
            );
            if (content.isEmpty) return;
            final decoded = jsonDecode(content);
            if (decoded is! List || decoded.isEmpty) return;
            var inner = decoded[0];
            if (inner is! Map<String, dynamic>) return;
            // A `cant-do` echoing *this* request's id is the node's refusal of
            // this control message: fail at once instead of waiting out the
            // deadline. A `cant-do` with any other id (or none) belongs to a
            // different request — a trade refusal is addressed to the same key
            // this subscription listens on, and adopting it would let an
            // unrelated refusal abort a Telegram request.
            if (inner.containsKey('cant-do') &&
                inner['cant-do'] is Map<String, dynamic> &&
                !reply.isCompleted) {
              final refusal = inner['cant-do'] as Map<String, dynamic>;
              final echo = refusal['request_id'];
              if (echo is num && echo.toInt() == requestId) {
                // Carry the node's own reason through: `too_many_requests`
                // must reach the caller as such (the daemon refuses with
                // it when its control-attempt guard is full), not as a
                // generic rejection.
                final payload = refusal['payload'];
                final reason = payload is Map
                    ? (payload['cant_do'] is Map
                        ? (payload['cant_do'] as Map)['cant-do']
                        : payload['cant_do'])
                    : null;
                reply.complete({
                  _marker: _version,
                  'ok': false,
                  'op': op,
                  'error': reason is String && reason.isNotEmpty
                      ? reason
                      : 'the node rejected the request',
                });
              }
              return;
            }
            // The wire envelope wraps the body in the channel discriminator
            // (`dm`, `order`, `cant-do`, …). The node answers a control DM
            // with `Message::new_dm`, so `dm` is what its reply carries.
            if (inner.containsKey('dm') &&
                inner['dm'] is Map<String, dynamic>) {
              inner = inner['dm'] as Map<String, dynamic>;
            }
            final parsed = MostroMessage<TextMessage>.fromJson(inner);
            final text = parsed.payload?.message;
            if (text == null) return;
            final body = jsonDecode(text);
            if (body is Map<String, dynamic> &&
                body['satonero_telegram'] == _version &&
                // Only accept the answer to *this* request. The node now
                // echoes the request's `request_id` in the outer
                // `MessageKind`, so a reply with another id — or none — is
                // not ours: a `status` spawned by an earlier attempt, or a
                // different request on the same channel.
                parsed.requestId == requestId &&
                body['op'] == op &&
                !_isBefore(raw, requestedAt) &&
                !reply.isCompleted) {
              reply.complete(body);
            }
          } catch (e) {
            logger.w('telegram: ignoring an undecryptable reply: $e');
          }
        },
        // A relay error or a closed subscription means no reply can arrive;
        // fail at once instead of waiting out the deadline.
        onError: (Object e) {
          if (!reply.isCompleted) {
            reply.completeError(
              const TelegramLinkException(
                'The connection to the node failed',
                kind: TelegramLinkFailure.unreachable,
              ),
            );
          }
        },
        onDone: () {
          if (!reply.isCompleted) {
            reply.completeError(
              const TelegramLinkException(
                'The node closed the connection before answering',
                kind: TelegramLinkFailure.unreachable,
              ),
            );
          }
        },
      );

      await nostrService.publishEvent(event);
      final body = await reply.future.timeout(const Duration(seconds: 20));
      logger.i('telegram: "$op" acknowledged by the node');
      if (body['ok'] != true) {
        final reason = (body['error'] as String?) ?? 'rejected';
        throw TelegramLinkException(
          reason,
          kind: _failureKindFor(reason),
        );
      }
      final statusJson = body['status'];
      return statusJson is Map<String, dynamic>
          ? TelegramLinkStatus.fromJson(statusJson)
          : TelegramLinkStatus.none;
    } on TimeoutException {
      throw const TelegramLinkException(
        'The node did not answer',
        kind: TelegramLinkFailure.timeout,
      );
    } on TelegramLinkException {
      rethrow;
    } catch (e) {
      // An unpublished request or a node this build cannot talk to: give the
      // screen a message it can act on instead of a raw platform exception.
      logger.w('telegram: "$op" could not be sent: $e');
      throw TelegramLinkException(
        'Could not reach the node',
        kind: TelegramLinkFailure.unreachable,
      );
    } finally {
      await sub?.cancel();
    }
  }

  /// True when [event] was published strictly before [moment].
  ///
  /// NIP-01 `created_at` has one-second resolution, so a reply from the same
  /// second as the request is *not* considered stale — otherwise a fast node
  /// answering within the same second would be ignored.
  static bool _isBefore(NostrEvent event, DateTime moment) {
    final createdAt = event.createdAt;
    if (createdAt == null) return false;
    return createdAt.isBefore(
      DateTime.fromMillisecondsSinceEpoch(
        (moment.millisecondsSinceEpoch ~/ 1000) * 1000,
      ),
    );
  }

  /// The session a control message is sent from, chosen deterministically.
  ///
  /// `sessionNotifier` builds its list from map insertion order, so taking
  /// `sessions.first` sent a control DM from whichever trade happened to be
  /// rehydrated first — a different key on a different launch. That matters
  /// because the reply is addressed to the sending key and the node keys its
  /// link row on the identity that sends the message.
  ///
  /// The rule is: the session that can actually carry a DM (a private trade
  /// key), newest trade first, with `keyIndex` and `orderId` as tie-breakers
  /// so the same state always yields the same key.
  static Session? _pickControlSession(List<Session> sessions) {
    final usable = <Session>[
      for (final s in sessions)
        // A non-empty string is not a key: it must be a canonical secp256k1
        // scalar, or the envelope cannot be signed and the failure surfaces
        // as a timeout rather than as "this session is unusable".
        if (s.tradeKey.private.isNotEmpty &&
            NostrUtils.isCanonicalPrivateKey(s.tradeKey.private))
          s,
    ]..sort((a, b) {
        final byStart = b.startTime.compareTo(a.startTime);
        if (byStart != 0) return byStart;
        final byIndex = b.keyIndex.compareTo(a.keyIndex);
        if (byIndex != 0) return byIndex;
        return (a.orderId ?? '').compareTo(b.orderId ?? '');
      });
    return usable.isEmpty ? null : usable.first;
  }

  /// Maps a daemon `error` string to the user-facing failure kind.
  ///
  /// The daemon answers `invalid token` when `getMe` rejected the token or the
  /// token was malformed, and `telegram rejected the bot` when Telegram itself
  /// refused it (revoked token, `is_bot` false, auth error). Both are token
  /// problems the user fixes by pasting a fresh BotFather token, so both map
  /// to [TelegramLinkFailure.invalidToken].
  ///
  /// `telegram unreachable` means the node could not reach Telegram at all
  /// (network, timeout, Telegram outage) — the token may be fine, so it maps
  /// to [TelegramLinkFailure.unreachable] instead of blaming the token. Any
  /// other answer means the node refused the request.
  static TelegramLinkFailure _failureKindFor(String reason) {
    final lower = reason.toLowerCase();
    if (lower.contains('token') || lower.contains('rejected the bot')) {
      return TelegramLinkFailure.invalidToken;
    }
    if (lower.contains('unreachable')) {
      return TelegramLinkFailure.unreachable;
    }
    if (lower.contains('missing enabled')) {
      return TelegramLinkFailure.unexpected;
    }
    // The daemon's control-attempt guard is full and nothing safe could be
    // evicted (F1). It is a refusal like any other: no automatic retry.
    if (lower.contains('too_many_requests') || lower.contains('too many requests')) {
      return TelegramLinkFailure.unavailable;
    }
    return TelegramLinkFailure.unavailable;
  }

  /// Turn trade notifications on/off on the daemon for this user's bot.
  ///
  /// This flips only the stored preference: the token, bot and chat binding
  /// stay, so turning it back on needs no new `/start` pairing.
  Future<TelegramLinkStatus> setNotifications(bool enabled) =>
      _call('notifications', enabled: enabled);

  /// Validates the token through the node (`getMe`) and stores it sealed.
  Future<TelegramLinkStatus> connect(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      throw const TelegramLinkException('Token is empty', kind: TelegramLinkFailure.invalidToken);
    }
    return _call('connect', token: trimmed);
  }

  Future<TelegramLinkStatus> status() => _call('status');

  Future<TelegramLinkStatus> disconnect() => _call('disconnect');

  /// The bot link shown after a successful connect.
  Uri? botLinkFor(TelegramLinkStatus status) => status.botLink;

  /// True when this build can even offer the flow.
  bool get isEnabled => Config.telegramConfigured;
}
