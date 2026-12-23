import 'dart:async';
import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nip44/nip44.dart';
import 'package:satonero_mobile/data/models/enums/action.dart';
import 'package:satonero_mobile/data/models/session.dart';
import 'package:satonero_mobile/data/repositories/open_orders_repository.dart';
import 'package:satonero_mobile/data/repositories/session_storage.dart';
import 'package:satonero_mobile/features/key_manager/key_derivator.dart';
import 'package:satonero_mobile/features/key_manager/key_manager.dart';
import 'package:satonero_mobile/features/key_manager/key_manager_provider.dart';
import 'package:satonero_mobile/features/key_manager/key_storage.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_notifier.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/features/telegram/telegram_link_provider.dart';
import 'package:satonero_mobile/features/telegram/telegram_link_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';
import 'package:satonero_mobile/shared/notifiers/session_notifier.dart';
import 'package:satonero_mobile/shared/providers/order_repository_provider.dart';
import 'package:satonero_mobile/shared/providers/nostr_service_provider.dart';
import 'package:satonero_mobile/shared/providers/session_notifier_provider.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';
import 'package:satonero_mobile/shared/utils/nostr_utils.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// How the fake's subscription ends, so the service's error paths are
/// exercised the way a real relay drop would exercise them.
enum _StreamFate {
  normal,

  /// The relay errors out while the request is in flight.
  error,

  /// The relay closes the subscription without an error.
  done,

  /// The node is not connected at all: subscribing throws.
  notConnected,
}

/// Stands in for the node, speaking exactly what the production daemon speaks:
/// it decrypts the published kind-14 the way `mostro-core`'s `unwrap_incoming`
/// does — the sender is the event author, the identity comes from the tuple's
/// proof, and an absent proof means identity == sender — then answers on the
/// author key with a `dm` envelope inside the same v2 tuple.
class _FakeNodeNostrService extends NostrService {
  _FakeNodeNostrService({
    required this.nodeKeys,
    required this.replyBody,
    this.streamFate = _StreamFate.normal,
    this.answerOp,
    this.replyRequestId,
    this.staleReplyBody,
    this.staleIsOld = false,
    this.cantDoReply = false,
    this.cantDoOtherRequest = false,
    this.cantDoReason = 'invalid_payload',
  });

  final NostrKeyPairs nodeKeys;

  /// The JSON body the node answers with, or null to stay silent.
  final Map<String, dynamic>? replyBody;

  /// When set, the reply is stamped with this op instead of the one that was
  /// asked for — modelling a mismatched or misrouted answer.
  final String? answerOp;

  /// When set, the reply carries this `request_id` instead of echoing the
  /// request's own — an answer belonging to another request.
  final int? replyRequestId;

  /// Emitted before the real answer, as an out-of-date reply to an earlier
  /// attempt on the same channel.
  final Map<String, dynamic>? staleReplyBody;

  /// Stamps [staleReplyBody] a minute in the past, modelling a relay replaying
  /// an older answer into the new subscription.
  final bool staleIsOld;

  /// When true, the node refuses the request with a `cant-do` echoing the
  /// request's own `request_id` — what the daemon's `manage_errors` sends.
  final bool cantDoReply;

  /// When true, the refusal carries a *different* `request_id`, as a trade
  /// refusal for the same key would.
  final bool cantDoOtherRequest;

  /// The refusal reason the node sends, e.g. `too_many_requests`.
  final String cantDoReason;

  /// When set, the subscription fails or closes instead of answering —
  /// modelling a dropped relay connection.
  final _StreamFate streamFate;

  final List<NostrEvent> published = [];
  final List<NostrRequest> requests = [];
  final StreamController<NostrEvent> _controller =
      StreamController<NostrEvent>.broadcast();

  String? seenAuthor;
  String? seenIdentity;
  bool? seenHadIdentityProof;
  bool? seenHadTradeSig;
  String? seenMarker;
  Map<String, dynamic>? seenControl;

  /// The `id` carried by the control DM, and whether the node's
  /// `MessageKind::verify()` would accept it.
  String? seenId;
  bool? seenVerifyPassed;

  /// The `request_id` the control DM carried; a refusal echoes it.
  int? seenRequestId;

  /// Which channel key carried the control message (`order` for SendDm).
  String? seenWrapperKey;

  /// How many replies the fake actually handed to the subscription.
  int deliveries = 0;

  /// What the last reply decrypts to when read back the way the service does,
  /// and why not when it fails.
  String? lastReplyPlaintext;
  Object? lastReplyDecryptError;

  /// Private key of the key that authored the DM, supplied by the test so the
  /// reply can be read back on the same code path the service uses.
  String? recipientPrivateForReadback;

