import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/data/models/enums/storage_keys.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Switching the Mostro node must keep the relays the user added themselves.
///
/// `updateMostroInstance` used to reset `userRelays` alongside the blacklist.
/// Those relays describe how this device reaches Nostr, not which daemon it
/// talks to, so wiping them left the order book with no user relays at all -
/// and, when the bootstrap relays were the only other source, an empty book
/// that looked like a broken app. The blacklist is still cleared: it IS
/// per-daemon.
void main() {
  const nodeA =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const nodeB =
      'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

  late SharedPreferencesAsync prefs;

  Future<void> storeSettings(Settings s) => prefs.setString(
        SharedPreferencesKeys.appSettings.value,
        jsonEncode(s.toJson()),
      );

  Future<SettingsNotifier> load() async {
    final notifier = SettingsNotifier(prefs);
    await notifier.init();
    return notifier;
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    prefs = SharedPreferencesAsync();
    await storeSettings(
      Settings(
        relays: const ['wss://relay.damus.io', 'wss://nos.lol'],
        fullPrivacyMode: false,
        mostroPublicKey: nodeA,
        userRelays: const [
          {'url': 'wss://relay.damus.io', 'source': 'user'},
          {'url': 'wss://nos.lol', 'source': 'user'},
        ],
        blacklistedRelays: const ['wss://bad.relay'],
      ),
    );
  });

  test('a node switch keeps the user relays', () async {
    final notifier = await load();
    expect(notifier.state.mostroPublicKey, nodeA);
    expect(notifier.state.userRelays, hasLength(2));

    await notifier.updateMostroInstance(nodeB);

    expect(notifier.state.mostroPublicKey, nodeB);
    expect(
      notifier.state.userRelays.map((r) => r['url']).toList(),
      ['wss://relay.damus.io', 'wss://nos.lol'],
      reason: 'user relays must survive a Mostro node switch',
    );
  });

  test('a node switch still clears the per-daemon blacklist', () async {
    final notifier = await load();
    expect(notifier.state.blacklistedRelays, ['wss://bad.relay']);

    await notifier.updateMostroInstance(nodeB);

    expect(
      notifier.state.blacklistedRelays,
      isEmpty,
      reason: 'a relay banned by the previous node must not stay banned',
    );
  });

  test('the relay list itself is untouched by a node switch', () async {
    final notifier = await load();
    final before = List<String>.from(notifier.state.relays);

    await notifier.updateMostroInstance(nodeB);

    expect(notifier.state.relays, before);
  });

  test('re-selecting the same node changes nothing', () async {
    final notifier = await load();

    await notifier.updateMostroInstance(nodeA);

    expect(notifier.state.mostroPublicKey, nodeA);
    expect(notifier.state.userRelays, hasLength(2));
    expect(notifier.state.blacklistedRelays, ['wss://bad.relay']);
  });

  test('the kept user relays are persisted, not only held in memory',
      () async {
    final notifier = await load();
    await notifier.updateMostroInstance(nodeB);

    // A fresh notifier reads what actually reached storage.
    final reloaded = await load();

    expect(reloaded.state.mostroPublicKey, nodeB);
    expect(
      reloaded.state.userRelays.map((r) => r['url']).toList(),
      ['wss://relay.damus.io', 'wss://nos.lol'],
    );
  });
}
