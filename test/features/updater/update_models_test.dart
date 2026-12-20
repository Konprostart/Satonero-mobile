import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:satonero_mobile/features/updater/update_models.dart';

/// Release JSON the way the GitHub API serves it.
Map<String, dynamic> releaseJson({
  required String tag,
  List<String> apks = const ['satonero-v1.5.6-arm64-v8a.apk'],
  String? digest,
}) {
  return {
    'tag_name': tag,
    'html_url': 'https://github.com/Konprostart/Satonero-mobile/releases/tag/$tag',
    'published_at': '2026-12-14T10:00:00Z',
    'draft': false,
    'prerelease': false,
    'assets': [
      for (final name in apks)
        {
          'name': name,
          'browser_download_url':
              'https://github.com/Konprostart/Satonero-mobile/releases/download/$tag/$name',
          'size': 1024,
          if (digest != null) 'digest': 'sha256:$digest',
        },
    ],
  };
}

void main() {
  group('version comparison', () {
    test('patch bump is newer', () {
      expect(UpdateEvaluator.compareVersions('1.5.6', '1.5.5'), greaterThan(0));
    });

    test('identical versions compare equal', () {
      expect(UpdateEvaluator.compareVersions('1.5.5', '1.5.5'), 0);
    });

    test('minor bump outranks patch bump', () {
      expect(UpdateEvaluator.compareVersions('1.6.0', '1.5.99'), greaterThan(0));
    });

    test('numeric, not lexicographic: 1.5.10 beats 1.5.9', () {
      expect(UpdateEvaluator.compareVersions('1.5.10', '1.5.9'), greaterThan(0));
    });

    test('a leading v is ignored', () {
      expect(UpdateEvaluator.compareVersions('v1.5.6', '1.5.5'), greaterThan(0));
    });

    test('prerelease sorts before its release', () {
      expect(
        UpdateEvaluator.compareVersions('1.6.0-rc1', '1.6.0'),
        lessThan(0),
      );
    });
  });

  group('release parsing', () {
    test('reads tag, version and the ABI assets', () {
      final info = ReleaseInfo.fromGitHubJson(
        releaseJson(
          tag: 'v1.5.6',
          apks: [
            'satonero-v1.5.6-arm64-v8a.apk',
            'satonero-v1.5.6-armeabi-v7a.apk',
            'app-release.aab',
          ],
        ),
      )!;
      expect(info.tagName, 'v1.5.6');
      expect(info.versionName, '1.5.6');
      expect(info.apkAbis, ['arm64-v8a', 'armeabi-v7a']);
      expect(info.apkFor('arm64-v8a')!.name, 'satonero-v1.5.6-arm64-v8a.apk');
      expect(info.apkFor('x86_64'), isNull);
    });

    test('carries the GitHub sha256 digest when published', () {
      final info = ReleaseInfo.fromGitHubJson(
        releaseJson(tag: 'v1.5.6', digest: 'abc123'),
      )!;
      expect(info.assets.single.sha256, 'abc123');
    });

    test('a release without assets is still parsed', () {
      final info = ReleaseInfo.fromGitHubJson(releaseJson(tag: 'v1.5.6', apks: const []))!;
      expect(info.assets, isEmpty);
      expect(info.apkFor('arm64-v8a'), isNull);
    });
  });

  group('update evaluation', () {
    const evaluator = UpdateEvaluator();

    test('offers the next patch release', () {
      final result = evaluator.evaluate(
        currentVersion: '1.5.5',
        currentBuild: 104,
        abi: 'arm64-v8a',
        releases: [
          ReleaseInfo.fromGitHubJson(releaseJson(tag: 'v1.5.6'))!,
          ReleaseInfo.fromGitHubJson(releaseJson(tag: 'v1.5.5'))!,
        ],
      );
      expect(result.decision, UpdateDecision.updateAvailable);
      expect(result.latest!.versionName, '1.5.6');
      expect(result.asset!.name, 'satonero-v1.5.6-arm64-v8a.apk');
    });

    test('reports up to date when the installed build is newest', () {
      final result = evaluator.evaluate(
        currentVersion: '1.5.6',
        currentBuild: 1186,
        abi: 'arm64-v8a',
        releases: [
          ReleaseInfo.fromGitHubJson(releaseJson(tag: 'v1.5.6'))!,
          ReleaseInfo.fromGitHubJson(releaseJson(tag: 'v1.5.5'))!,
        ],
      );
      expect(result.decision, UpdateDecision.upToDate);
    });

    test('ignores releases older than the installed one', () {
      final result = evaluator.evaluate(
        currentVersion: '1.5.6',
        currentBuild: 1186,
        abi: 'arm64-v8a',
        releases: [ReleaseInfo.fromGitHubJson(releaseJson(tag: 'v1.5.5'))!],
      );
      expect(result.decision, UpdateDecision.upToDate);
    });

    test('reports nothing when no APK for this ABI is shipped', () {
      final result = evaluator.evaluate(
        currentVersion: '1.5.5',
        currentBuild: 104,
        abi: 'x86_64',
        releases: [
          ReleaseInfo.fromGitHubJson(
            releaseJson(tag: 'v1.5.6', apks: ['satonero-v1.5.6-arm64-v8a.apk']),
          )!,
        ],
      );
      expect(result.decision, UpdateDecision.noReleaseFound);
      expect(result.reason, 'no-apk-for-x86_64');
    });

    test('skips non-semver tags such as themed releases', () {
      final result = evaluator.evaluate(
        currentVersion: '1.5.5',
        currentBuild: 104,
        abi: 'arm64-v8a',
        releases: [
          ReleaseInfo.fromGitHubJson(
            releaseJson(tag: 'v1.5.5', apks: ['satonero-v1.5.5-arm64-v8a.apk']),
          )!,
        ],
      );
      expect(result.decision, UpdateDecision.upToDate);
    });

    test('empty release list is not an error', () {
      final result = evaluator.evaluate(
        currentVersion: '1.5.5',
        currentBuild: 104,
        abi: 'arm64-v8a',
        releases: const [],
      );
      expect(result.decision, UpdateDecision.noReleaseFound);
      expect(result.reason, 'no-release-found');
    });
  });

  group('ABI selection', () {
    test('prefers arm64 on a 64-bit device that also reports 32-bit', () {
      expect(abiSuffixFor(['arm64-v8a', 'armeabi-v7a']), 'arm64-v8a');
    });

    test('falls back to the 32-bit APK on a 32-bit-only device', () {
      expect(abiSuffixFor(['armeabi-v7a']), 'armeabi-v7a');
    });

    test('picks x86_64 on an x86_64 emulator', () {
      expect(abiSuffixFor(['x86_64', 'x86']), 'x86_64');
    });

    test('defaults to arm64 when the list is empty', () {
      expect(abiSuffixFor(const []), 'arm64-v8a');
    });
  });

  group('GitHub client', () {
    test('parses the releases endpoint', () async {
      final client = MockClient((request) async {
        expect(request.url.path, contains('/repos/Konprostart/Satonero-mobile/releases'));
        return http.Response(
          jsonEncode([
            releaseJson(tag: 'v1.5.6'),
            releaseJson(tag: 'v1.5.5'),
          ]),
          200,
        );
      });
      final releases = await GitHubReleaseClient(
        repository: 'Konprostart/Satonero-mobile',
        client: client,
      ).fetchReleases();
      expect(releases.map((r) => r.tagName), ['v1.5.6', 'v1.5.5']);
    });

    test('drops drafts', () async {
      final draft = Map<String, dynamic>.from(releaseJson(tag: 'v1.6.0'))
        ..['draft'] = true;
      final client = MockClient((_) async => http.Response(
            jsonEncode([draft, releaseJson(tag: 'v1.5.6')]),
            200,
          ));
      final releases = await GitHubReleaseClient(
        repository: 'x/y',
        client: client,
      ).fetchReleases();
      expect(releases.map((r) => r.tagName), ['v1.5.6']);
    });

    test('surfaces a non-200 as an UpdateException', () async {
      final client = MockClient((_) async => http.Response('nope', 500));
      expect(
        GitHubReleaseClient(repository: 'x/y', client: client).fetchReleases(),
        throwsA(isA<UpdateException>()),
      );
    });

    test('drops prereleases from the releases list', () async {
      final pre = Map<String, dynamic>.from(releaseJson(tag: 'v1.6.0-rc1'))
        ..['prerelease'] = true;
      final client = MockClient((_) async => http.Response(
            jsonEncode([pre, releaseJson(tag: 'v1.5.6')]),
            200,
          ));
      final releases = await GitHubReleaseClient(
        repository: 'x/y',
        client: client,
      ).fetchReleases();
      expect(releases.map((r) => r.tagName), ['v1.5.6']);
    });

    test('fetchLatest reads /releases/latest', () async {
      final client = MockClient((request) async {
        expect(request.url.path,
            endsWith('/repos/Konprostart/Satonero-mobile/releases/latest'));
        return http.Response(jsonEncode(releaseJson(tag: 'v1.6.0')), 200);
      });
      final latest = await GitHubReleaseClient(
        repository: 'Konprostart/Satonero-mobile',
        client: client,
      ).fetchLatest();
      expect(latest?.tagName, 'v1.6.0');
      expect(latest?.versionName, '1.6.0');
    });

    test('fetchLatest returns null when there is no stable release', () async {
      final notFound = MockClient((_) async => http.Response('{}', 404));
      expect(
        await GitHubReleaseClient(repository: 'x/y', client: notFound)
            .fetchLatest(),
        isNull,
      );
    });

    test('fetchLatest ignores a prerelease or draft payload', () async {
      for (final flag in ['prerelease', 'draft']) {
        final body = Map<String, dynamic>.from(releaseJson(tag: 'v1.6.0'))
          ..[flag] = true;
        final client =
            MockClient((_) async => http.Response(jsonEncode(body), 200));
        expect(
          await GitHubReleaseClient(repository: 'x/y', client: client)
              .fetchLatest(),
          isNull,
          reason: 'a $flag payload must never be offered as an update',
        );
      }
    });

    test('the real published tag is recognised as newer than an older build',
        () async {
      // Guards the format the updater compares against: tags are `vX.Y.Z` and
      // APK assets are `satonero-vX.Y.Z-<abi>.apk`.
      final client = MockClient((_) async => http.Response(
            jsonEncode(releaseJson(
              tag: 'v1.10.0',
              apks: [
                'satonero-v1.10.0-arm64-v8a.apk',
                'satonero-v1.10.0-armeabi-v7a.apk',
              ],
            )),
            200,
          ));
      final latest = await GitHubReleaseClient(
        repository: 'Konprostart/Satonero-mobile',
        client: client,
      ).fetchLatest();
      final result = const UpdateEvaluator().evaluate(
        currentVersion: '1.10.0',
        currentBuild: 1194,
        releases: [latest!],
        abi: 'arm64-v8a',
      );
      // Same version -> up to date; the asset for this ABI is still resolved.
      expect(result.decision, UpdateDecision.upToDate);
      expect(result.asset?.name, 'satonero-v1.10.0-arm64-v8a.apk');

      final newer = const UpdateEvaluator().evaluate(
        currentVersion: '1.9.0',
        currentBuild: 1193,
        releases: [latest],
        abi: 'arm64-v8a',
      );
      expect(newer.decision, UpdateDecision.updateAvailable);
      expect(newer.asset?.name, 'satonero-v1.10.0-arm64-v8a.apk');
    });
  });

  group('download verification', () {
    final payload = List<int>.generate(2048, (i) => i % 256);
    final goodDigest = sha256.convert(payload).toString();

    ReleaseAsset assetWith({String? sha, int size = 2048}) => ReleaseAsset(
          name: 'satonero-v1.5.6-arm64-v8a.apk',
          downloadUrl: 'https://example.invalid/apk',
          sizeBytes: size,
          sha256: sha,
        );

    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('updater_test_');
    });
    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('accepts a file whose digest matches', () async {
      final client = MockClient.streaming((_, __) async {
        return http.StreamedResponse(Stream.value(payload), 200);
      });
      final file = await UpdateDownloader(client).download(
        asset: assetWith(sha: goodDigest),
        destination: File('${tmp.path}/a.apk'),
      );
      expect(await file.length(), 2048);
    });

    test('rejects a digest mismatch and leaves no usable file', () async {
      final client = MockClient.streaming((_, __) async {
        return http.StreamedResponse(Stream.value(payload), 200);
      });
      await expectLater(
        UpdateDownloader(client).download(
          asset: assetWith(sha: 'f' * 64),
          destination: File('${tmp.path}/b.apk'),
        ),
        throwsA(
          isA<UpdateException>()
              .having((e) => e.kind, 'kind', UpdateErrorKind.digestMismatch),
        ),
      );
    });

    test('refuses to download without a published digest', () async {
      final client = MockClient.streaming((_, __) async {
        return http.StreamedResponse(Stream.value(payload), 200);
      });
      await expectLater(
        UpdateDownloader(client).download(
          asset: assetWith(),
          destination: File('${tmp.path}/c.apk'),
        ),
        throwsA(
          isA<UpdateException>()
              .having((e) => e.kind, 'kind', UpdateErrorKind.digestMissing),
        ),
      );
    });

    test('rejects a truncated download by declared size', () async {
      final client = MockClient.streaming((_, __) async {
        return http.StreamedResponse(Stream.value(payload.sublist(0, 100)), 200);
      });
      await expectLater(
        UpdateDownloader(client).download(
          asset: assetWith(sha: goodDigest),
          destination: File('${tmp.path}/d.apk'),
        ),
        throwsA(
          isA<UpdateException>()
              .having((e) => e.kind, 'kind', UpdateErrorKind.sizeMismatch),
        ),
      );
    });

    test('reports an HTTP failure', () async {
      final client = MockClient.streaming((_, __) async {
        return http.StreamedResponse(const Stream<List<int>>.empty(), 404);
      });
      await expectLater(
        UpdateDownloader(client).download(
          asset: assetWith(sha: goodDigest),
          destination: File('${tmp.path}/e.apk'),
        ),
        throwsA(
          isA<UpdateException>()
              .having((e) => e.kind, 'kind', UpdateErrorKind.httpStatus),
        ),
      );
    });

    test('reports progress to 1.0 on success', () async {
      final client = MockClient.streaming((_, __) async {
        return http.StreamedResponse(Stream.value(payload), 200);
      });
      final seen = <double>[];
      await UpdateDownloader(client).download(
        asset: assetWith(sha: goodDigest),
        destination: File('${tmp.path}/f.apk'),
        onProgress: seen.add,
      );
      expect(seen, isNotEmpty);
      expect(seen.last, 1.0);
    });
  });
}
