import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// A release published on GitHub, reduced to what the updater needs.
@immutable
class ReleaseInfo {
  const ReleaseInfo({
    required this.tagName,
    required this.versionName,
    required this.versionCode,
    required this.publishedAt,
    required this.htmlUrl,
    required this.assets,
  });

  /// Tag as published, e.g. `v1.5.6`.
  final String tagName;

  /// `major.minor.patch` parsed from [tagName].
  final String versionName;

  /// Build number parsed from the tag's `+N` suffix, or 0 when absent.
  ///
  /// Tags do not carry the build number in this repository; the APK's own
  /// `versionCode` is authoritative and is read from the asset name, whose
  /// format is `satonero-v<version>-<abi>.apk`. Releases published before the
  /// updater existed therefore report 0 for this field, which simply means
  /// "compare by versionName".
  final int versionCode;

  final DateTime publishedAt;
  final String htmlUrl;
  final List<ReleaseAsset> assets;

  bool get isPrerelease => false;

  /// The ABI-suffixed APK for [abi], if this release ships one.
  ReleaseAsset? apkFor(String abi) {
    for (final asset in assets) {
      if (!asset.name.endsWith('.apk')) continue;
      final lower = asset.name.toLowerCase();
      if (lower.endsWith('-$abi.apk')) return asset;
    }
    return null;
  }

  /// Every ABI this release ships an APK for.
  List<String> get apkAbis {
    const known = ['arm64-v8a', 'armeabi-v7a', 'x86_64'];
    return [
      for (final abi in known)
        if (apkFor(abi) != null) abi,
    ];
  }

  static ReleaseInfo? fromGitHubJson(Map<String, dynamic> json) {
    final tag = (json['tag_name'] as String?)?.trim();
    if (tag == null || tag.isEmpty) return null;

    final assets = <ReleaseAsset>[];
    for (final raw in (json['assets'] as List<dynamic>? ?? const [])) {
      if (raw is! Map<String, dynamic>) continue;
      final asset = ReleaseAsset.fromGitHubJson(raw);
      if (asset != null) assets.add(asset);
    }

    return ReleaseInfo(
      tagName: tag,
      versionName: tag.replaceFirst(RegExp(r'^v'), ''),
      versionCode: _buildFromAssetNames(assets),
      publishedAt:
          DateTime.tryParse(json['published_at'] as String? ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0),
      htmlUrl: json['html_url'] as String? ?? '',
      assets: assets,
    );
  }

  /// Build number encoded in `satonero-v1.5.6-<abi>.apk` when present.
  ///
  /// The release name carries the version, not the build number, so this stays
  /// 0 unless a future release lands with a `+N` suffix in the tag.
  static int _buildFromAssetNames(List<ReleaseAsset> assets) {
    final match = RegExp(r'\+(\d+)');
    for (final a in assets) {
      final m = match.firstMatch(a.name);
      if (m != null) return int.tryParse(m.group(1)!) ?? 0;
    }
    return 0;
  }
}

/// One downloadable file attached to a release.
@immutable
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
    this.sha256,
  });

  final String name;
  final String downloadUrl;
  final int sizeBytes;

  /// Lowercase hex digest published by GitHub, when the API supplies one.
  final String? sha256;

  static ReleaseAsset? fromGitHubJson(Map<String, dynamic> json) {
    final name = json['name'] as String?;
    final url = json['browser_download_url'] as String?;
    if (name == null || url == null) return null;

    // GitHub exposes `digest` as `sha256:<hex>` on newer API versions.
    final digest = json['digest'] as String?;
    final sha = (digest != null && digest.startsWith('sha256:'))
        ? digest.substring('sha256:'.length).toLowerCase()
        : null;

    return ReleaseAsset(
      name: name,
      downloadUrl: url,
      sizeBytes: (json['size'] as num?)?.toInt() ?? 0,
      sha256: sha,
    );
  }
}

/// Outcome of comparing the running build with the published releases.
enum UpdateDecision { upToDate, updateAvailable, noReleaseFound }

@immutable
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.decision,
    required this.currentVersion,
    required this.currentBuild,
    this.latest,
    this.asset,
    this.reason,
  });

  final UpdateDecision decision;

  /// What the running APK reports, e.g. `1.5.5`.
  final String currentVersion;

  /// The running APK's versionCode, e.g. 104.
  final int currentBuild;

  final ReleaseInfo? latest;

  /// The ABI-matched APK of [latest], when an update is available.
  final ReleaseAsset? asset;

  /// Human-readable explanation when nothing could be compared.
  final String? reason;
}

/// Compares installed and published versions.
///
/// Kept free of Flutter and platform calls so it can be unit tested directly;
/// [UpdateService] is the thin platform-aware wrapper.
class UpdateEvaluator {
  const UpdateEvaluator();

