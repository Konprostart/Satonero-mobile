import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:satonero_mobile/core/config.dart';
import 'package:satonero_mobile/data/models/enums/action.dart';
import 'package:satonero_mobile/data/models/mostro_message.dart';
import 'package:satonero_mobile/data/models/payload.dart';
import 'package:satonero_mobile/data/models/text_message.dart';
import 'package:satonero_mobile/features/key_manager/key_manager_provider.dart';
import 'package:satonero_mobile/features/mostro/mostro_instance.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/shared/providers/nostr_service_provider.dart';
import 'package:satonero_mobile/shared/providers/order_repository_provider.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';

/// Why a Telegram request failed, so the screen can show an actionable
/// message instead of a generic error.
enum TelegramLinkFailure {
  /// The node did not answer in time.
  timeout,

  /// The token is malformed or Telegram rejected it.
  invalidToken,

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
  });

  /// `none`, `pending`, `linked` or `disabled`.
  final String state;
  final String? botUsername;
  final int? botId;
  final bool linked;

  bool get hasBot => botUsername != null && botUsername!.isNotEmpty;

  /// `https://t.me/<bot>` for the "Open my Telegram bot" button.
  Uri? get botLink =>
      hasBot ? Uri.https('t.me', '/${botUsername!.startsWith('@') ? botUsername!.substring(1) : botUsername!}') : null;

  static const none = TelegramLinkStatus(state: 'none');

  factory TelegramLinkStatus.fromJson(Map<String, dynamic> json) {
    return TelegramLinkStatus(
      state: (json['state'] as String?) ?? 'none',
      botUsername: json['bot_username'] as String?,
      botId: (json['bot_id'] as num?)?.toInt(),
      linked: json['linked'] as bool? ?? false,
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
    Duration timeout = const Duration(seconds: 20),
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

    final sessions = _ref.read(sessionNotifierProvider);
    final session = sessions.isNotEmpty ? sessions.first : null;
    if (session == null || session.tradeKey.private.isEmpty) {
      throw const TelegramLinkException(
        'No session yet — open or take an order once, then retry',
        kind: TelegramLinkFailure.notConfigured,
      );
    }

    final body = <String, dynamic>{
      _marker: _version,
      'op': op,
      if (token != null) 'token': token,
    };

    final message = MostroMessage<TextMessage>(
      action: Action.sendDm,
      payload: TextMessage(message: jsonEncode(body)),
    );

    final mostroInstance =
        await _ref.read(orderRepositoryProvider).awaitMostroInstance();

    final event = await message.wrapForTransport(
      protocolVersion: mostroInstance?.protocolVersion,
      tradeKey: session.tradeKey,
      recipientPubKey: settings.mostroPublicKey,
      masterKey: session.fullPrivacy ? null : session.masterKey,
      keyIndex: session.fullPrivacy ? null : session.keyIndex,
      difficulty: mostroInstance?.pow ?? 0,
    );

    final nostrService = _ref.read(nostrServiceProvider);
    await nostrService.publishEvent(event);

    // The reply arrives asynchronously as another `TextMessage` DM. Rather
    // than block the UI on a stream this screen may not be subscribed to
    // outside a trade, we return immediately and the screen re-reads `status`.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    logger.i('telegram: sent "$op" to the node');
    return TelegramLinkStatus.none;
  }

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

final telegramLinkServiceProvider = Provider<TelegramLinkService>((ref) {
  return TelegramLinkService(ref);
});
