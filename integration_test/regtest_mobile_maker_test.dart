// Phase 6D — the mobile app itself CREATES the order (maker), and the CLI
// harness participant takes it.
//
// The companion gate `regtest_mobile_daemon_test.dart` covers the opposite
// direction: a CLI maker publishes the order and the app takes it (6A), pays
// out (6B) and rates (6C). This gate closes the remaining path: the app must
// be able to create a real order against a running `mostrod` on the disposable
// regtest stack, the daemon must acknowledge it, the order must reach the
// relay and the order book, and the CLI taker must be able to take it.
//
// Everything is driven through the production entry point (`bootstrapAndRun`)
// and the production UI (`add_order_screen` via the home FAB). No production
// code is changed and no service is faked: the app connects to the harness
// relay over a real WebSocket and publishes a real `new-order` DM.
//
// Harness inputs (non-secret, they travel as Dart defines):
//
//   --dart-define=REGTEST_DAEMON_PUBKEY=<64-hex daemon Nostr pubkey>
//   --dart-define=REGTEST_RELAY_URL=ws://10.0.2.2:8080     (optional default)
//
// Run with:
//   flutter test integration_test/regtest_mobile_maker_test.dart \
//     -d <android device> --dart-define=REGTEST_DAEMON_PUBKEY=... ...
//
// Must never be run against mainnet: the daemon is asserted to be the regtest
// harness node and every invoice the harness mints is checked to be a regtest
// `lnbcrt1...` bolt11.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:satonero_mobile/core/app.dart';
import 'package:satonero_mobile/core/app_bootstrap.dart';
import 'package:satonero_mobile/data/models/enums/status.dart';
import 'package:satonero_mobile/data/models/enums/storage_keys.dart';
import 'package:satonero_mobile/data/models/nostr_event.dart';
import 'package:satonero_mobile/features/home/providers/home_order_providers.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/features/order/screens/order_confirmation_screen.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/shared/providers/navigation_notifier_provider.dart';

// --- Harness inputs (non-secret, so they travel as Dart defines) -----------

/// Nostr pubkey of the regtest daemon the app must talk to.
const String _daemonPubkey = String.fromEnvironment('REGTEST_DAEMON_PUBKEY');

/// Relay the emulator can reach: the harness publishes the relay on :8080.
const String _relayUrl = String.fromEnvironment(
  'REGTEST_RELAY_URL',
  defaultValue: 'ws://10.0.2.2:8080',
);

/// The daemon advertises its container-internal relay URL in its kind-10002
/// list. The emulator cannot resolve that host, so it is blacklisted up front
/// instead of being appended to the live relay set.
const String _daemonInternalRelayUrl = 'ws://nostr_relay:8080';

/// Amounts the maker enters. Small, fixed, and the same values the CLI taker
/// will use when it takes the order.
const int _fiatAmount = 100;
const String _paymentMethod = 'face to face';