  /// Returns the decision for [currentVersion]/[currentBuild] against the
  /// releases in [releases] (any order), picking the APK for [abi].
  UpdateCheckResult evaluate({
    required String currentVersion,
    required int currentBuild,
    required List<ReleaseInfo> releases,
    required String abi,
  }) {
    final comparable = [
      for (final r in releases)
        if (r.hasComparableVersion) r,
    ]..sort((a, b) => compareVersions(b.versionName, a.versionName));

    if (comparable.isEmpty) {
      return UpdateCheckResult(
        decision: UpdateDecision.noReleaseFound,
        currentVersion: currentVersion,
        currentBuild: currentBuild,
        reason: 'no-release-found',
      );
    }

    final newest = comparable.first;
    final asset = newest.apkFor(abi);

    final newer = compareVersions(newest.versionName, currentVersion) > 0 ||
        (compareVersions(newest.versionName, currentVersion) == 0 &&
            newest.versionCode > currentBuild);

    if (!newer) {
      return UpdateCheckResult(
        decision: UpdateDecision.upToDate,
        currentVersion: currentVersion,
        currentBuild: currentBuild,
        latest: newest,
        asset: asset,
      );
    }

    // A release that ships no APK for this device's ABI cannot be installed;
    // treat it as "nothing to offer" rather than presenting a dead download.
    if (asset == null) {
      return UpdateCheckResult(
        decision: UpdateDecision.noReleaseFound,
        currentVersion: currentVersion,
        currentBuild: currentBuild,
        latest: newest,
        reason: 'no-apk-for-$abi',
      );
    }

    return UpdateCheckResult(
      decision: UpdateDecision.updateAvailable,
      currentVersion: currentVersion,
      currentBuild: currentBuild,
      latest: newest,
      asset: asset,
    );
  }

  /// Numeric, component-wise comparison of `major.minor.patch[-suffix]`.
  ///
  /// Returns a positive number when [a] is newer than [b]. A pre-release
  /// suffix (`-rc1`, `-beta`) sorts *before* its bare version, matching
  /// semver precedence: `1.6.0-rc1` < `1.6.0`.
  static int compareVersions(String a, String b) {
    final pa = _parse(a);
    final pb = _parse(b);
    for (var i = 0; i < 3; i++) {
      final d = pa.numbers[i].compareTo(pb.numbers[i]);
      if (d != 0) return d;
    }
    if (pa.hasSuffix != pb.hasSuffix) return pa.hasSuffix ? -1 : 1;
    return pa.suffix.compareTo(pb.suffix);
  }

  static _ParsedVersion _parse(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^v'), '');
    final dash = cleaned.indexOf('-');
    final core = dash == -1 ? cleaned : cleaned.substring(0, dash);
    final suffix = dash == -1 ? '' : cleaned.substring(dash + 1);
    final parts = core.split('.');
    return _ParsedVersion(
      numbers: [
        for (var i = 0; i < 3; i++)
          i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0,
      ],
      hasSuffix: suffix.isNotEmpty,
      suffix: suffix,
    );
  }
}

extension on ReleaseInfo {
  /// A tag like `v1.5.0-zen` is not a comparable "newest release".
  bool get hasComparableVersion =>
      RegExp(r'^v?\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$').hasMatch(tagName);
}

class _ParsedVersion {
  const _ParsedVersion({
    required this.numbers,
    required this.hasSuffix,
    required this.suffix,
  });
  final List<int> numbers;
  final bool hasSuffix;
  final String suffix;
}

/// Raised when a download or its verification cannot be completed.
class UpdateException implements Exception {
  const UpdateException(this.kind, [this.detail]);

  final UpdateErrorKind kind;
  final String? detail;

  @override
  String toString() => 'UpdateException(${kind.name}${detail == null ? '' : ': $detail'})';
}

enum UpdateErrorKind {
  network,
  httpStatus,
  digestMissing,
  digestMismatch,
  sizeMismatch,
  abiUnsupported,
  writeFailed,
  installFailed,
}

/// Downloads a release asset and verifies it before handing it to the OS.
class UpdateDownloader {
  UpdateDownloader(this._client);

  final http.Client _client;

