import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/logger_service.dart';

/// Settings → Share Satonero.
///
/// A single, stable download link is shared everywhere: GitHub's
/// `/releases/latest` page always resolves to the newest published release, so
/// the QR code and the copied link never have to change with a new version.
class ShareSatoneroScreen extends StatelessWidget {
  const ShareSatoneroScreen({super.key});

  /// Stable landing page: GitHub redirects this to the current latest release.
  static const String downloadUrl =
      'https://github.com/Konprostart/Satonero-mobile/releases/latest';

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final l10n = S.of(context)!;

    return Scaffold(
      backgroundColor: colors.scaffoldBackground,
      appBar: AppBar(
        backgroundColor: colors.appBarColor,
        elevation: 0,
        leading: IconButton(
          icon: Icon(LucideIcons.arrowLeft, color: colors.appBarInk),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          l10n.shareSatoneroTitle,
          style: TextStyle(color: colors.appBarInk, fontWeight: FontWeight.w700),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(context, colors),
              const SizedBox(height: 24),
              _qrCard(context, colors),
              const SizedBox(height: 20),
              _shareButton(context, colors),
              const SizedBox(height: 12),
              _secondaryActions(context, colors),
              const SizedBox(height: 24),
              Text(
                l10n.shareSatoneroMessage,
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.textInactive, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, AppColors colors) {
    return Column(
      children: [
        Container(
          width: 96,
          height: 96,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colors.cardBackground,
            border: Border.all(color: colors.divider),
          ),
          padding: const EdgeInsets.all(12),
          child: Image.asset(
            'assets/images/satonero-100.png',
            fit: BoxFit.contain,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Satonero',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          S.of(context)!.shareSatoneroSubtitle,
          textAlign: TextAlign.center,
          style: TextStyle(color: colors.textSecondary, fontSize: 14),
        ),
      ],
    );
  }

  Widget _qrCard(BuildContext context, AppColors colors) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.cardBackground,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.divider),
      ),
      child: Column(
        children: [
          // The QR stays plain white/black in every theme so scanners can read
          // it; only the surrounding card follows the palette.
          Container(
            color: colors.qrBackground,
            padding: const EdgeInsets.all(12),
            child: QrImageView(
              data: downloadUrl,
              size: 200,
              backgroundColor: colors.qrBackground,
              eyeStyle: QrEyeStyle(
                eyeShape: QrEyeShape.square,
                color: colors.qrForeground,
              ),
              dataModuleStyle: QrDataModuleStyle(
                dataModuleShape: QrDataModuleShape.square,
                color: colors.qrForeground,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            S.of(context)!.shareSatoneroScanHint,
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 12),
          SelectableText(
            downloadUrl,
            key: const Key('shareSatoneroUrl'),
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.accentText, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _shareButton(BuildContext context, AppColors colors) {
    return SizedBox(
      height: 52,
      child: ElevatedButton.icon(
        key: const Key('shareSatoneroButton'),
        onPressed: () => _share(context),
        icon: Icon(LucideIcons.share2, size: 20, color: colors.onAccent),
        label: Text(
          S.of(context)!.shareSatoneroAction,
          style: TextStyle(
            color: colors.onAccent,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: colors.accent,
          foregroundColor: colors.onAccent,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    );
  }

  Widget _secondaryActions(BuildContext context, AppColors colors) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('shareSatoneroCopy'),
            onPressed: () => _copy(context),
            icon: Icon(LucideIcons.copy, size: 18, color: colors.accentText),
            label: Text(
              S.of(context)!.shareSatoneroCopy,
              style: TextStyle(
                color: colors.accentText,
                fontWeight: FontWeight.w600,
              ),
            ),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: colors.divider),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _share(BuildContext context) async {
    final l10n = S.of(context)!;
    final text = '${l10n.shareSatoneroMessageBody}\n$downloadUrl';
    try {
      await Share.share(text, subject: l10n.shareSatoneroTitle);
    } catch (e) {
      logger.w('shareSatonero: share failed: $e');
    }
  }

  Future<void> _copy(BuildContext context) async {
    final l10n = S.of(context)!;
    try {
      await Clipboard.setData(const ClipboardData(text: downloadUrl));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.shareSatoneroCopied),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      logger.w('shareSatonero: copy failed: $e');
    }
  }
}
