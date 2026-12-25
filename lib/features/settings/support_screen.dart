import 'package:flutter/material.dart';
import 'package:heroicons/heroicons.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/core/automation/automation_id.dart';
import 'package:satonero_mobile/core/automation/automation_ids.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/shared/utils/snack_bar_helper.dart';
import 'package:url_launcher/url_launcher.dart';

/// One external support channel shown on the Support page.
class SupportChannel {
  const SupportChannel({
    required this.id,
    required this.title,
    required this.description,
    required this.url,
    required this.icon,
    this.isBrandIcon = false,
  });

  /// Stable id, also used as the widget key (`support.channel.<id>`).
  final String id;
  final String title;
  final String description;
  final String url;

  /// A Lucide icon, or — when [isBrandIcon] is true — a brand mark drawn from
  /// the matching glyph set (Telegram, X).
  final IconData icon;
  final bool isBrandIcon;
}

/// Where the support rows live. Keeping the list in one place means the
/// Satonero-specific contacts can later be added without touching the layout.
class SupportChannels {
  static const telegram = SupportChannel(
    id: 'telegram',
    title: 'Telegram',
    description: 'Mostro community chat on Telegram',
    url: 'https://t.me/MostroP2P',
    icon: Icons.telegram,
  );

  static const x = SupportChannel(
    id: 'x',
    title: 'X',
    description: 'Mostro news and updates on X',
    url: 'https://twitter.com/MostroP2P',
    icon: LucideIcons.atSign,
  );

  static const List<SupportChannel> all = [telegram, x];
}

/// The Support page: the general Satonero/Mostro support channels, each a
/// row that opens an external link through the platform's link handling.
///
/// No in-app stand-in screens: a tap hands the URL to the system so the user
/// lands in their Telegram / browser app.
class SupportScreen extends StatelessWidget {
  const SupportScreen({super.key, this.launcher});

  /// Opens [uri] with [mode]; defaults to `launchUrl`. Only a test seam: the
  /// production path always goes through the platform's link handling.
  final Future<bool> Function(Uri uri, LaunchMode mode)? launcher;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final s = S.of(context)!;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: HeroIcon(HeroIcons.arrowLeft, color: colors.textPrimary),
          onPressed: () => context.pop(),
        ).withAutomationId(AutomationIds.appBarBack),
        title: Text(
          s.support,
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
          top: 4,
          bottom: 24 + MediaQuery.of(context).viewPadding.bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              s.supportChannelsDescription,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 13.5,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: colors.cardBackground,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: colors.divider),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < SupportChannels.all.length; i++) ...[
                    if (i > 0)
                      Divider(
                          height: 1, thickness: 1, color: colors.divider),
                    _SupportChannelRow(
                      channel: SupportChannels.all[i],
                      launcher: launcher,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              s.supportChannelsNote,
              style: TextStyle(
                color: colors.textInactive,
                fontSize: 12,
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SupportChannelRow extends StatelessWidget {
  const _SupportChannelRow({required this.channel, this.launcher});

  final SupportChannel channel;
  final Future<bool> Function(Uri uri, LaunchMode mode)? launcher;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openChannel(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          child: Row(
            children: [
              Icon(channel.icon, size: 22, color: colors.accentText),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      channel.title,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      channel.description,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 13,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                LucideIcons.externalLink,
                size: 18,
                color: colors.textInactive,
              ),
            ],
          ),
        ),
      ),
    ).withAutomationId(
      'support.channel.${channel.id}',
      merge: false,
      label: channel.title,
    );
  }

  /// Hands the channel URL to the platform. External application first: the
  /// link must land in Telegram or the browser, never in an in-app shell.
  Future<void> _openChannel(BuildContext context) async {
    final uri = Uri.parse(channel.url);
    final open = launcher ?? launchUrl;
    final modes = <LaunchMode>[
      LaunchMode.externalApplication,
      LaunchMode.platformDefault,
    ];
    for (final mode in modes) {
      try {
        final opened = await open(uri, mode);
        if (opened) return;
      } catch (_) {
        // try the next mode
      }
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