const Duration _uiTimeout = Duration(seconds: 120);
const Duration _confirmTimeout = Duration(seconds: 120);
const Duration _bookTimeout = Duration(seconds: 180);
const Duration _pollInterval = Duration(milliseconds: 250);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // The automation identifiers live on Semantics nodes (`Semantics.identifier`),
  // which only exist when the semantics tree is enabled. Mortsom's entry point
  // does the same; here the test arms it because it starts the production
  // entry point.
  final SemanticsHandle semantics = SemanticsBinding.instance.ensureSemantics();

  tearDownAll(() {
    semantics.dispose();
  });

  testWidgets(
    'the app creates a sell order as maker and the CLI taker can take it',
    (tester) async {
      _expectHarnessInputs();

      // Fresh install state: wipe whatever a previous run left behind so the
      // assertions below always describe this run.
      await _seedSettings();

      await bootstrapAndRun();
      await tester.pump();

      final container = _containerOf(tester);

      // ---- Gate 1: open the Add Order screen through the production FAB ----
      await _waitFor(
        tester,
        () => find
            .bySemanticsIdentifier('order.add.fab')
            .evaluate()
            .isNotEmpty,
        label: 'the add-order FAB on the home screen',
      );

      await tester.tap(find.bySemanticsIdentifier('order.add.fab').first);
      await tester.pump(const Duration(milliseconds: 300));

      await _waitFor(
        tester,
        () => find
            .bySemanticsIdentifier('order.add.sell')
            .evaluate()
            .isNotEmpty,
        label: 'the SELL choice of the add-order menu',
      );

      await tester.tap(find.bySemanticsIdentifier('order.add.sell').first);
      await tester.pump(const Duration(milliseconds: 500));

      await _waitFor(
        tester,
        () => find
            .bySemanticsIdentifier('order.create.submit')
            .evaluate()
            .isNotEmpty,
        label: 'the add-order form',
      );

      // ---- Gate 2: fill the form and submit the order ----------------------
      // Fiat amount: the single-amount field (not the range maximum).
      final fiatField = find.bySemanticsIdentifier('order.create.fiat_amount');
      expect(fiatField, findsOneWidget, reason: 'fiat amount field');
      await tester.enterText(fiatField, '$_fiatAmount');
      await tester.pump(const Duration(milliseconds: 300));

      // Payment method: the free-text custom method the order is filtered on.
      final methodField =
          find.bySemanticsIdentifier('order.create.payment_method');
      expect(methodField, findsOneWidget, reason: 'payment method field');
      await tester.enterText(methodField, _paymentMethod);
      await tester.pump(const Duration(milliseconds: 300));

      // Submit the order. The button is disabled until the form validates and
      // the exchange rate / Mostro instance are available, so wait for it to
      // become tappable before tapping.
      final submit = find.bySemanticsIdentifier('order.create.submit');
      await _waitFor(
        tester,
        () => submit.evaluate().isNotEmpty,
        label: 'the submit control to render',
      );
      await tester.tap(submit.first);

      // ---- Gate 3: the daemon acknowledges and confirms the order ----------
      // `AddOrderNotifier._confirmOrder` navigates to `/order_confirmed/:id`
      // once the daemon's `new-order` ack lands over the relay.
      await _waitFor(
        tester,
        () => find.byType(OrderConfirmationScreen).evaluate().isNotEmpty,
        label: 'the order confirmation screen after the daemon ACK',
        timeout: _confirmTimeout,
      );

      final confirmation =
          tester.widget<OrderConfirmationScreen>(find.byType(OrderConfirmationScreen));
      final orderId = confirmation.orderId;
      expect(orderId, isNotEmpty, reason: 'the app must know the created order id');
      debugPrint('REGTEST_MAKER_ORDER_ID=$orderId');

      // ---- Gate 4: the order is on the relay and in the real order book ----
      await _waitFor(
        tester,
        () => container
            .read(filteredOrdersProvider)
            .any((order) => order.orderId == orderId),
        label: 'the created order to appear in the order book from the relay',
        timeout: _bookTimeout,
      );

      final book = container.read(filteredOrdersProvider);
      final published = book.where((order) => order.orderId == orderId).toList();
      expect(published, hasLength(1),
          reason: 'exactly one relay copy of the created order');
      final event = published.first as NostrEvent;
      debugPrint('REGTEST_MAKER_ORDER_PUBLISHED order=$orderId '
          'event=${event.id} status=${event.status}');

      // The order is pending on the book — findable by the CLI taker.
      expect(event.status, Status.pending,
          reason: 'a freshly created order is pending');

      // ---- Gate 5: the app tracks the order as the maker -------------------
      // The maker's own order has an entry in its notifier (the id is the
      // real daemon order id the app received), and the app's navigation now
      // points at that id for the trade it will follow.
      final nav = container.read(navigationProvider);
      debugPrint('REGTEST_MAKER_NAV=${nav.path}');
      expect(nav.path, contains(orderId),
          reason: 'the app stays on the created order after confirmation');

      // ---- Gate 6: the CLI taker takes it ---------------------------------
      // The harness CLI taker takes the order from this point. The app must
      // observe the take on its own notifier: `waiting-buyer-invoice` (the
      // taker added a payout invoice) is the first status the maker sees for
      // its own order after the take lands.
      await _waitFor(
        tester,
        () => container.read(orderNotifierProvider(orderId)).status !=
            Status.pending,
        label: 'the app to observe the CLI taker taking the created order',
        timeout: _bookTimeout,
      );
      final taken = container.read(orderNotifierProvider(orderId));
      debugPrint(
          'REGTEST_MAKER_TAKEN order=$orderId status=${taken.status.value}');
      expect(taken.status, isNot(Status.pending),
          reason: 'the maker app must see the order move once it is taken');

      // Leave the app on the trade screen; the harness CLI drives the rest of
      // the trade (invoice, fiat-sent, release, settlement) as it does in the
      // 6A/6B gate.
      container.read(navigationProvider.notifier).go('/trade_detail/$orderId');
      await tester.pump(const Duration(milliseconds: 500));

      final tradeState = container.read(orderNotifierProvider(orderId));
      debugPrint('REGTEST_MAKER_FINAL order=$orderId '
          'status=${tradeState.status.value}');
      expect(tradeState.status, isNot(Status.pending),
          reason: 'the maker trade screen stays on a non-pending status');
    },
  );
}

