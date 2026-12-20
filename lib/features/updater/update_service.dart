import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'package:satonero_mobile/features/updater/update_models.dart';
import 'package:satonero_mobile/services/logger_service.dart';

/// Thin platform layer around [UpdateEvaluator] and [UpdateDownloader].
///
/// Everything that touches Android lives here; the comparison and verification
/// logic is pure and unit tested in `test/features/updater/`.
class UpdateService {
  UpdateService({
    http.Client? client,
    this.repository = 'Konprostart/Satonero-mobile',
    @visibleForTesting MethodChannel? channel,
  })  : _client = client ?? http.Client(),
        _channel = channel ?? const MethodChannel(_channelName);

  static const _channelName = 'com.konprostart.satonero/updater';

  final http.Client _client;
  final MethodChannel _channel;

  /// GitHub repository the releases come from.
  final String repository;

  final _evaluator = const UpdateEvaluator();

  GitHubReleaseClient get _releases =>
      GitHubReleaseClient(repository: repository, client: _client);

  /// Version name of the running APK (`1.5.5`), from the platform.
  Future<String> currentVersionName() async {
    try {
      return await _channel.invokeMethod<String>('currentVersionName') ?? '0.0.0';
    } on PlatformException catch (e) {
      logger.w('updater: could not read versionName: $e');
      return '0.0.0';
    } on MissingPluginException {
      return '0.0.0';
    }
  }

  /// versionCode of the running APK.
  Future<int> currentVersionCode() async {
    try {
      return await _channel.invokeMethod<int>('currentVersionCode') ?? 0;
    } on PlatformException catch (e) {
      logger.w('updater: could not read versionCode: $e');
      return 0;
    } on MissingPluginException {
      return 0;
    }
  }

  /// The ABIs this device supports, most preferred first.
  Future<List<String>> supportedAbis() async {
    try {
      final list = await _channel.invokeListMethod<String>('supportedAbis');
      if (list != null && list.isNotEmpty) return list;
    } on PlatformException catch (e) {
      logger.w('updater: could not read ABIs: $e');
    } on MissingPluginException {
      // Non-Android (tests, desktop): fall back to dart:io's own report.
    }
    if (detectAbiOverride.isNotEmpty) return [detectAbiOverride];
    return const ['arm64-v8a'];
  }

  /// Checks GitHub Releases against the installed build.
  Future<UpdateCheckResult> check() async {
    final currentVersion = await currentVersionName();
    final currentBuild = await currentVersionCode();
    final abi = abiSuffixFor(await supportedAbis());

    try {
      // The documented endpoint is `/releases/latest`; when it reports no
      // stable release, fall back to the list so an older-but-newer-than-us
      // release is still offered.
      final latest = await _releases.fetchLatest();
      final releases = latest != null
          ? <ReleaseInfo>[latest, ...await _releases.fetchReleases()]
          : await _releases.fetchReleases();
      return _evaluator.evaluate(
        currentVersion: currentVersion,
        currentBuild: currentBuild,
        releases: releases,
        abi: abi,
      );
    } on UpdateException catch (e) {
      return UpdateCheckResult(
        decision: UpdateDecision.noReleaseFound,
        currentVersion: currentVersion,
        currentBuild: currentBuild,
        reason: e.kind.name,
      );
    }
  }

  /// Downloads [asset] into the app cache and verifies it.
  Future<File> download(
    ReleaseAsset asset, {
    void Function(double)? onProgress,
    String? sha256Override,
  }) async {
    final dir = await getTemporaryDirectory();
    final target = File('${dir.path}/${asset.name}');
    if (await target.exists()) {
      await target.delete();
    }
    return UpdateDownloader(_client).download(
      asset: asset,
      destination: target,
      onProgress: onProgress,
      sha256Override: sha256Override,
    );
  }

  /// Hands a verified APK to Android's package installer.
  ///
  /// Android shows its own confirmation dialog; the app never installs
  /// silently. Returns the installer's response, or false when the user
  /// cancelled. The channel throws [PlatformException] with code
  /// `INSTALL_PERMISSION_REQUIRED` when the user has not granted
  /// "install unknown apps" for this application.
  Future<bool> install(File apk) async {
    try {
      final ok = await _channel.invokeMethod<bool>('installApk', {
        'path': apk.path,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      throw UpdateException(UpdateErrorKind.installFailed, e.code);
    } on MissingPluginException {
      throw const UpdateException(
        UpdateErrorKind.installFailed,
        'no-plugin',
      );
    }
  }

  void dispose() {
    _client.close();
  }
}
