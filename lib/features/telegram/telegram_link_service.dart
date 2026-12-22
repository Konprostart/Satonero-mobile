import 'dart:async';
import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:dart_nostr/nostr/model/request/filter.dart';
import 'package:dart_nostr/nostr/model/request/request.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/data/models/enums/action.dart';
import 'package:satonero_mobile/data/models/mostro_message.dart';
import 'package:satonero_mobile/data/models/text_message.dart';
import 'package:satonero_mobile/features/key_manager/key_manager_provider.dart';
import 'package:satonero_mobile/features/mostro/mostro_instance.dart';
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
class TelegramLinkService {
  TelegramLinkService(this._ref);

  final Ref _ref;

  static const _marker = 'satonero_telegram';
  static const _version = 'v1';

  /// Sends `{"satonero_telegram":"v1","op":...}` to the node and waits for
  /// the reply, which is itself a `TextMessage` DM.
  Future<TelegramLinkStatus> _call(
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
    final sessions = _ref.read(sessionNotifierProvider);
    final session = sessions.isNotEmpty ? sessions.first : null;
    final hasSession = session != null && session.tradeKey.private.isNotEmpty;
    final activeSession = hasSession ? session : null;

    // Who authors the DM, whether to prove a separate identity, and which key
    // the reply must be addressed to. With no trade session the master key is
    // the only key the app owns: signed by it, with no identity proof, the v2
    // tuple is the `identity == sender` shape the node accepts, `identity`
    // still resolves to the same master pubkey the link row is keyed on, and
    // the node answers on `event.sender` — that master pubkey. No private key
    // leaves the device either way.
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
    final message = MostroMessage<TextMessage>(
      action: Action.sendDm,
      id: const Uuid().v4(),
      payload: TextMessage(message: jsonEncode(body)),
    );

    final mostroInstance =
        await _ref.read(orderRepositoryProvider).awaitMostroInstance();

    // A sessionless sender is first contact as far as the node's spam gate is
    // concerned, so it mines at the advertised first-contact difficulty (the
    // same lane `restore` uses). A trade key that already has a trade keeps
    // the base `pow` it has always used.
    final difficulty = hasSession
        ? (mostroInstance?.pow ?? 0)
        : (mostroInstance?.effectiveFirstContactPow ?? 0);

    final event = await message.wrapForTransport(
      protocolVersion: mostroInstance?.protocolVersion,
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
    StreamSubscription<NostrEvent>? sub;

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
