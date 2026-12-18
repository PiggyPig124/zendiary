import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/zen_theme.dart';
import '../../providers/app_providers.dart';
import '../../providers/notification_provider.dart';
import '../../providers/reminder_rule_provider.dart';
import '../../providers/sync_provider.dart';
import '../../services/sync_service.dart';
import '../../services/system_notification_service.dart';
import '../settings/sync_panel.dart';
import 'reminder_status_card.dart';

class WorkspaceStatusBar extends ConsumerWidget {
  final bool embedded;

  const WorkspaceStatusBar({super.key, this.embedded = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(currentTimeProvider);
    final syncStatus = ref.watch(syncStatusProvider);
    final healthAsync = ref.watch(notificationHealthProvider);
    final rules = ref.watch(reminderRuleProvider);
    final todos = ref.watch(todoListProvider);
    final events = ref.watch(timelineEntriesProvider);
    final snoozes = ref.watch(snoozePreviewProvider).asData?.value ?? const [];

    final endOfToday = DateTime(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(days: 1));
    final todayRemainingCount = [
      ...SystemNotificationService.preview(
        rules: rules,
        todos: todos,
        events: events,
        from: now,
      ),
      ...snoozes,
    ].where((item) => item.triggerAt.isBefore(endOfToday)).length;

    final syncVisual = _syncPillStyle(syncStatus);
    final reminderVisual = _reminderPillStyle(
      health: healthAsync.asData?.value,
      todayRemainingCount: todayRemainingCount,
    );

    final pills = Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        _StatusPill(
          icon: syncVisual.icon,
          label: syncLabel(syncStatus),
          background: syncVisual.background,
          foreground: syncVisual.foreground,
          border: syncVisual.border,
          onTap: () => showDeviceSync(context),
        ),
        _StatusPill(
          icon: reminderVisual.icon,
          label: reminderVisual.label,
          background: reminderVisual.background,
          foreground: reminderVisual.foreground,
          border: reminderVisual.border,
          onTap: () => _showReminderStatusSheet(context),
        ),
      ],
    );

    if (embedded) return pills;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Align(
            alignment: Alignment.centerLeft,
            child: pills,
          ),
        ),
      ),
    );
  }
}

Future<void> _showReminderStatusSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 680),
    builder: (sheetContext) => const SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: ReminderStatusCard(),
      ),
    ),
  );
}

class _StatusPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;
  final Color border;
  final VoidCallback onTap;

  const _StatusPill({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
    required this.border,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: foreground),
              const SizedBox(width: 5),
              Text(
                label,
                style: ZenTheme.labelSmall.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

({IconData icon, Color background, Color foreground, Color border})
_syncPillStyle(SyncStatus status) {
  if (status.conflicts > 0 || status.error != null) {
    return (
      icon: Icons.sync_problem_outlined,
      background: ZenTheme.statusDeadlineBg,
      foreground: ZenTheme.statusDeadlineStrong,
      border: ZenTheme.borderDeadlineRail,
    );
  }
  if (status.inSync) {
    return (
      icon: Icons.cloud_done_outlined,
      background: ZenTheme.statusSuccessBg,
      foreground: ZenTheme.statusSuccessStrong,
      border: ZenTheme.statusSuccessBorder,
    );
  }
  if (status.connected) {
    return (
      icon: Icons.sync,
      background: ZenTheme.statusUpcomingBg,
      foreground: ZenTheme.statusUpcoming,
      border: ZenTheme.borderSubtle,
    );
  }
  return (
    icon: Icons.devices_outlined,
    background: ZenTheme.backgroundMuted,
    foreground: ZenTheme.textMuted,
    border: ZenTheme.borderSubtle,
  );
}

({
  IconData icon,
  String label,
  Color background,
  Color foreground,
  Color border,
})
_reminderPillStyle({
  required NotificationHealth? health,
  required int todayRemainingCount,
}) {
  if (health?.needsAction == true) {
    return (
      icon: Icons.notification_important_outlined,
      label: health!.actionMessage,
      background: ZenTheme.statusOverdueBg,
      foreground: ZenTheme.statusOverdue,
      border: ZenTheme.statusErrorBorder,
    );
  }
  if (todayRemainingCount > 0) {
    return (
      icon: Icons.notifications_active_outlined,
      label: '今日待提醒 $todayRemainingCount 条',
      background: ZenTheme.statusSuccessBg,
      foreground: ZenTheme.statusSuccessStrong,
      border: ZenTheme.statusSuccessBorder,
    );
  }
  return (
    icon: Icons.notifications_none_rounded,
    label: health == null ? '检查提醒状态' : '今日无待提醒 · 静默横幅就绪',
    background: ZenTheme.backgroundMuted,
    foreground: ZenTheme.textMuted,
    border: ZenTheme.borderSubtle,
  );
}