  /// Streams [asset] into [destination], verifying size and SHA-256.
  ///
  /// [onProgress] receives `0.0..1.0`; [sha256Override] is used when the
  /// release metadata carries no digest (older API responses), so callers can
  /// supply the digest published in the release notes.
  Future<File> download({
    required ReleaseAsset asset,
    required File destination,
    void Function(double)? onProgress,
    String? sha256Override,
  }) async {
    final expected = (asset.sha256 ?? sha256Override)?.toLowerCase();
    if (expected == null || expected.isEmpty) {
      throw const UpdateException(UpdateErrorKind.digestMissing);
    }

    final request = http.Request('GET', Uri.parse(asset.downloadUrl));
    final http.StreamedResponse response;
    try {
      response = await _client.send(request);
    } on Exception catch (e) {
      throw UpdateException(UpdateErrorKind.network, e.toString());
    }

    if (response.statusCode != 200) {
      throw UpdateException(
        UpdateErrorKind.httpStatus,
        '${response.statusCode}',
      );
    }

    final sink = destination.openWrite();
    final digestSink = _DigestSink();
    final transformed = sha256.startChunkedConversion(digestSink);
    var received = 0;
    final declared = asset.sizeBytes;

    try {
      await for (final chunk in response.stream) {
        received += chunk.length;
        transformed.add(chunk);
        sink.add(chunk);
        if (declared > 0) {
          onProgress?.call((received / declared).clamp(0.0, 1.0));
        }
      }
    } on Exception catch (e) {
      await sink.close();
      throw UpdateException(UpdateErrorKind.network, e.toString());
    } finally {
      await sink.flush();
      await sink.close();
    }
    transformed.close();

    if (declared > 0 && received != declared) {
      throw UpdateException(
        UpdateErrorKind.sizeMismatch,
        '$received != $declared',
      );
    }

    final actual = digestSink.value.toString();
    if (actual != expected) {
      throw UpdateException(UpdateErrorKind.digestMismatch, actual);
    }

    onProgress?.call(1.0);
    return destination;
  }
}

/// Collects the digest produced by [sha256.startChunkedConversion].
class _DigestSink implements Sink<Digest> {
  Digest? _value;

  Digest get value {
    final v = _value;
    if (v == null) {
      throw const UpdateException(UpdateErrorKind.digestMissing);
    }
    return v;
  }

  @override
  void add(Digest data) {
    _value = data;
  }

  @override
  void close() {}
}

/// Fetches the releases list from the GitHub API.
class GitHubReleaseClient {
  GitHubReleaseClient({
    required this.repository,
    required http.Client client,
    this.apiBase = 'https://api.github.com',
  }) : _client = client;

  /// `owner/name`.
  final String repository;
  final String apiBase;
  final http.Client _client;

  /// Fetches the newest stable release from `/releases/latest`.
  ///
  /// GitHub already skips drafts and prereleases for this endpoint, but the
  /// response is checked anyway so a change on their side can never surface a
  /// prerelease as an update. Returns `null` when there is no stable release.
  Future<ReleaseInfo?> fetchLatest() async {
    final uri = Uri.parse('$apiBase/repos/$repository/releases/latest');
    final http.Response response;
    try {
      response = await _client.get(
        uri,
        headers: const {
          'Accept': 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
        },
      );
    } on Exception catch (e) {
      throw UpdateException(UpdateErrorKind.network, e.toString());
    }
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw UpdateException(
        UpdateErrorKind.httpStatus,
        '${response.statusCode}',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const UpdateException(UpdateErrorKind.httpStatus, 'not-an-object');
    }
    if (decoded['draft'] == true || decoded['prerelease'] == true) return null;
    return ReleaseInfo.fromGitHubJson(decoded);
  }

  Future<List<ReleaseInfo>> fetchReleases({int perPage = 15}) async {
    final uri = Uri.parse('$apiBase/repos/$repository/releases?per_page=$perPage');
    final http.Response response;
    try {
      response = await _client.get(
        uri,
        headers: const {
          'Accept': 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
        },
      );
    } on Exception catch (e) {
      throw UpdateException(UpdateErrorKind.network, e.toString());
    }
    if (response.statusCode != 200) {
      throw UpdateException(
        UpdateErrorKind.httpStatus,
        '${response.statusCode}',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! List) {
      throw const UpdateException(UpdateErrorKind.httpStatus, 'not-a-list');
    }
    final out = <ReleaseInfo>[];
    for (final raw in decoded) {
      if (raw is! Map<String, dynamic>) continue;
      if (raw['draft'] == true) continue;
      if (raw['prerelease'] == true) continue;
      final info = ReleaseInfo.fromGitHubJson(raw);
      if (info != null) out.add(info);
    }
    return out;
  }
}

/// Which APK ABI this device needs. Overridable for tests.
String detectAbiOverride = '';

/// Maps Android ABI strings onto the suffixes this repository publishes.
///
/// Flutter's `--split-per-abi` emits `arm64-v8a`, `armeabi-v7a` and `x86_64`.
/// A 32-bit-only device reports `armeabi-v7a`; anything modern reports
/// `arm64-v8a`; emulators report the x86 variants.
String abiSuffixFor(List<String> deviceAbis) {
  if (deviceAbis.contains('arm64-v8a')) return 'arm64-v8a';
  if (deviceAbis.contains('armeabi-v7a')) return 'armeabi-v7a';
  if (deviceAbis.contains('x86_64')) return 'x86_64';
  // 32-bit x86 devices are not published for; the closest runnable build is
  // the x86_64 one, which the platform will refuse if truly incompatible.
  if (deviceAbis.contains('x86')) return 'x86_64';
  return deviceAbis.isEmpty ? 'arm64-v8a' : deviceAbis.first;
}
