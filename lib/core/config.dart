import 'package:flutter/foundation.dart';
import 'package:satonero_mobile/core/test_environment.dart';
import 'package:satonero_mobile/core/config/communities.dart';
import 'package:satonero_mobile/core/legacy_daemon_migration.dart';

class Config {
  // Nostr configuration
  static const List<String> nostrRelays = [
    //'ws://127.0.0.1:7000',
    //'ws://192.168.1.103:7000',
    //'ws://10.0.2.2:7000', // mobile emulator
  ];

  /// Relay used first for a fresh install and relay discovery.
  static const String primaryRelay = 'wss://relay.damus.io';

  /// Fallback relay used when [primaryRelay] is unreachable, and the second
  /// half of the node's relay pair for a fresh install.
  static const String fallbackRelay = 'wss://nos.lol';

  // The Satonero node's own relay pair: the primary and the fallback that
  // serves the node while the primary refuses new connections. They are used
  // together (see `NostrService.effectiveRelays`), so a relay that answers the
  // WebSocket upgrade with HTTP 503 cannot hide the node while the other one
  // still serves it.
  static const List<String> nodeRelays = [primaryRelay, fallbackRelay];

  // Public bootstrap relays used only to discover a Mostro daemon's kind
  // 10002 relay list at cold start or when no discovered relay is reachable.
  // Satonero's primary relay is listed first, with a fallback second so one
  // unreachable relay never blocks a fresh install.
  static const List<String> bootstrapRelays = nodeRelays;

  /// Relays used for discovery when nothing else is configured. In the
  /// Mortsom test environment this is the seeded local relay list, never
  /// the public bootstrap relays: a disconnected local relay must produce a
  /// test failure, not public-network traffic (automation contract §3).
  static List<String> get discoveryRelays =>
      TestEnvironment.disableBootstrapFallback
          ? TestEnvironment.seedRelays
          : bootstrapRelays;

  // Derived from trustedCommunities. These are third-party Mostro
  // communities/daemons, not Satonero-operated services.
  static final List<Map<String, String>> trustedMostroNodes =
      trustedCommunities
          .map((c) => {
                'pubkey': c.pubkey,
                'name': c.region,
              })
          .toList();

  // Satonero public node pubkey used on a fresh install when no build pin is
  // given. The user can pick another community or add their own node.
  static const String defaultMostroPubKey = satoneroNodePubkey;

  // Mostro daemon pubkey used before the user selects one: the Satonero
  // public node by default, so a clean install is clearly Satonero. A build
  // may still override it explicitly via --dart-define=MOSTRO_PUB_KEY=<hex>;
  // the legacy upstream Mostro pubkey is never accepted as a build pin.
  static const String _buildMostroPubKey = String.fromEnvironment(
    'MOSTRO_PUB_KEY',
    defaultValue: '',
  );

  /// The legacy upstream pubkey is never accepted as a build pin. See
  /// [resolveBuildMostroPubKey].
  static final String mostroPubKey = _resolveDefaultMostroPubKey();

  static String _resolveDefaultMostroPubKey() {
    final pinned = resolveBuildMostroPubKey(_buildMostroPubKey);
    return pinned.isEmpty ? defaultMostroPubKey : pinned;
  }

  /// True when the build pinned the rejected legacy upstream pubkey.
  static bool get legacyBuildPinRejected => isLegacyBuildPin(_buildMostroPubKey);

  static const String dBName = 'mostro.db';
  static const String dBPassword = 'mostro';

  // Timeout for relay connections (WebSocket handshake per relay)
  static const Duration relayConnectionTimeout = Duration(seconds: 5);

  // Retry schedule for a relay whose WebSocket handshake never completed
  // (an unreachable host, or an HTTP 503 answering the upgrade request).
  // dart_nostr swallows that failure and never retries the handshake itself, so
  // the relay health monitor drives the retry: the first failure is retried on
  // the next watchdog tick, every following attempt doubles the delay up to the
  // cap, and the schedule resets once every relay is connected. Retrying
  // continues for as long as the app runs, so a relay that starts answering
  // again is picked up without the user clearing data or reinstalling.
  static const Duration relayConnectRetryInitialBackoff = Duration(seconds: 15);
  static const Duration relayConnectRetryMaxBackoff = Duration(minutes: 1);

