import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:heroicons/heroicons.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/core/automation/automation_id.dart';
import 'package:satonero_mobile/core/automation/automation_ids.dart';
import 'package:satonero_mobile/shared/providers/drawer_provider.dart';
import 'package:satonero_mobile/shared/widgets/notification_history_bell_widget.dart';
import 'dart:async';

/// Animated Mostro logo widget that shows normal logo and switches to happy logo on tap
class AnimatedSatoneroLogo extends StatefulWidget {
  const AnimatedSatoneroLogo({super.key});

  @override
  State<AnimatedSatoneroLogo> createState() => _AnimatedSatoneroLogoState();
}

class _AnimatedSatoneroLogoState extends State<AnimatedSatoneroLogo> {
  bool _isHappy = false;
  Timer? _timer;

  void _onTap() {
    if (_timer?.isActive == true) {
      return; // Prevent multiple taps during animation
    }

    setState(() {
      _isHappy = true;
    });

    _timer = Timer(const Duration(milliseconds: 500), () {
      if (mounted) {
        setState(() {
          _isHappy = false;
        });
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _onTap,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 150),
        child: Image.asset(
          _isHappy
              ? 'assets/images/satonero-happy-100.png'
              : 'assets/images/satonero-100.png',
          key: ValueKey(_isHappy),
          height: 32,
          width: 32,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
}

class SatoneroAppBar extends ConsumerWidget implements PreferredSizeWidget {
  final Widget? title;
  final bool showBackButton;
  final bool showDrawerButton;
  final List<Widget>? actions;

  const SatoneroAppBar({
    super.key,
    this.title,
    this.showBackButton = false,
    this.showDrawerButton = true,
    this.actions,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppTheme.colors(context);

    // Determine what to show in the leading position
    Widget? leading;
    if (showBackButton) {
      leading = Padding(
        padding: const EdgeInsets.only(left: 16.0),
        child: IconButton(
          icon: HeroIcon(
            HeroIcons.arrowLeft,
            style: HeroIconStyle.outline,
            color: colors.appBarInk,
            size: 28,
          ),
          onPressed: () => context.pop(),
        ).withAutomationId(AutomationIds.appBarBack),
      );
    } else if (showDrawerButton) {
      leading = Padding(
        padding: const EdgeInsets.only(left: 16.0),
        child: IconButton(
          icon: HeroIcon(
            HeroIcons.bars3,
            style: HeroIconStyle.outline,
            color: colors.appBarInk,
            size: 28,
          ),
          onPressed: () => ref.read(drawerProvider.notifier).toggleDrawer(),
        ).withAutomationId(AutomationIds.appBarDrawer),
      );
    }

    // Use provided actions or default to just notification bell
    List<Widget> appBarActions = actions ??
        [
          const NotificationBellWidget(),
          const SizedBox(width: 16),
        ];

    final brandBar = colors.appBarBackground != null;

    return AppBar(
      backgroundColor: colors.appBarColor,
      elevation: 0,
      leadingWidth: 70,
      // Bitcoin Mode only: a gold sheen and the Bitcoin mark behind the bar.
      // Light and dark leave appBarBackground null, so their bar is exactly
      // as before.
      flexibleSpace: brandBar
          ? IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      colors.appBarBackground!,
                      const Color(0xFF3A1D00),
                    ],
                  ),
                ),
                child: Stack(
                  children: [
                    Positioned(
                      right: 76,
                      top: 8,
                      child: Text(
                        '\u20BF',
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                          color: colors.appBarBackground == null
                              ? Colors.transparent
                              : const Color(0x33FFD24A),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : null,
      title: title ?? const AnimatedSatoneroLogo(),
      centerTitle: true,
      // Add bottom border similar to bottom navbar
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1.0),
        child: Container(
          height: 1.0,
          color: colors.divider,
        ),
      ),
      leading: leading,
      actions: appBarActions,
    );
  }

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 1.0);
}