  /// A UUID v4, as `uuid::Uuid::parse_str` accepts it.
  static final RegExp _uuidV4 = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  /// The `p` tag of the Telegram control subscription — the key the service
  /// expects the node to answer on.
  List<String>? get controlSubscriptionP {
    for (final request in requests) {
      for (final filter in request.filters) {
        final kinds = filter.kinds;
        final p = filter.p;
        if (kinds != null && kinds.contains(14) && p != null && p.isNotEmpty) {
          return p;
        }
      }
    }
    return null;
  }

  @override
  bool get isInitialized => true;

  @override
  Stream<NostrEvent> subscribeToEvents(
    NostrRequest request, {
    void Function(String)? onEose,
  }) {
    // The open-orders repository subscribes too; it must not be fed control
    // replies, which carry no order tags (its parser would throw). Only the
    // Telegram control subscription gets the stream.
    final wantsControl =
        request.filters.any((f) => f.kinds?.contains(14) ?? false) &&
            request.filters.any((f) => f.p != null && f.p!.isNotEmpty);
    // A disconnected node fails the control REQ the service opens, not the
    // background order subscription the repository started earlier.
    if (wantsControl && streamFate == _StreamFate.notConnected) {
      throw Exception('Nostr is not initialized. Call init() first.');
    }
    requests.add(request);
    return wantsControl ? _controller.stream : const Stream.empty();
  }

  @override
  Future<void> publishEvent(NostrEvent event) async {
    published.add(event);

    final plaintext = await Nip44.decryptMessage(
      event.content!,
      nodeKeys.private,
      event.pubkey,
    );
    final tuple = jsonDecode(plaintext) as List<dynamic>;
    final messageMap = tuple[0] as Map<String, dynamic>;
    final tradeSig = tuple.length > 1 ? tuple[1] : null;
    final identityProof = tuple.length > 2 ? tuple[2] : null;

    seenAuthor = event.pubkey;
    seenHadTradeSig = tradeSig != null;
    seenHadIdentityProof = identityProof != null;
    seenIdentity =
        identityProof is List ? identityProof[0] as String : event.pubkey;

    final dm = messageMap['dm'] as Map<String, dynamic>?;
    final wrapperKey = messageMap.keys.firstWhere(
      (k) => k != 'satonero_telegram',
      orElse: () => '<none>',
    );
    seenWrapperKey = wrapperKey;
    // The app wraps every non-restore action under its action channel key, so
    // accept whichever key carries the kind rather than assuming `dm`.
    final envelope = dm ?? (messageMap[wrapperKey] as Map<String, dynamic>?);
    final payload = envelope?['payload'] as Map<String, dynamic>?;
    final text = payload?['text_message'] as String?;

    // Mirror `MessageKind::verify()` for `Action::SendDm` one-to-one: the
    // message must carry an `id`, and satonero-core parses that `id` as a
    // `Uuid`. A control DM that fails this is dropped by the node with no
    // reply at all — it must not be answered here either.
    final rawId = envelope?['id'];
    seenId = rawId as String?;
    seenRequestId = (envelope?['request_id'] as num?)?.toInt();
    seenVerifyPassed =
        rawId is String && _uuidV4.hasMatch(rawId) && text != null;
    if (seenVerifyPassed != true) return;

    if (text != null) {
      final control = jsonDecode(text) as Map<String, dynamic>;
      seenMarker = control['satonero_telegram'] as String?;
      seenControl = control;
    }

    final body = replyBody;
    if (body == null) {
      // The node refused the control DM: it answers with the protocol's
      // `cant-do` envelope rather than a telegram body.
      if (cantDoReply || cantDoOtherRequest) {
        _controller.add(
          await _buildRawReply(
            author: event.pubkey,
            inner: {
              'cant-do': {
                'version': 2,
                'action': 'cant-do',
                // The daemon echoes the incoming message's request_id; a trade
                // refusal for this key carries a different one.
                'request_id': cantDoOtherRequest
                    ? (seenRequestId ?? 0) + 1
                    : seenRequestId,
                'payload': {'cant_do': cantDoReason},
              },
            },
          ),
        );
        return;
      }
      // A dead subscription must still surface as an error, not silence.
      switch (streamFate) {
        case _StreamFate.error:
          _controller.addError(Exception('relay closed the socket'));
        case _StreamFate.done:
          unawaited(_controller.close());
        case _StreamFate.normal:
        case _StreamFate.notConnected:
          break;
      }
      return;
    }
    // An out-of-date answer to an earlier attempt on the same channel, sent
    // before the real one. The service must not adopt it — its `request_id`
    // belongs to the earlier attempt, not to this request.
    final stale = staleReplyBody;
    if (stale != null) {
      _controller.add(await _buildReply(
        author: event.pubkey,
        body: stale,
        publishedAt: staleIsOld
            ? DateTime.now().subtract(const Duration(minutes: 1))
            : null,
        // A different attempt's id: the daemon echoes the id of the request
        // that caused the reply, and this one came from an earlier request.
        requestId: (seenRequestId ?? 0) + 1,
      ));
    }
    final reply = await _buildReply(
      author: event.pubkey,
      body: answerOp == null ? body : {...body, 'op': answerOp},
      requestId: replyRequestId ?? seenRequestId,
    );
    // Record the readback BEFORE handing the reply over, so a failure to
    // deliver still leaves evidence of whether the fixture itself is sound.
    await _recordReplyReadback(reply);
    if (!_controller.hasListener) {
      throw StateError('fake node: no subscriber for the reply');
    }
    _controller.add(reply);
    deliveries++;
  }

