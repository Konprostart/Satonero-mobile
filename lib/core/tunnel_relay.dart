import 'package:satonero_mobile/core/test_environment.dart';

/// Is [relayUrl] a relay the device can only reach through a tunnel?
///
/// A loopback host (`127.0.0.1` / `localhost`) is the *phone's own* loopback.
/// In the Satonero TEST app the pinned F1.2 relay is bound to the VPS's
/// loopback, so the only way to reach it is an SSH tunnel that forwards the
/// phone's `127.0.0.1:<port>` to the VPS's `127.0.0.1:<port>`.
///
/// This is deliberately separate from the relay URL policy
/// (`RelayUrlValidator`): the URL itself is valid, but its reachability
/// depends on a port-forward the app cannot perform or verify on its own.
bool isTunnelOnlyRelay(String relayUrl) {
  final trimmed = relayUrl.trim();
  final schemeEnd = trimmed.indexOf('://');
  if (schemeEnd == -1) return false;
  final scheme = trimmed.substring(0, schemeEnd).toLowerCase();
  if (scheme != 'ws' && scheme != 'wss') return false;

  final hostPart = _hostWithoutPath(trimmed.substring(schemeEnd + 3));
  final host = _hostname(hostPart).toLowerCase();
  return host == 'localhost' || host == '127.0.0.1';
}

/// The first relay in [relays] that needs a tunnel, or null.
///
/// Split from [tunnelRelayUrl] so the decision is testable without the
/// compile-time test-environment define.
String? firstTunnelOnlyRelay(Iterable<String> relays) {
  for (final relay in relays) {
    if (isTunnelOnlyRelay(relay)) return relay;
  }
  return null;
}

/// The relay the TEST app is pinned to, when that relay needs a tunnel.
///
/// Null outside the Mortsom test environment and whenever the pinned relay is
/// a normal public host, so a production build and a build pointing at a
/// reachable relay never show tunnel guidance.
String? get tunnelRelayUrl {
  if (!TestEnvironment.enabled) return null;
  return firstTunnelOnlyRelay(TestEnvironment.seedRelays);
}

/// Guidance for [relay], or null when it is not a tunnel-only relay.
///
/// Kept language-neutral: it carries the exact command and ports, which read
/// the same in every locale, so it is not localized (same policy as
/// [TestEnvironment.markerLabel]).
String? tunnelHintFor(String relay) {
  if (!isTunnelOnlyRelay(relay)) return null;
  final port = _portOf(relay) ?? 7500;
  return 'F1.2 node needs a tunnel.\n'
      'On the phone, run an SSH local forward to the VPS:\n'
      'ssh -N -L $port:127.0.0.1:$port <user>@<vps>\n'
      'Keep it open, then reconnect the app (pull to refresh).\n'
      'The app connects to 127.0.0.1:$port.';
}

/// Human-readable guidance for the tunnel the user has to open, or null when
/// the pinned relay is reachable without one.
String? get tunnelHint {
  final relay = tunnelRelayUrl;
  return relay == null ? null : tunnelHintFor(relay);
}

String _hostWithoutPath(String hostAndPath) {
  final slash = hostAndPath.indexOf('/');
  return slash == -1 ? hostAndPath : hostAndPath.substring(0, slash);
}

String _hostname(String hostPart) {
  final colon = hostPart.lastIndexOf(':');
  if (colon == -1) return hostPart;
  return hostPart.substring(0, colon);
}

int? _portOf(String relayUrl) {
  final schemeEnd = relayUrl.indexOf('://');
  if (schemeEnd == -1) return null;
  final hostPart = _hostWithoutPath(relayUrl.substring(schemeEnd + 3));
  final colon = hostPart.lastIndexOf(':');
  if (colon == -1) return null;
  return int.tryParse(hostPart.substring(colon + 1));
}
