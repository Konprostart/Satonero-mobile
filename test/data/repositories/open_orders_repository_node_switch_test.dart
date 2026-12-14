import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:satonero_mobile/data/repositories/open_orders_repository.dart';
import 'package:satonero_mobile/features/settings/settings.dart';

import '../../mocks.mocks.dart';

/// Changing the Mostro node must re-point the order book at the new daemon.
///
/// `OpenOrdersRepository.updateSettings` clears the cached book, drops the
/// previous node's kind-38385 info, and resubscribes. Both halves matter: a
/// resubscribe that keeps the old events shows orders the new node never
/// published, and a switch that does not resubscribe shows an empty book.
void main() {
  const nodeA =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const nodeB =
      'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

  late MockNostrService nostr;
  late StreamController<NostrEvent> relay;
  late StreamController<int> relayGeneration;
  late OpenOrdersRepository repo;

  Settings settings(String pubkey) => Settings(
        relays: const ['wss://relay.a'],
        fullPrivacyMode: false,
        mostroPublicKey: pubkey,
      );

  NostrEvent order(String id, {required String author, int createdAt = 100}) {
    return NostrEvent(
      id: 'event-$id-$createdAt-${author.substring(0, 6)}',
      kind: 38383,
      content: '',
      sig: '',
      pubkey: author,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdAt * 1000),
      tags: [
        ['d', id],
        ['z', 'order'],
        ['s', 'pending'],
      ],
    );
  }

  /// The author filter of every REQ issued so far, in order.
  List<List<String>> requestedAuthors() {
    final captured = verify(nostr.subscribeToEvents(captureAny,
            onEose: captureAnyNamed('onEose')))
        .captured;
    return [
      for (final request in captured.whereType<NostrRequest>())
        if (request.filters.isNotEmpty) request.filters.first.authors ?? const [],
    ];
  }

  setUp(() {
    relay = StreamController<NostrEvent>.broadcast();
    relayGeneration = StreamController<int>.broadcast();
    nostr = MockNostrService();
    when(nostr.isInitialized).thenReturn(true);
    when(nostr.relayGenerationStream).thenAnswer((_) => relayGeneration.stream);
    when(nostr.liveRelayCount).thenReturn(1);
    when(nostr.subscribeToEvents(any, onEose: anyNamed('onEose')))
        .thenAnswer((_) => relay.stream);
    repo = OpenOrdersRepository(nostr, settings(nodeA));
  });

  tearDown(() async {
    repo.dispose();
    await relay.close();
    await relayGeneration.close();
  });

  test('the first REQ targets the configured node', () {
    expect(requestedAuthors(), [
      [nodeA],
    ]);
  });

  test('a node switch resubscribes on the new author', () async {
    repo.updateSettings(settings(nodeB));

    final authors = requestedAuthors();
    expect(authors.length, 2, reason: 'one REQ for A, one for B');
    expect(authors.last, [nodeB], reason: 'the new REQ must target the new node');
  });

  test('a node switch issues exactly one new REQ, not a duplicate', () async {
    repo.updateSettings(settings(nodeB));

    expect(requestedAuthors().length, 2);
  });

  test('the stream delivering both authors only books the selected one',
      () async {
    // The REQ filters on `authors`, but one broadcast stream serves every
    // resubscription: after a switch a relay can still push the previous
    // author's events down the same funnel. The repository drops them.
    final seen = <List<NostrEvent>>[];
    final sub = repo.eventsStream.skip(1).listen(seen.add);
    addTearDown(sub.cancel);

    relay.add(order('a', author: nodeA));
    await Future<void>.delayed(const Duration(milliseconds: 150));

    repo.updateSettings(settings(nodeB));

    // A late event from the OLD author, as a relay replay would deliver.
    relay.add(order('stale', author: nodeA, createdAt: 101));
    await Future<void>.delayed(const Duration(milliseconds: 150));

    // `NostrEvent.id` is nullable; a null id cannot be the stale one.
    final ids = seen
        .expand((e) => e)
        .map((e) => e.id)
        .whereType<String>()
        .toList();
    expect(
      ids.where((id) => id.contains('stale')),
      isEmpty,
      reason: 'the previous node\'s orders must not survive the switch',
    );
  });

  test('switching to the same node does not resubscribe', () async {
    // The constructor issues exactly one REQ for the configured node.
    expect(requestedAuthors(), [
      [nodeA],
    ]);

    repo.updateSettings(settings(nodeA));

    // Mockito consumes recorded calls on `verify`, so this is a fresh
    // assertion: an identical settings snapshot must not issue another REQ.
    verifyNever(nostr.subscribeToEvents(any, onEose: anyNamed('onEose')));
  });

  test('switching back re-targets the original node', () async {
    repo.updateSettings(settings(nodeB));
    repo.updateSettings(settings(nodeA));

    // One REQ per settings change: constructor, A->B, B->A.
    final authors = requestedAuthors();
    expect(authors.length, 3);
    expect(authors.last, [nodeA]);
  });
}