  /// Reads the freshly built reply the way the service will: decrypt with the
  /// recipient's private key and verify the node authored it. The test
  /// installs the recipient key so the fixture is checked against the same
  /// code path the service uses.
  Future<void> _recordReplyReadback(NostrEvent reply) async {
    final privateKey = recipientPrivateForReadback;
    if (privateKey == null) return;
    try {
      lastReplyPlaintext = await NostrUtils.decryptNIP44DirectEvent(
        reply,
        privateKey,
        expectedAuthor: nodeKeys.public,
      );
      lastReplyDecryptError = null;
    } catch (e) {
      lastReplyPlaintext = null;
      lastReplyDecryptError = e;
    }
  }

  Future<NostrEvent> _buildReply({
    required String author,
    required Map<String, dynamic> body,
    DateTime? publishedAt,
    int? requestId,
  }) =>
      _buildRawReply(
        author: author,
        publishedAt: publishedAt,
        inner: {
          'dm': {
            'version': 2,
            // The daemon echoes the request's id in the outer MessageKind.
            'request_id': requestId,
            'trade_index': null,
            'action': Action.sendDm.value,
            'payload': {'text_message': jsonEncode(body)},
          },
        },
      );

  /// Encrypts an arbitrary inner envelope to [author], signed by the node.
  Future<NostrEvent> _buildRawReply({
    required String author,
    required Map<String, dynamic> inner,
    DateTime? publishedAt,
  }) async {
    final plaintext = jsonEncode([inner, null, null]);
    final encrypted =
        await Nip44.encryptMessage(plaintext, nodeKeys.private, author);
    return NostrEvent.fromPartialData(
      kind: 14,
      content: encrypted,
      keyPairs: nodeKeys,
      tags: [
        ['p', author],
      ],
      createdAt: publishedAt ?? DateTime.now(),
    );
  }

  Future<void> disposeController() => _controller.close();
}

/// Returns a fixed kind-38385 info event, so no live node is needed.
class _FixedInstanceRepository extends OpenOrdersRepository {
  _FixedInstanceRepository(super.nostrService, super.settings, this._info);

  /// Null models a node whose kind-38385 has not arrived.
  final NostrEvent? _info;

  @override
  Future<NostrEvent?> awaitMostroInstance({
    Duration timeout = mostroInstanceWaitTimeout,
  }) async =>
      _info;
}

class _FixedSessionNotifier extends SessionNotifier {
  // The parent's storage/settings parameters are private, so they cannot be
  // forwarded as super parameters.
  // ignore: use_super_parameters
  _FixedSessionNotifier(Ref ref, SessionStorage storage, Settings settings)
      : super(ref, storage, settings);

  void seed(List<Session> sessions) => state = sessions;
}

