import 'dart:async';
import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:satonero_mobile/data/models/session.dart';
import 'package:satonero_mobile/data/repositories/event_storage.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_notifier.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/features/subscriptions/subscription_manager_provider.dart';
import 'package:satonero_mobile/services/mostro_service.dart';
import 'package:satonero_mobile/shared/notifiers/session_notifier.dart';
import 'package:satonero_mobile/shared/providers/mostro_database_provider.dart';
import 'package:satonero_mobile/shared/providers/mostro_service_provider.dart';
import 'package:satonero_mobile/shared/providers/mostro_storage_provider.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../mocks.mocks.dart';

/// A create-order answer must come from the node and be addressed to the
/// trade key of the session that made the request. The repository checks the
/// author before/while decrypting (NIP-44 with the pinned node pubkey) and
/// matches the recipient (`p` tag) against the live sessions; anything else is
/// dropped and must not be stored, so it can never settle a create attempt.
const _nodePriv =
    '0000000000000000000000000000000000000000000000000000000000000003';
const _tradePriv =
    '0000000000000000000000000000000000000000000000000000000000000004';
const _otherTradePriv =
    '0000000000000000000000000000000000000000000000000000000000000005';
const _impostorPriv =
    '0000000000000000000000000000000000000000000000000000000000000006';

void main() {
  final nodeKeys = NostrKeyPairs(private: _nodePriv);
  final tradeKeys = NostrKeyPairs(private: _tradePriv);
  final otherTradeKeys = NostrKeyPairs(private: _otherTradePriv);
  final impostorKeys = NostrKeyPairs(private: _impostorPriv);

  late Database db;
  late StreamController<NostrEvent> ordersController;
  late MockSubscriptionManagerSpy subscriptionManager;
  late _FakeSessionNotifier sessions;
  late ProviderContainer container;

  /// A signed kind-14 answer carrying a `new-order` confirmation for
  /// [requestId], encrypted by [author] to [toPubkey].
  Future<NostrEvent> answer({
    required int requestId,
    required NostrKeyPairs author,
    required String toPubkey,
  }) async {
    final tuple = [
      {
        'order': {
          'version': 2,
          'request_id': requestId,
          'action': 'new-order',
          'payload': {
            'order': {
              'kind': 'sell',
              'status': 'pending',
              'amount': 0,
              'fiat_code': 'USD',
              'fiat_amount': 100,
              'payment_method': 'SEPA',
              'premium': 0,
            },
          },
        },
      },
      null,
    ];
    final encrypted = await NostrUtils.encryptNIP44(
        jsonEncode(tuple), author.private, toPubkey);
    return NostrEvent.fromPartialData(
      kind: 14,
      content: encrypted,
      keyPairs: author,
      tags: [
        ['p', toPubkey],
      ],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    db = await newDatabaseFactoryMemory().openDatabase('create_identity.db');
    ordersController = StreamController<NostrEvent>.broadcast();
    subscriptionManager = MockSubscriptionManagerSpy();
    when(subscriptionManager.orders)
        .thenAnswer((_) => ordersController.stream);

    container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(SharedPreferencesAsync()),
      mostroDatabaseProvider.overrideWithValue(db),
      eventStorageProvider.overrideWithValue(EventStorage(db: db)),
      subscriptionManagerProvider.overrideWithValue(subscriptionManager),
      settingsProvider
          .overrideWith((ref) => _FixedSettingsNotifier(nodeKeys.public)),
      sessionNotifierProvider.overrideWith((ref) {
        sessions = _FakeSessionNotifier(ref);
        return sessions;
      }),
      mostroServiceProvider.overrideWith((ref) => MostroService(ref)..init()),
    ]);
    container.read(sessionNotifierProvider);
    container.read(mostroServiceProvider);

    sessions.emit([
      Session(
        masterKey: tradeKeys,
        tradeKey: tradeKeys,
        keyIndex: 0,
        fullPrivacy: false,
        startTime: DateTime.now(),
      ),
    ]);
  });

  tearDown(() async {
    await ordersController.close();
    container.dispose();
    await db.close();
  });

  Future<List<int>> storedRequestIds() async {
    final messages =
        await container.read(mostroStorageProvider).getAllMessages();
    return messages
        .map((m) => m.requestId)
        .whereType<int>()
        .toList()
      ..sort();
  }

  test('a node answer to this trade key is stored with its request id',
      () async {
    final event = await answer(
      requestId: 111,
      author: nodeKeys,
      toPubkey: tradeKeys.public,
    );
    ordersController.add(event);

    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!(await storedRequestIds()).contains(111) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    expect(await storedRequestIds(), contains(111));
  });

  test('an answer from a wrong author is dropped and never stored', () async {
    final event = await answer(
      requestId: 222,
      author: impostorKeys, // not the connected node
      toPubkey: tradeKeys.public,
    );
    ordersController.add(event);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(await storedRequestIds(), isNot(contains(222)),
        reason: 'the NIP-44 author check must reject a non-node author');
    expect(
      await EventStorage(db: db).hasItem(event.id!),
      isFalse,
      reason: 'the rejected event is not marked processed either',
    );
  });

  test('an answer for a wrong trade key is dropped and never stored',
      () async {
    final event = await answer(
      requestId: 333,
      author: nodeKeys,
      toPubkey: otherTradeKeys.public, // no live session uses this key
    );
    ordersController.add(event);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(await storedRequestIds(), isNot(contains(333)),
        reason: 'the recipient must match a live session trade key');
    expect(
      await EventStorage(db: db).hasItem(event.id!),
      isFalse,
    );
  });
}

class _FixedSettingsNotifier extends SettingsNotifier {
  _FixedSettingsNotifier(String mostroPublicKey)
      : super(MockSharedPreferencesAsync()) {
    state = Settings(
      relays: const [],
      fullPrivacyMode: false,
      mostroPublicKey: mostroPublicKey,
    );
  }
}

class _FakeSessionNotifier extends SessionNotifier {
  _FakeSessionNotifier(Ref ref)
      : super(ref, MockSessionStorage(), MockSettings()) {
    state = const [];
  }

  void emit(List<Session> sessions) => state = sessions;
}
