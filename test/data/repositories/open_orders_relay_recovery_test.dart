import 'dart:async';

import 'package:dart_nostr/nostr/model/event/event.dart';
import 'package:dart_nostr/nostr/model/request/request.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/mostro/mostro_instance.dart';
import 'package:satonero_mobile/data/repositories/open_orders_repository.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/services/nostr_service.dart';

/// Relay recovery: the create-order form is gated on the node's kind-38385
/// info event, and that event can only arrive over a relay that is actually
/// connected. When the relay that took the first REQ refuses new handshakes
/// (relay.damus.io answers with HTTP 503) or only holds a stale copy, the app
/// has to re-ask once another relay comes alive - without a restart.
///
/// These tests pin that lifecycle: a relay generation change re-issues the
/// REQ (debounced, replacing the old subscription instead of stacking), an
/// on-demand kind-38385 REQ goes out when the info is still missing, and the
/// freshly recovered info is what the send paths then use.
class _RecoveringNostrService extends NostrService {
  final StreamController<NostrEvent> _events =
      StreamController<NostrEvent>.broadcast();
  final StreamController<int> _generations =
      StreamController<int>.broadcast();

  /// Standing REQs (issued with an `onEose` callback: the order + info one).
  int standingRequests = 0;

  /// One-shot on-demand REQs (issued without `onEose`).
  int onDemandRequests = 0;
  NostrRequest? lastOnDemandRequest;
  NostrRequest? lastStandingRequest;

  @override
  bool get isInitialized => true;

  @override
  int get liveRelayCount => 1;

  @override
  Stream<int> get relayGenerationStream => _generations.stream;

  void relayComesAlive(int generation) => _generations.add(generation);

  void deliver(NostrEvent event) => _events.add(event);

  @override
  Stream<NostrEvent> subscribeToEvents(
    NostrRequest request, {
    void Function(String relay)? onEose,
  }) {
    if (onEose == null) {
      onDemandRequests++;
      lastOnDemandRequest = request;
    } else {
      standingRequests++;
      lastStandingRequest = request;
    }
    return _events.stream;
  }

  Future<void> dispose() async {
    await _events.close();
    await _generations.close();
  }
}