/// Seeded settings so the service reads the node pubkey without storage IO.
class _FixedSettingsNotifier extends SettingsNotifier {
  _FixedSettingsNotifier(super.prefs, Settings seed) {
    state = seed;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final nodeKeys = NostrKeyPairs(
    private:
        '0000000000000000000000000000000000000000000000000000000000000009',
  );
  final masterKeys = NostrKeyPairs(
    private:
        '0000000000000000000000000000000000000000000000000000000000000001',
  );
  final tradeKeys = NostrKeyPairs(
    private:
        '0000000000000000000000000000000000000000000000000000000000000002',
  );

  late KeyManager keyManager;
  late SessionStorage sessionStorage;
  late Settings settings;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();

    final derivator = KeyDerivator("m/44'/1237'/38383'/0");
    keyManager = KeyManager(
      KeyStorage(
        secureStorage: const FlutterSecureStorage(),
        sharedPrefs: SharedPreferencesAsync(),
      ),
      derivator,
    );
    keyManager.masterKeyPair = masterKeys;

    final db = await newDatabaseFactoryMemory().openDatabase('telegram.db');
    sessionStorage = SessionStorage(keyManager, db: db);

    settings = Settings(
      relays: const [],
      fullPrivacyMode: false,
      mostroPublicKey: nodeKeys.public,
    );
  });

  List<Override> overridesFor(
    _FakeNodeNostrService node, {
    required NostrEvent? info,
    List<Session> sessions = const [],
  }) =>
      [
        sharedPreferencesProvider.overrideWithValue(SharedPreferencesAsync()),
        settingsProvider.overrideWith(
          (ref) => _FixedSettingsNotifier(SharedPreferencesAsync(), settings),
        ),
        keyManagerProvider.overrideWithValue(keyManager),
        sessionNotifierProvider.overrideWith((ref) {
          final notifier =
              _FixedSessionNotifier(ref, sessionStorage, settings);
          notifier.seed(sessions);
          return notifier;
        }),
        nostrServiceProvider.overrideWithValue(node),
        orderRepositoryProvider.overrideWith(
          (ref) => _FixedInstanceRepository(
            ref.watch(nostrServiceProvider),
            settings,
            info,
          ),
        ),
      ];

  ProviderContainer buildContainer({
    required _FakeNodeNostrService node,
    List<Session> sessions = const [],
    NostrEvent? info,
  }) {
    return ProviderContainer(
      overrides: overridesFor(
        node,
        info: info ?? _infoEvent(nodeKeys),
        sessions: sessions,
      ),
    );
  }

  Map<String, dynamic> statusBody({
    String state = 'linked',
    bool notifications = false,
  }) =>
      {
        'satonero_telegram': 'v1',
        'ok': true,
        'op': 'status',
        'status': {
          'state': state,
          'bot_username': 'satonerobot',
          'bot_id': 42,
          'linked': state == 'linked',
          'notifications_enabled': notifications,
        },
      };

  group('without a trade session (fresh install)', () {
    test('status travels from the master key and is parsed', () async {
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(notifications: true),
      )..recipientPrivateForReadback = masterKeys.private;
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      // The reply is addressed to the node's pubkey, so the service's
      // `expectedAuthor` must be that same key or it drops every answer.
      expect(container.read(settingsProvider).mostroPublicKey, nodeKeys.public);

      Object? callError;
      TelegramLinkStatus? status;
      try {
        status = await container.read(telegramLinkServiceProvider).status();
      } catch (e) {
        callError = e;
      }

      // Evidence first: if the fixture itself cannot be read back, the
      // service had nothing usable to parse and the failure is the test's.
      expect(node.lastReplyDecryptError, isNull);
      expect(node.lastReplyPlaintext, isNotNull);
      expect(node.deliveries, 1);
      expect(callError, isNull);
      expect(node.seenWrapperKey, 'order');

      // The DM is authored by the master key, so the node sees
      // identity == sender and answers on that same key.
      expect(node.seenAuthor, masterKeys.public);
      expect(node.seenIdentity, masterKeys.public);
      expect(node.seenHadIdentityProof, isFalse);
      expect(node.seenMarker, 'v1');
      expect(node.seenControl?['op'], 'status');
      expect(node.controlSubscriptionP, [masterKeys.public]);

      expect(status!.state, 'linked');
      expect(status.botUsername, 'satonerobot');
      expect(status.linked, isTrue);
      expect(status.notificationsEnabled, isTrue);
    });

    test('the control DM carries a UUID id the node will verify', () async {
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await container.read(telegramLinkServiceProvider).status();

      // `MessageKind::verify()` requires `SendDm` to carry an `id`, and
      // satonero-core parses that `id` as a `Uuid`. Without it the node drops
      // the control DM silently and the app can only time out.
      expect(node.seenVerifyPassed, isTrue);
      expect(
        node.seenId,
        matches(RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        )),
      );
    });

    test('a node that never answers fails as a timeout', () async {
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: null,
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      // The request is published and would verify, but the node stays silent;
      // the caller must get a typed timeout instead of hanging.
      await expectLater(
        container.read(telegramLinkServiceProvider).status(),
        throwsA(isA<TelegramLinkException>().having(
          (e) => e.kind,
          'kind',
          TelegramLinkFailure.timeout,
        )),
      );
      expect(node.published, hasLength(1));
      expect(node.seenVerifyPassed, isTrue);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('connect sends op, token and reports the pairing link', () async {
      const token = '123456:AAH-fake-token-for-tests';
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: {
          'satonero_telegram': 'v1',
          'ok': true,
          'op': 'connect',
          'status': {
            'state': 'pending',
            'bot_username': 'satonerobot',
            'bot_id': 42,
            'linked': false,
            'start_link': 'https://t.me/satonerobot?start=nonce',
            'notifications_enabled': true,
          },
        },
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      final status =
          await container.read(telegramLinkServiceProvider).connect(token);

      expect(node.seenControl?['op'], 'connect');
      expect(node.seenControl?['token'], token);
      expect(node.seenAuthor, masterKeys.public);
      expect(node.seenIdentity, masterKeys.public);
      expect(status.state, 'pending');
      expect(status.hasBot, isTrue);
      expect(status.notificationsEnabled, isTrue);
      expect(status.botLink.toString(),
          'https://t.me/satonerobot?start=nonce');
    });

    test('notifications OFF then ON round-trips through the node', () async {
      for (final enabled in [false, true]) {
        final node = _FakeNodeNostrService(
          nodeKeys: nodeKeys,
          replyBody: {
            'satonero_telegram': 'v1',
            'ok': true,
            'op': 'notifications',
            'status': {
              'state': 'linked',
              'bot_username': 'satonerobot',
              'bot_id': 42,
              'linked': true,
              'notifications_enabled': enabled,
            },
          },
        );
        final container = buildContainer(node: node);
        addTearDown(container.dispose);
        addTearDown(node.disposeController);

        final status = await container
            .read(telegramLinkServiceProvider)
            .setNotifications(enabled);

        expect(node.seenControl?['op'], 'notifications');
        expect(node.seenControl?['enabled'], enabled);
        expect(status.notificationsEnabled, enabled);
      }
    });

    test('disconnect clears the link', () async {
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: {
          'satonero_telegram': 'v1',
          'ok': true,
          'op': 'disconnect',
          'status': {
            'state': 'none',
            'bot_username': null,
            'bot_id': null,
            'linked': false,
            'notifications_enabled': false,
          },
        },
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      final status =
          await container.read(telegramLinkServiceProvider).disconnect();

      expect(node.seenControl?['op'], 'disconnect');
      expect(status.state, 'none');
      expect(status.hasBot, isFalse);
      expect(status.linked, isFalse);
    });

    test('a daemon refusal becomes a typed, user-facing failure', () async {
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: {
          'satonero_telegram': 'v1',
          'ok': false,
          'op': 'connect',
          'error': 'invalid token',
        },
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await expectLater(
        container.read(telegramLinkServiceProvider).connect('bad'),
        throwsA(isA<TelegramLinkException>().having(
          (e) => e.kind,
          'kind',
          TelegramLinkFailure.invalidToken,
        )),
      );
    });

    test('an unreachable node is reported as unreachable', () async {
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: {
          'satonero_telegram': 'v1',
          'ok': false,
          'op': 'connect',
          'error': 'telegram unreachable',
        },
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await expectLater(
        container.read(telegramLinkServiceProvider).connect('t'),
        throwsA(isA<TelegramLinkException>().having(
          (e) => e.kind,
          'kind',
          TelegramLinkFailure.unreachable,
        )),
      );
    });

    test('a relay error fails at once instead of waiting out the deadline',
        () async {
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: null,
        streamFate: _StreamFate.error,
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      final started = DateTime.now();
      await expectLater(
        container.read(telegramLinkServiceProvider).status(),
        throwsA(isA<TelegramLinkException>().having(
          (e) => e.kind,
          'kind',
          TelegramLinkFailure.unreachable,
        )),
      );
      // The whole point: no 20s wait when the transport is already gone.
      expect(DateTime.now().difference(started), lessThan(const Duration(seconds: 10)));
    });

    test('a subscription that closes early fails without hanging', () async {
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: null,
        streamFate: _StreamFate.done,
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await expectLater(
        container.read(telegramLinkServiceProvider).status(),
        throwsA(isA<TelegramLinkException>().having(
          (e) => e.kind,
          'kind',
          TelegramLinkFailure.unreachable,
        )),
      );
    });

    test('a node that is not connected reports reachability, not a crash',
        () async {
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: null,
        streamFate: _StreamFate.notConnected,
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      // The service must translate the platform exception into its own type.
      await expectLater(
        container.read(telegramLinkServiceProvider).status(),
        throwsA(isA<TelegramLinkException>().having(
          (e) => e.kind,
          'kind',
          TelegramLinkFailure.unreachable,
        )),
      );
    });

    test('a reply carrying another op is never adopted', () async {
      // The node answers, but stamped `status` while `connect` is in flight.
      // Adopting it would report a connect that never happened.
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(notifications: true),
        answerOp: 'status',
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await expectLater(
        container.read(telegramLinkServiceProvider).connect('123:AA'),
        throwsA(isA<TelegramLinkException>().having(
          (e) => e.kind,
          'kind',
          TelegramLinkFailure.timeout,
        )),
      );
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('a stale reply does not settle a later request', () async {
      // An earlier attempt's answer arrives first on the same channel; only
      // the current op may complete the call.
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(state: 'none'),
        staleReplyBody: {
          'satonero_telegram': 'v1',
          'ok': true,
          'op': 'notifications',
          'status': {
            'state': 'linked',
            'bot_username': 'stale-bot',
            'bot_id': 7,
            'linked': true,
            'notifications_enabled': true,
          },
        },
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      final status = await container.read(telegramLinkServiceProvider).status();

      expect(status.state, 'none');
      expect(status.botUsername, 'satonerobot');
    });

    test('a same-op reply with another request_id is rejected', () async {
      // The node echoes the request's id in the outer MessageKind, so a reply
      // carrying a different id belongs to another attempt — even when the op
      // and body match. This is the gap a request_id correlation closes.
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(state: 'none', notifications: false),
        staleReplyBody: statusBody(state: 'linked', notifications: true),
        staleIsOld: true,
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      final status = await container.read(telegramLinkServiceProvider).status();

      // The other attempt's answer said linked; ours says none.
      expect(status.state, 'none');
      expect(status.notificationsEnabled, isFalse);
    });

    test('a reply carrying a foreign request_id cannot settle the request',
        () async {
      // Even a reply published in the same second, with the same op and a
      // successful body, is ignored when its request_id is not ours.
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(state: 'linked'),
        replyRequestId: 999999999,
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await expectLater(
        container.read(telegramLinkServiceProvider).status(),
        throwsA(isA<TelegramLinkException>().having(
          (e) => e.kind,
          'kind',
          TelegramLinkFailure.timeout,
        )),
      );
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('overlapping control requests each get their own answer', () async {
      // Two status reads issued together must both resolve, and the service
      // must not interleave their subscriptions.
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      final service = container.read(telegramLinkServiceProvider);
      final results = await Future.wait([service.status(), service.status()]);

      // Serialised: one control REQ per call, and both answered.
      expect(results, hasLength(2));
      expect(results.every((s) => s.state == 'linked'), isTrue);
      expect(node.published, hasLength(2));
    });
  });

  group('with a trade session (existing behaviour)', () {
    late Session session;

    setUp(() {
      session = Session(
        masterKey: masterKeys,
        tradeKey: tradeKeys,
        keyIndex: 1,
        fullPrivacy: false,
        startTime: DateTime.now(),
        orderId: 'order-1',
      );
    });

    test('the DM is still authored by the trade key with the identity proof',
        () async {
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final container = buildContainer(node: node, sessions: [session]);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      final status = await container.read(telegramLinkServiceProvider).status();

      expect(node.seenAuthor, tradeKeys.public);
      expect(node.seenIdentity, masterKeys.public);
      expect(node.seenHadIdentityProof, isTrue);
      expect(node.seenHadTradeSig, isTrue);
      expect(node.controlSubscriptionP, [tradeKeys.public]);
      // The UUID id is required here too — the session path must stay valid.
      expect(node.seenVerifyPassed, isTrue);
      expect(status.state, 'linked');
    });

    test('a full-privacy session keeps identity == sender', () async {
      final private = Session(
        masterKey: masterKeys,
        tradeKey: tradeKeys,
        keyIndex: 1,
        fullPrivacy: true,
        startTime: DateTime.now(),
        orderId: 'order-2',
      );
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final container = buildContainer(node: node, sessions: [private]);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await container.read(telegramLinkServiceProvider).status();

      expect(node.seenAuthor, tradeKeys.public);
      expect(node.seenIdentity, tradeKeys.public);
      expect(node.seenHadIdentityProof, isFalse);
      expect(node.controlSubscriptionP, [tradeKeys.public]);
    });

    test('with several sessions the choice is deterministic, not list order',
        () async {
      // `sessionNotifier` emits sessions in map-insertion order, so
      // `sessions.first` would pick a different key on a different launch.
      // The service must prefer the newest trade whatever the list order.
      final older = Session(
        masterKey: masterKeys,
        tradeKey: NostrKeyPairs(
          private:
              '0000000000000000000000000000000000000000000000000000000000000003',
        ),
        keyIndex: 1,
        fullPrivacy: false,
        startTime: DateTime.now().subtract(const Duration(days: 3)),
        orderId: 'order-old',
      );

      // Run the same scenario for both list orders in one container each.
      for (final listOrder in ['newest-first', 'oldest-first']) {
        final node = _FakeNodeNostrService(
          nodeKeys: nodeKeys,
          replyBody: statusBody(),
        );
        final ordered = listOrder == 'newest-first'
            ? [session, older]
            : [older, session];
        final container = buildContainer(node: node, sessions: ordered);
        addTearDown(container.dispose);
        addTearDown(node.disposeController);

        await container.read(telegramLinkServiceProvider).status();

        expect(
          node.seenAuthor,
          tradeKeys.public,
          reason: 'newest trade must author the DM ($listOrder)',
        );
      }
    });

    test('with no usable session the master key authors the DM', () async {
      // The list holds only sessions the app cannot sign with, so the service
      // must fall back to the master key rather than build an envelope from a
      // key it cannot use. (A Session cannot actually carry an invalid scalar
      // — `NostrKeyPairs` refuses one — so "no usable session" is the empty
      // list, which is the same state a fresh install reaches.)
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final container = buildContainer(node: node, sessions: const []);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await container.read(telegramLinkServiceProvider).status();

      expect(node.seenAuthor, masterKeys.public,
          reason: 'no usable session means the master key authors the DM');
      expect(node.seenHadIdentityProof, isFalse);
    });

    test('a missing orderId is a defined tie-break, not a crash', () async {
      // `orderId` is nullable; the tie-breaker compares it as '' so a session
      // without one is ordered first, deterministically, rather than throwing
      // or depending on list position.
      final at = DateTime.now();
      final withOrder = Session(
        masterKey: masterKeys,
        tradeKey: NostrKeyPairs(private: '7'.padRight(64, '0')),
        keyIndex: 1,
        fullPrivacy: false,
        startTime: at,
        orderId: 'order-a',
      );
      final withoutOrder = Session(
        masterKey: masterKeys,
        tradeKey: NostrKeyPairs(private: '8'.padRight(64, '0')),
        keyIndex: 1,
        fullPrivacy: false,
        startTime: at,
        orderId: null,
      );
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final container = buildContainer(
        node: node,
        sessions: [withoutOrder, withOrder],
      );
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await container.read(telegramLinkServiceProvider).status();

      // '' sorts before 'order-a', so the session without an orderId wins.
      expect(node.seenAuthor, withoutOrder.tradeKey.public);
    });

    test('a session cannot hold an unusable trade key at all', () async {
      // Stronger than "skip a bad session": `NostrKeyPairs` derives the public
      // key in its constructor, so an out-of-range scalar cannot be wrapped in
      // a Session in the first place. The service's canonical-key filter is
      // still there as defence for a future constructor that permits it, but
      // the real guarantee is this.
      expect(
        () => NostrKeyPairs(
          private:
              'fffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141',
        ),
        throwsA(anything),
      );
      expect(
        () => NostrKeyPairs(private: 'not-a-key'),
        throwsA(anything),
      );
    });

    test('equal start times fall back to keyIndex, then orderId', () async {
      // Determinism has to survive identical sort values: several sessions can
      // share a start time, and the choice must still not depend on list order.
      final at = DateTime.now();
      Session make(String prefix, int index, String orderId) => Session(
            masterKey: masterKeys,
            tradeKey: NostrKeyPairs(
              // 64 hex chars: prefix + zero padding.
              private: prefix.padRight(64, '0'),
            ),
            keyIndex: index,
            fullPrivacy: false,
            startTime: at,
            orderId: orderId,
          );
      final lowIndex = make('5', 1, 'order-b');
      final highIndex = make('6', 2, 'order-a');

      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final container = buildContainer(
        node: node,
        sessions: [lowIndex, highIndex],
      );
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await container.read(telegramLinkServiceProvider).status();

      // keyIndex 2 wins over keyIndex 1 when start times tie.
      expect(node.seenAuthor, highIndex.tradeKey.public);
    });
  });

  group('node settings and protocol answers', () {
    test('first contact is still sent when the node has not advertised its '
        'settings', () async {
      // The kind-38385 event carries transport and difficulty, never identity:
      // the recipient is the pubkey this build verifies the node against, and
      // the reply is still checked against it. Blocking on the event made the
      // Telegram card unusable while the relays carrying it refused
      // connections, so the DM goes out on the documented defaults — the live
      // v2 transport and the difficulty a node asking for no work accepts.
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final container = ProviderContainer(
        overrides: overridesFor(node, info: null),
      );
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      final status = await container.read(telegramLinkServiceProvider).status();

      expect(status.state, 'linked');
      expect(node.published, hasLength(1),
          reason: 'a missing info event must not block the control DM');
      expect(node.published.single.kind, 14,
          reason: 'the default transport is the live v2 DM (kind 14)');
      expect(node.seenAuthor, masterKeys.public);
      expect(node.seenControl?['op'], 'status');
      expect(node.seenVerifyPassed, isTrue,
          reason: 'the node MessageKind::verify() must accept the envelope');
    });

    test('a session path also sends when the info event is missing', () async {
      // The base `pow` is unknown too, and the app's documented default for a
      // key that already has a trade is 0 — the same default the trade send
      // paths use after their own bounded wait.
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final session = Session(
        masterKey: masterKeys,
        tradeKey: NostrKeyPairs(
          private:
              '0000000000000000000000000000000000000000000000000000000000000002',
        ),
        keyIndex: 1,
        fullPrivacy: false,
        startTime: DateTime.now(),
        orderId: 'order-1',
      );
      final container = ProviderContainer(
        overrides: overridesFor(node, info: null, sessions: [session]),
      );
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      final status = await container.read(telegramLinkServiceProvider).status();

      expect(status.state, 'linked');
      expect(node.published, hasLength(1));
      expect(node.seenAuthor, session.tradeKey.public);
    });

    test('a legacy v1 node is refused before spending the send', () async {
      // A node advertising the v1 transport has no Telegram support to link to,
      // and its answers arrive as kind-1059 gift wraps this listener does not
      // read. Refusing says that instead of publishing a request that could
      // only wait out the whole deadline.
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final container = ProviderContainer(
        overrides: overridesFor(
          node,
          info: _infoEvent(nodeKeys, protocolVersion: 1),
        ),
      );
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await expectLater(
        container.read(telegramLinkServiceProvider).status(),
        throwsA(isA<TelegramLinkException>().having(
          (e) => e.kind,
          'kind',
          TelegramLinkFailure.unavailable,
        )),
      );
      expect(node.published, isEmpty);
    });

    test('a non-zero first-contact difficulty is mined into the event',
        () async {
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final container = ProviderContainer(
        overrides: overridesFor(
          node,
          info: _infoEvent(nodeKeys, powFirstContact: 8),
        ),
      );
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await container.read(telegramLinkServiceProvider).status();

      final published = node.published.single;
      // NIP-13: the event id must carry at least the advertised difficulty.
      final id = published.id!;
      var bits = 0;
      for (final digit in id.split('')) {
        final v = int.parse(digit, radix: 16);
        if (v == 0) {
          bits += 4;
          continue;
        }
        bits += v.bitLength - 1;
        break;
      }
      expect(bits, greaterThanOrEqualTo(8));
    });

    test('a refusal echoing this request fails it at once', () async {
      // The daemon answers a refused control DM with the protocol's `cant-do`
      // carrying the incoming message's `request_id` (see `manage_errors`).
      // Matching that id lets the request fail immediately instead of waiting
      // out the deadline for a reply that will never come.
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: null,
        cantDoReply: true,
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      final started = DateTime.now();
      await expectLater(
        container.read(telegramLinkServiceProvider).status(),
        throwsA(isA<TelegramLinkException>().having(
          (e) => e.kind,
          'kind',
          TelegramLinkFailure.unavailable,
        )),
      );
      expect(DateTime.now().difference(started),
          lessThan(const Duration(seconds: 10)));
      // The request carried a non-zero id, so the echo can match.
      expect(node.seenRequestId, isNotNull);
      expect(node.seenRequestId, greaterThan(0));
    }, timeout: const Timeout(Duration(seconds: 45)));

    test('a cant-do for another request does not settle this one', () async {
      // A refused trade action is addressed to the same key this subscription
      // listens on, with a different (or absent) request_id. Adopting it would
      // let an unrelated refusal abort a Telegram request, so it is ignored
      // and the request keeps waiting for its own answer.
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: null,
        cantDoOtherRequest: true,
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await expectLater(
        container.read(telegramLinkServiceProvider).status(),
        throwsA(isA<TelegramLinkException>().having(
          (e) => e.kind,
          'kind',
          TelegramLinkFailure.timeout,
        )),
      );
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('the request_id sent to the node is a safe positive integer',
        () async {
      // It must survive a JSON number round trip exactly (<= 2^53-1), be
      // non-zero, and differ between requests — a clock seed would repeat
      // after a restart.
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      final service = container.read(telegramLinkServiceProvider);
      await service.status();
      final first = node.seenRequestId;

      final second = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: statusBody(),
      );
      final container2 = buildContainer(node: second);
      addTearDown(container2.dispose);
      addTearDown(second.disposeController);
      await container2.read(telegramLinkServiceProvider).status();
      final other = second.seenRequestId;

      expect(first, isNotNull);
      expect(first, greaterThan(0));
      expect(first, lessThanOrEqualTo(0x1FFFFFFFFFFFFF));
      expect(other, isNotNull);
      expect(other, isNot(equals(first)));
    });

    test('a refused request with too_many_requests is not retried', () async {
      // The daemon refuses when its attempt guard is full. That is a
      // protocol refusal like any other: the caller sees it and nothing
      // re-sends the request automatically.
      final node = _FakeNodeNostrService(
        nodeKeys: nodeKeys,
        replyBody: null,
        cantDoReply: true,
        cantDoReason: 'too_many_requests',
      );
      final container = buildContainer(node: node);
      addTearDown(container.dispose);
      addTearDown(node.disposeController);

      await expectLater(
        container.read(telegramLinkServiceProvider).status(),
        throwsA(isA<TelegramLinkException>()),
      );
      // One publish only: no silent retry loop.
      expect(node.published, hasLength(1));
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
}

/// The node's kind-38385 info event: `protocol_version: 2`, `pow: 0`, which is
/// exactly what the production daemon at 71a12fc9 advertises.
NostrEvent _infoEvent(
  NostrKeyPairs nodeKeys, {
  int? powFirstContact,
  int protocolVersion = 2,
}) {
  return NostrEvent.fromPartialData(
    kind: 38385,
    content: '',
    keyPairs: nodeKeys,
    tags: [
      ['d', nodeKeys.public],
      ['mostro_version', '0.17.3'],
      ['protocol_version', '$protocolVersion'],
      ['pow', '0'],
      if (powFirstContact != null) ['pow_first_contact', '$powFirstContact'],
    ],
    createdAt: DateTime.now(),
  );
}