  // Timeout for relay operations (EOSE responses, publish OK)
  static const Duration nostrOperationTimeout = Duration(seconds: 20);

  // Grace period for discovered relays to connect before engaging bootstrap.
  static const Duration relayDiscoveryTimeout = Duration(seconds: 6);

  static bool fullPrivacyMode = false;

  // Debug mode
  static bool get isDebug => !kReleaseMode;

  /// Console logging and full log verbosity. Deliberately [kDebugMode] and not
  /// [isDebug]: profile builds are for performance measurement and must not
  /// pay for per-call stack-trace capture and console formatting.
  static bool get verboseLogging => kDebugMode;

  /// Whether the add-relay validation accepts plain `ws://` towards local
  /// hosts (`localhost`, IPv4). True in the Mortsom test environment and in
  /// any non-release build (debug and profile); never in release builds.
  static bool get allowInsecureRelays =>
      TestEnvironment.allowInsecureRelays || isDebug;

  // Key derivation configuration
  static const String keyDerivationPath = "m/44'/1237'/38383'/0";

  static const int expirationSeconds = 900;
  static const int expirationHours = 24;
  static const int cleanupIntervalMinutes = 30;
  static const int sessionExpirationHours = 720;

  /// Upper bound for a pending range-order child session (persisted without an
  /// orderId while waiting for mostrod's child new-order message). The handoff
  /// resolves in seconds, so a record still unlinked after this window never
  /// will be. Bounded independently of [sessionExpirationHours] so orphan
  /// records cannot accumulate when session expiration is disabled (0).
  static const int pendingChildSessionExpirationHours = 48;

  // Notification configuration
  static String notificationChannelId = 'satonero_mobile';
  static int notificationId = 38383;

  // Push notification server configuration
  // Empty by default: Satonero does not operate a push server. Provide a
  // Satonero-owned or self-hosted server with --dart-define=PUSH_SERVER_URL=...
  static const String pushServerUrl = String.fromEnvironment(
    'PUSH_SERVER_URL',
    defaultValue: '',
  );

  static bool get pushConfigured => pushServerUrl.isNotEmpty;

  // Telegram notification configuration
  // The bot username used to build the `t.me/<bot>?start=<code>` linking deep
  // link. Empty by default: Satonero does not run a Telegram bot itself; a
  // build pins one with --dart-define=TELEGRAM_BOT_USERNAME=<username>
  // (without the leading '@').
  static const String telegramBotUsername = String.fromEnvironment(
    'TELEGRAM_BOT_USERNAME',
    defaultValue: '',
  );

  static bool get telegramConfigured => telegramBotUsername.isNotEmpty;

  // Marketplace listing promotions backend (isolated from trading). Empty by
  // default: the promotion purchase UI says it is not available on this node
  // until a build pins the operator's promotion API URL with
  // --dart-define=PROMOTIONS_API_URL=https://...
  static const String promotionsApiUrl = String.fromEnvironment(
    'PROMOTIONS_API_URL',
    defaultValue: '',
  );

  static bool get promotionsConfigured => promotionsApiUrl.isNotEmpty;

  /// First-contact PoW the Telegram control DM mines while the node has not
  /// advertised its `pow_first_contact`.
  ///
  /// The node drops a first-contact DM below its advertised toll *silently*
  /// (its `accept_event` spam gate), so this default is only correct for a node
  /// that asks for no work — Satonero's own node advertises `pow = 0` and
  /// `pow_first_contact = 0`. A build aimed at a node with a stiffer toll can
  /// pin the value with `--dart-define=TELEGRAM_FIRST_CONTACT_POW=16` instead
  /// of quietly failing every link attempt.
  static const int telegramFallbackFirstContactPow = int.fromEnvironment(
    'TELEGRAM_FIRST_CONTACT_POW',
  );

  // Logger configuration
  static const int logMaxEntries = 1000;
  static const int logBatchDeleteSize = 100;
}
