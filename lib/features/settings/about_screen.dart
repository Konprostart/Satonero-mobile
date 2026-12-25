import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:heroicons/heroicons.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/mostro/mostro_instance.dart';
import 'package:satonero_mobile/shared/providers/order_repository_provider.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/shared/utils/snack_bar_helper.dart';
import 'package:url_launcher/url_launcher.dart';

/// Information line shown inside a settings-style card on the About page.
class AboutRow extends StatelessWidget {
  const AboutRow({
    super.key,
    required this.label,
    required this.value,
    this.onCopy,
    this.onInfo,
    this.onTap,
    this.trailing,
  });

  final String label;
  final String value;
  final VoidCallback? onCopy;
  final VoidCallback? onInfo;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap ?? onCopy,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        color: colors.textInactive,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      value,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              if (onInfo != null)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: InkResponse(
                    onTap: onInfo,
                    radius: 20,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(Icons.info_outline,
                          size: 18, color: colors.textInactive),
                    ),
                  ),
                ),
              if (onCopy != null)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: InkResponse(
                    onTap: onCopy,
                    radius: 20,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(LucideIcons.copy,
                          size: 18, color: colors.accentText),
                    ),
                  ),
                ),
              if (trailing != null) trailing!,
            ],
          ),
        ),
      ),
    );
  }
}

/// Section heading above a group of about rows.
class AboutSection extends StatelessWidget {
  const AboutSection({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(Divider(height: 1, thickness: 1, color: colors.divider));
      }
      rows.add(children[i]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
          child: Text(
            title.toUpperCase(),
            style: TextStyle(
              color: colors.textInactive,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.1,
            ),
          ),
        ),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: colors.cardBackground,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: colors.divider),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: rows,
          ),
        ),
      ],
    );
  }
}

/// About page: app identity, version, the connected node and its advertised
/// parameters. Every value comes from what the app already holds — nothing
/// here asks the daemon for anything new.
class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key});

  static const _appName = 'Satonero';
  static const _repoUrl =
      'https://github.com/Konprostart/Satonero-mobile';
  static const _protocolUrl = 'https://github.com/MostroP2P/protocol';
  static const _appVersion =
      String.fromEnvironment('APP_VERSION', defaultValue: '');
  static const _gitCommit = String.fromEnvironment('GIT_COMMIT', defaultValue: '');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppTheme.colors(context);
    final s = S.of(context)!;
    final instance = ref.watch(orderRepositoryProvider).mostroInstance;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: HeroIcon(HeroIcons.arrowLeft, color: colors.textPrimary),
          onPressed: () => context.pop(),
        ),
        title: Text(
          s.about,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      backgroundColor: colors.scaffoldBackground,
      body: SingleChildScrollView(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 8,
          bottom: 24 + MediaQuery.of(context).viewPadding.bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context),
            AboutSection(
              title: s.appInformation,
              children: [
                AboutRow(label: s.version, value: _versionLine(context)),
                AboutRow(label: s.commitHash, value: _commitLine()),
                AboutRow(
                  label: s.license,
                  value: 'MIT',
                  onTap: () => _launchUrl(context, _repoUrl),
                ),
              ],
            ),
            AboutSection(
              title: s.mostroNode,
              children: [
                if (instance == null)
                  AboutRow(
                    label: s.mostroNode,
                    value: s.mostroInstanceNotAvailable,
                  )
                else ...[
                  AboutRow(
                    label: s.mostroPublicKey,
                    value: instance.pubKey,
                    onCopy: () => _copy(context, instance.pubKey, s),
                  ),
                  AboutRow(
                    label: s.mostroDaemonVersion,
                    value: instance.mostroVersion,
                    onCopy: () => _copy(context, instance.mostroVersion, s),
                  ),
                  AboutRow(
                    label: s.protocolVersion,
                    value: instance.protocolVersion?.toString() ?? '—',
                  ),
                  AboutRow(
                    label: s.maxOrderAmount,
                    value:
                        '${_format(instance.maxOrderAmount)} ${s.satoshis}',
                  ),
                  AboutRow(
                    label: s.minOrderAmount,
                    value:
                        '${_format(instance.minOrderAmount)} ${s.satoshis}',
                  ),
                  AboutRow(
                    label: s.orderLifespan,
                    value: '${instance.expirationHours} ${s.hours}',
                  ),
                  AboutRow(
                    label: s.serviceFee,
                    value: _formatFee(instance.fee),
                  ),
                  AboutRow(
                    label: s.fiatCurrenciesAccepted,
                    value: instance.fiatCurrenciesAccepted,
                  ),
                ],
              ],
            ),
            if (instance != null &&
                instance.bondPolicy != BondPolicy.unsupported)
              AboutSection(
                title: s.bondScreenTitle,
                children: [
                  AboutRow(
                    label: s.bondScreenTitle,
                    value: instance.bondPolicy == BondPolicy.enabled
                        ? s.privateModeOn
                        : s.privateModeOff,
                  ),
                ],
              ),
            AboutSection(
              title: s.documentation,
              children: [
                AboutRow(
                  label: s.usersDocumentationEnglish,
                  value: s.read,
                  onTap: () => _launchUrl(context, _repoUrl),
                  trailing: Icon(Icons.open_in_new,
                      size: 16, color: colors.accentText),
                ),
                AboutRow(
                  label: s.technicalDocumentation,
                  value: s.read,
                  onTap: () => _launchUrl(context, _protocolUrl),
                  trailing: Icon(Icons.open_in_new,
                      size: 16, color: colors.accentText),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final colors = AppTheme.colors(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        children: [
          Image.asset(
            'assets/images/satonero-100.png',
            width: 72,
            height: 72,
          ),
          const SizedBox(height: 10),
          Text(
            _appName,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'P2P Exchange',
            style: TextStyle(
              color: colors.textInactive,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
            ),
          ),
        ],
      ),
    );
  }

  String _versionLine(BuildContext context) {
    // `APP_VERSION` / `GIT_COMMIT` are stamped by the release build (the same
    // defines the Settings about block used); a plain debug run has neither.
    return _appVersion.isNotEmpty ? _appVersion : '—';
  }

  String _commitLine() {
    if (_gitCommit.isEmpty) return '—';
    return _gitCommit.length > 12
        ? '${_gitCommit.substring(0, 12)}…'
        : _gitCommit;
  }

  String _format(int value) => NumberFormat.decimalPattern().format(value);

  String _formatFee(double fee) => fee.toString();

  Future<void> _copy(BuildContext context, String value, S s) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (context.mounted) {
      SnackBarHelper.showTopSnackBar(
        context,
        s.copiedToClipboard,
        duration: const Duration(seconds: 2),
        backgroundColor: AppTheme.colors(context).success,
      );
    }
  }

  Future<void> _launchUrl(BuildContext context, String url) async {
    final uri = Uri.parse(url);
    final modes = <LaunchMode>[
      LaunchMode.externalApplication,
      LaunchMode.platformDefault,
    ];
    for (final mode in modes) {
      try {
        if (await launchUrl(uri, mode: mode)) return;
      } catch (_) {}
    }
    if (context.mounted) {
      SnackBarHelper.showTopSnackBar(
        context,
        S.of(context)!.cannotOpenLink,
        duration: const Duration(seconds: 3),
        backgroundColor: AppTheme.colors(context).danger,
      );
    }
  }
}