void main() {
  const mostroPubkey = 'mostro-pubkey';

  late _RecoveringNostrService nostr;
  late OpenOrdersRepository repo;

  final savedDebounce = OpenOrdersRepository.relayResubscribeDebounce;
  final savedInterval = OpenOrdersRepository.infoRequestMinInterval;
  final savedLifetime = OpenOrdersRepository.infoRequestLifetime;

  NostrEvent info({required int ageSeconds, int pow = 0}) => NostrEvent(
        id: 'info-$ageSeconds-$pow',
        kind: infoEventKind,
        content: '',
        sig: '',
        pubkey: mostroPubkey,
        createdAt: DateTime.now().subtract(Duration(seconds: ageSeconds)),
        tags: [
          ['d', 'mostro'],
          ['z', 'info'],
          ['pow', '$pow'],
        ],
      );

  void buildRepo({List<String> relays = const ['wss://relay.a']}) {
    repo = OpenOrdersRepository(
      nostr,
      Settings(
        relays: relays,
        fullPrivacyMode: false,
        mostroPublicKey: mostroPubkey,
      ),
    );
  }

  setUp(() {
    nostr = _RecoveringNostrService();
    OpenOrdersRepository.relayResubscribeDebounce =
        const Duration(milliseconds: 10);
    OpenOrdersRepository.infoRequestMinInterval = Duration.zero;
    OpenOrdersRepository.infoRequestLifetime = const Duration(seconds: 1);
  });

  tearDown(() async {
    repo.dispose();
    OpenOrdersRepository.relayResubscribeDebounce = savedDebounce;
    OpenOrdersRepository.infoRequestMinInterval = savedInterval;
    OpenOrdersRepository.infoRequestLifetime = savedLifetime;
    await nostr.dispose();
  });

  test('a relay that comes alive later gets the REQ re-issued', () async {
    buildRepo();
    expect(nostr.standingRequests, 1, reason: 'the initial REQ');

    // The first relay never answered (503 on the handshake), so no info event
    // arrived and the form is blocked. Another relay completes its handshake:
    // the service bumps the generation.
    nostr.relayComesAlive(1);
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(nostr.standingRequests, 2,
        reason: 'the new socket needs the order and node-info REQ');
    expect(
      nostr.lastStandingRequest!.filters.map((f) => f.kinds),
      containsAll([
        contains(orderEventKind),
        contains(infoEventKind),
      ]),
      reason: 'the re-issued REQ still asks for orders and the node info',
    );

    nostr.deliver(info(ageSeconds: 20, pow: 8));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(repo.mostroInstance, isNotNull,
        reason: 'the recovered relay delivered the info event');
    expect(repo.mostroInstance!.pow, 8);
  });

  test('a stale info event is ignored, the fresh copy on the other relay wins',
      () async {
    buildRepo();

    // nos.lol-style copy: older than the freshness bound, so it must not
    // become the node status (the form stays blocked rather than using it).
    nostr.deliver(info(ageSeconds: mostroInfoMaxAge.inSeconds + 3600, pow: 1));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(repo.mostroInstance, isNull);

    // The relay that has the node's current event answers.
    nostr.deliver(info(ageSeconds: 30, pow: 4));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(repo.mostroInstance, isNotNull);
    expect(repo.mostroInstance!.pow, 4);
  });

  test('a burst of relays coming alive re-issues the REQ once', () async {
    buildRepo();
    expect(nostr.standingRequests, 1);

    // Three relays recover within the debounce window (a reconnect storm).
    nostr.relayComesAlive(1);
    nostr.relayComesAlive(2);
    nostr.relayComesAlive(3);
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(nostr.standingRequests, 2,
        reason: 'one debounced REQ, not one per relay');
  });

  test('two separate outages each re-issue the REQ, never stacking', () async {
    buildRepo();
    expect(nostr.standingRequests, 1);

    nostr.relayComesAlive(1);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(nostr.standingRequests, 2);

    nostr.relayComesAlive(2);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(nostr.standingRequests, 3,
        reason: 'each recovery replaces the subscription with a fresh REQ');
  });

  test('a relay added from the node kind-10002 list is subscribed when alive',
      () async {
    buildRepo();
    expect(nostr.standingRequests, 1);

    // The node's kind-10002 list brought a new relay; the service added it to
    // the active set and it has now completed its handshake.
    repo.updateSettings(Settings(
      relays: const ['wss://relay.a', 'wss://relay.from-10002'],
      fullPrivacyMode: false,
      mostroPublicKey: mostroPubkey,
    ));
    nostr.relayComesAlive(1);
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(nostr.standingRequests, 2,
        reason: 'the newly discovered relay has no REQ on its socket yet');

    nostr.deliver(info(ageSeconds: 15, pow: 2));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(repo.mostroInstance!.pow, 2);
  });

  test('awaitMostroInstance asks the relays on demand when nothing is cached',
      () async {
    buildRepo();

    final pending = repo.awaitMostroInstance(
      timeout: const Duration(milliseconds: 40),
    );
    await Future<void>.delayed(Duration.zero);

    expect(nostr.onDemandRequests, 1,
        reason: 'a one-shot kind-38385 REQ goes to every connected relay');
    expect(
      nostr.lastOnDemandRequest!.filters.single.kinds,
      [infoEventKind],
    );
    expect(
      nostr.lastOnDemandRequest!.filters.single.authors,
      [mostroPubkey],
    );

    // Nothing answers in time: the caller degrades instead of hanging.
    expect(await pending, isNull);
  });

  test('a timeout is followed by recovery when the relay answers later',
      () async {
    buildRepo();

    expect(
      await repo.awaitMostroInstance(timeout: const Duration(milliseconds: 30)),
      isNull,
    );
    expect(repo.mostroInstance, isNull);

    // The relay (re)connects and its REQ reaches the node.
    nostr.relayComesAlive(1);
    nostr.deliver(info(ageSeconds: 10, pow: 6));
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(repo.mostroInstance, isNotNull,
        reason: 'the recovered relay delivers the info the timeout missed');

    // The next await resolves from the cache, without a new on-demand REQ.
    final before = nostr.onDemandRequests;
    final again = await repo.awaitMostroInstance(
      timeout: const Duration(milliseconds: 30),
    );
    expect(again, isNotNull);
    expect(again!.pow, 6);
    expect(nostr.onDemandRequests, before);
  });

  test('repeated awaits share one on-demand REQ', () async {
    OpenOrdersRepository.infoRequestMinInterval = const Duration(minutes: 1);
    buildRepo();

    final a =
        repo.awaitMostroInstance(timeout: const Duration(milliseconds: 20));
    final b =
        repo.awaitMostroInstance(timeout: const Duration(milliseconds: 20));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(await a, isNull);
    expect(await b, isNull);

    expect(nostr.onDemandRequests, 1,
        reason: 'the rate limit keeps the form, restore and send paths from '
            'multiplying the REQ on every relay');
  });

  test('the recovered info carries the limits the create-order form needs',
      () async {
    buildRepo();

    // Blocked state: no info, await times out.
    expect(
      await repo.awaitMostroInstance(timeout: const Duration(milliseconds: 20)),
      isNull,
    );

    // A fresh node event with real limits arrives after the relay recovers.
    nostr.relayComesAlive(1);
    nostr.deliver(NostrEvent(
      id: 'info-fresh',
      kind: infoEventKind,
      content: '',
      sig: '',
      pubkey: mostroPubkey,
      createdAt: DateTime.now().subtract(const Duration(seconds: 5)),
      tags: [
        ['d', 'mostro'],
        ['z', 'info'],
        ['pow', '0'],
        ['min_order_amount', '100'],
        ['max_order_amount', '1000000'],
        ['protocol_version', '2'],
      ],
    ));
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final instance = await repo.awaitMostroInstance(
      timeout: const Duration(milliseconds: 20),
    );
    expect(instance, isNotNull);
    expect(instance!.minOrderAmount, 100);
    expect(instance.maxOrderAmount, 1000000);
  });
}
