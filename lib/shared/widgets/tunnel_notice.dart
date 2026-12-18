import 'package:flutter/material.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/core/automation/automation_ids.dart';
import 'package:satonero_mobile/core/tunnel_relay.dart';

/// Shown on the order-creation flow while the TEST app is pinned to a relay
/// that lives on the phone itself (`127.0.0.1`).
///
/// Until the user forwards that port to the VPS over `adb reverse` or SSH, the
/// app cannot receive the node's kind-38385 info event and every order attempt
/// is refused with the "node information is not available yet" message. The
/// notice explains the one step the user has to take *before* they wonder why
/// the form will not submit.
///
/// Only rendered when [tunnelHint] is non-null (armed test environment with a
/// loopback relay), so production and any build with a reachable relay are
/// untouched.
class TunnelNotice extends StatelessWidget {
  const TunnelNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final hint = tunnelHint;
    if (hint == null) return const SizedBox.shrink();

    final colors = AppTheme.colors(context);
    return Semantics(
      identifier: AutomationIds.tunnelNotice,
      label: 'tunnel notice',
      container: true,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colors.accent.withValues(alpha: 0.35)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.lan_outlined, color: colors.accent, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                hint,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