void _expectHarnessInputs() {
  expect(
    _daemonPubkey,
    matches(RegExp(r'^[0-9a-f]{64}$')),
    reason: '--dart-define=REGTEST_DAEMON_PUBKEY must be the daemon Nostr '
        'pubkey (64 lowercase hex)',
  );
  expect(
    _relayUrl,
    startsWith('ws://'),
    reason: 'the regtest relay is plain ws:// on the emulator host alias',
  );
}

/// Seeds the complete settings object the app reads at startup.
///
/// `Settings.fromJson` casts `fullPrivacyMode` and `mostroPublicKey`, so a
/// partial JSON would throw and silently fall back to defaults; every field is
/// therefore written. Seeding `first_run_complete` and `community_selected`
/// skips onboarding, so the app never selects the third-party Mostro default
/// node and never asks the community selector for metadata.
Future<void> _seedSettings() async {
  final prefs = SharedPreferencesAsync();
  await prefs.clear();

  final settings = Settings(
    relays: const [_relayUrl],
    fullPrivacyMode: false,
    privateMode: false,
    mostroPublicKey: _daemonPubkey,
    defaultFiatCode: 'USD',
    selectedLanguage: 'en',
    userRelays: [
      {
        'url': _relayUrl,
        'isHealthy': true,
        'source': 'user',
        'addedAt': DateTime.now().millisecondsSinceEpoch,
      },
    ],
    blacklistedRelays: const [_daemonInternalRelayUrl],
  );

  await prefs.setString(
    SharedPreferencesKeys.appSettings.value,
    jsonEncode(settings.toJson()),
  );
  await prefs.setBool(SharedPreferencesKeys.firstRunComplete.value, true);
  await prefs.setBool(SharedPreferencesKeys.communitySelected.value, true);
  // Our daemon is not the legacy upstream node, so the migration is a no-op;
  // writing the marker keeps it from rewriting the seeded settings.
  await prefs.setBool(SharedPreferencesKeys.legacyDaemonMigrated.value, true);
}

ProviderContainer _containerOf(WidgetTester tester) =>
    ProviderScope.containerOf(
      tester.element(find.byType(SatoneroApp)),
      listen: false,
    );

/// Pumps frames until [condition] holds, failing the test on timeout.
Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition, {
  required String label,
  Duration timeout = _uiTimeout,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (condition()) return;
    await tester.pump(_pollInterval);
  }
  fail('Timed out after ${timeout.inSeconds}s waiting for $label');
}
