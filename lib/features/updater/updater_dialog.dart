import 'package:flutter/material.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/updater/update_models.dart';
import 'package:satonero_mobile/features/updater/update_service.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/logger_service.dart';

/// Update dialog: checks GitHub Releases, shows the version transition, then
/// downloads, verifies and hands the APK to Android's installer.
///
/// The user is always in control: Android shows its own confirmation dialog
/// and this screen only reports what happened.
class UpdaterDialog extends StatefulWidget {
  const UpdaterDialog({super.key, this.service});

  /// Injectable for tests; production builds construct the default service.
  final UpdateService? service;

  static Future<void> show(BuildContext context, {UpdateService? service}) {
    return showDialog<void>(
      context: context,
      builder: (_) => UpdaterDialog(service: service),
    );
  }

  @override
  State<UpdaterDialog> createState() => _UpdaterDialogState();
}

class _UpdaterDialogState extends State<UpdaterDialog> {
  late final UpdateService _service = widget.service ?? UpdateService();

  UpdateCheckResult? _result;
  bool _checking = true;
  double? _progress;
  String? _errorKey;
  bool _installing = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    if (widget.service == null) _service.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _errorKey = null;
    });
    final result = await _service.check();
    if (!mounted) return;
    setState(() {
      _result = result;
      _checking = false;
    });
  }

  Future<void> _downloadAndInstall() async {
    final asset = _result?.asset;
    if (asset == null) return;

    setState(() {
      _progress = 0;
      _errorKey = null;
    });

    try {
      final file = await _service.download(
        asset,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _progress = null;
        _installing = true;
      });
      await _service.install(file);
      if (!mounted) return;
      setState(() => _installing = false);
    } on UpdateException catch (e) {
      logger.w('updater: ${e.kind.name}${e.detail == null ? '' : ': ${e.detail}'}');
      if (!mounted) return;
      setState(() {
        _progress = null;
        _installing = false;
        _errorKey = switch (e.kind) {
          UpdateErrorKind.digestMismatch ||
          UpdateErrorKind.digestMissing ||
          UpdateErrorKind.sizeMismatch =>
            'updaterDigestMismatch',
          UpdateErrorKind.installFailed =>
            e.detail == 'INSTALL_PERMISSION_REQUIRED'
                ? 'updaterPermissionNeeded'
                : 'updaterError',
          UpdateErrorKind.network => 'updaterNetworkError',
          _ => 'updaterDownloadFailed',
        };
      });
    }
  }

  String _text(BuildContext context, String key) {
    final s = S.of(context)!;
    return switch (key) {
      'updaterUpToDate' => s.updaterUpToDate,
      'updaterChecking' => s.updaterChecking,
      'updaterUpdateAvailable' => s.updaterUpdateAvailable,
      'updaterDigestMismatch' => s.updaterDigestMismatch,
      'updaterNetworkError' => s.updaterNetworkError,
      'updaterPermissionNeeded' => s.updaterPermissionNeeded,
      'updaterDownloadFailed' => s.updaterDownloadFailed,
      _ => s.updaterError,
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final s = S.of(context)!;
    final result = _result;

    return AlertDialog(
      backgroundColor: colors.cardBackground,
      title: Text(
        s.updaterCheckForUpdates,
        style: TextStyle(color: colors.textPrimary),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_checking)
            Text(s.updaterChecking, style: TextStyle(color: colors.textSecondary))
          else if (_errorKey != null)
            Text(_text(context, _errorKey!),
                style: TextStyle(color: colors.textSecondary))
          else if (result != null &&
              result.decision == UpdateDecision.updateAvailable)
            ...[
              Text(
                s.updaterVersionTransition(
                  result.currentVersion,
                  result.latest!.versionName,
                ),
                style: TextStyle(color: colors.textPrimary),
              ),
              const SizedBox(height: 12),
              Text(
                s.updaterCancelHint,
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
            ]
          else
            Text(s.updaterUpToDate, style: TextStyle(color: colors.textSecondary)),
          if (_progress != null) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(value: _progress),
            const SizedBox(height: 8),
            Text(
              _progress! >= 1.0
                  ? s.updaterVerifying
                  : s.updaterProgress((_progress! * 100).round()),
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
            ),
          ],
          if (_installing) ...[
            const SizedBox(height: 16),
            Text(s.updaterInstalling, style: TextStyle(color: colors.textSecondary)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.close,
              style: TextStyle(color: colors.textSecondary)),
        ),
        if (result?.decision == UpdateDecision.updateAvailable &&
            _progress == null &&
            !_installing)
          TextButton(
            onPressed: _downloadAndInstall,
            child: Text(s.updaterDownloadAndInstall,
                style: TextStyle(color: colors.accentText)),
          ),
      ],
    );
  }
}
