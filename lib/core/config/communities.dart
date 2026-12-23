/// Social link for a community (Telegram, X, Instagram, etc.)
class SocialLink {
  final String type;
  final String url;

  const SocialLink({required this.type, required this.url});
}

/// Static configuration for a trusted Mostro community.
/// Metadata (name, about, picture) is fetched from Nostr kind 0 events.
class CommunityConfig {
  final String pubkey;
  final String region;
  final List<SocialLink> social;
  final String? website;

  const CommunityConfig({
    required this.pubkey,
    required this.region,
    this.social = const [],
    this.website,
  });
}

/// Country flag from a region label like '\u{1F1E7}\u{1F1F7} Brasil', when it starts with one.
String? regionFlag(String? region) {
  if (region == null || region.isEmpty) return null;
  final first = region.split(' ').first;
  final runes = first.runes.toList();
  final isFlag =
      runes.isNotEmpty && runes.every((r) => r >= 0x1F1E6 && r <= 0x1F1FF);
  return isFlag ? first : null;
}

/// Appends the region flag to a Nostr profile name that does not carry it,
/// so every community reads the same way regardless of its kind 0 name.
String nameWithRegionFlag(String name, String? region) {
  final flag = regionFlag(region);
  if (flag == null || name.contains(flag)) return name;
  return '$name $flag';
}

/// Satonero's own public Mostro node (Nostr identity of the Satonero node).
///
/// It is the default the app uses on a fresh install and what Skip selects,
/// so a new user lands on Satonero rather than on a third-party Mostro
/// daemon. It is listed in [trustedCommunities] as the first entry.
const String satoneroNodePubkey =
    '84baf7e4be209756caefa7fd50edd14265d1d52619449aa9a55fb3c14d8fb98d';

/// Upstream third-party Mostro daemon pubkey, listed as a regular community
/// option. It is never selected implicitly: it is just another Mostro
/// community the user may pick explicitly. Satonero does not operate this
/// daemon.
const String upstreamMostroPubkey =
    '82fa8cb978b43c79b2156585bac2c011176a21d2aead6d9f7c575c005be88390';

/// Backwards-compatible alias for [upstreamMostroPubkey]: the upstream daemon
/// that the legacy Skip button (and, before this change, Skip again) selected.
/// Kept so the legacy-daemon migration and existing tests still compile; it is
/// no longer the value Skip selects.
const String defaultMostroPubkey = upstreamMostroPubkey;

/// Third-party Mostro communities mirrored from mostro.community, plus
/// Satonero's own node first and the upstream Mostro daemon last, clearly
/// labelled as Mostro. The Satonero and Mostro-listed entries are regular
/// community options; only [satoneroNodePubkey] is the fresh-install default
/// and what Skip selects.
const List<CommunityConfig> trustedCommunities = [
  CommunityConfig(
    pubkey: satoneroNodePubkey,
    region: 'Satonero',
    social: [],
  ),
  CommunityConfig(
    pubkey:
        '00000235a3e904cfe1213a8a54d6f1ec1bef7cc6bfaabd6193e82931ccf1366a',
    region: '\u{1F1E8}\u{1F1FA} Cuba',
    social: [SocialLink(type: 'telegram', url: 'https://t.me/Cuba_Bitcoin')],
    website: 'https://cubabitcoin.org/kmbalache/',
  ),
  CommunityConfig(
    pubkey:
        '0000cc02101ec29eea9ce623258752b9d7da66c27845ed26846dd0b0fc736b40',
    region: '\u{1F1EA}\u{1F1F8} Espa\u{00F1}a',
    social: [SocialLink(type: 'telegram', url: 'https://t.me/nostromostro')],
  ),
  CommunityConfig(
    pubkey:
        '00000978acc594c506976c655b6decbf2d4af25ffdaa6680f2a9568b0a88441b',
    region: '\u{1F1E8}\u{1F1F4} Colombia',
    social: [
      SocialLink(type: 'telegram', url: 'https://t.me/ColombiaP2P'),
      SocialLink(type: 'x', url: 'https://x.com/ColombiaP2P'),
    ],
  ),
  CommunityConfig(
    pubkey:
        '00007cb3305fb972f5cc83f83a8fbca1e64e93c9d1369880a9fd62ef95d23f91',
    region: '\u{1F1E7}\u{1F1F4} Bolivia',
    social: [
      SocialLink(type: 'telegram', url: 'https://t.me/btcxbolivia'),
      SocialLink(type: 'x', url: 'https://x.com/btcxbolivia'),
      SocialLink(
        type: 'instagram',
        url: 'https://www.instagram.com/btcxbolivia',
      ),
    ],
  ),
  CommunityConfig(
    pubkey:
        '000009ee1e4b1dc7add19ab30e4ef854d7b562e208b62686fd9002b50b24dabb',
    region: '\u{1F1FB}\u{1F1EA} Venezuela',
    social: [SocialLink(type: 'telegram', url: 'https://t.me/MostroVzla')],
  ),
  CommunityConfig(
    pubkey:
        'b3626fe91b602bdbca3673bec0855221f41dc8f6d0e4027e51eaa525d68d87f2',
    region: '\u{1F1E6}\u{1F1F7} Argentina',
    social: [
      SocialLink(type: 'telegram', url: 'https://t.me/lacryptaok'),
      SocialLink(type: 'x', url: 'https://x.com/LaCryptaOk'),
    ],
  ),
  CommunityConfig(
    pubkey:
        '00037abd44e7a846689e230d5446abcd0d56a344fa81fff85c09d1929feda486',
    region: '\u{1F1E7}\u{1F1F7} Brasil',
    social: [
      SocialLink(type: 'telegram', url: 'https://t.me/+GyVD_uH9-Gw0OGRh'),
    ],
  ),
  CommunityConfig(
    pubkey: upstreamMostroPubkey,
    // Clearly labelled as the upstream Mostro daemon so it is never confused
    // with Satonero's own node. Listed last, never selected implicitly.
    region: '\u{1F310} Mostro (upstream)',
    social: [],
  ),
];
