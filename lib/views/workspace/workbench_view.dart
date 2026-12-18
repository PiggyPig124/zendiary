import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/zen_theme.dart';
import '../../models/todo_task.dart';
import '../../models/unified_item.dart';
import '../../providers/app_providers.dart';
import '../../providers/notification_provider.dart';
import '../../providers/reminder_rule_provider.dart';
import '../../providers/task_collection_provider.dart';
import '../../services/home_timeline_service.dart';
import '../../services/system_notification_service.dart';
import '../navigation_state.dart';
import '../settings/sync_panel.dart';
import 'course_updates_dialog.dart';
import 'home_quick_capture_bar.dart';
import 'task_row.dart';
import 'workspace_status_bar.dart';
import 'workspace_task_actions.dart';
import 'workspace_views.dart' show showUnifiedItemDetails, showDailyTodoCreator;

class WorkbenchView extends ConsumerWidget {
  const WorkbenchView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(currentTimeProvider);
    ref.watch(dayBoundaryProvider);
    final tasks = ref.watch(todoListProvider);
    final events = ref.watch(timelineEntriesProvider);
    final rules = ref.watch(reminderRuleProvider);
    final health = ref.watch(notificationHealthProvider).asData?.value;

    final timeline = HomeTimelineService.build(
      tasks: tasks,
      events: events,
      rules: rules,
      now: now,
    );

    ItemReminderStatus resolveReminderStatus(HomeTimelineEntry entry) =>
        SystemNotificationService.statusForItem(
          targetType: entry.targetType,
          targetId: entry.targetId,
          rules: rules,
          todos: tasks,
          events: events,
          now: now,
          health: health,
        );

    void openAllItems({String state = 'open'}) {
      ref.read(taskCollectionFilterProvider.notifier).select(state: state);
      ref.read(navIndexProvider.notifier).setIndex(navIndexItems);
    }

    return Scaffold(
      backgroundColor: ZenTheme.riceWhite,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 980;
          final contentMaxWidth = isWide ? 1120.0 : 780.0;

          final mainTimelineSections = <Widget>[
            const HomeQuickCaptureBar(),
            if (timeline.overdue.isNotEmpty) ...[
              const SizedBox(height: 16),
              _TaskCardSection(
                title: '已过截止',
                count: timeline.overdue.length,
                accent: ZenTheme.statusOverdue,
                background: ZenTheme.statusOverdueBg,
                borderColor: ZenTheme.statusErrorBorder,
                tasks: timeline.overdue,
                now: now,
                onOpen: (task) =>
                    showUnifiedItemDetails(context, ref, unifiedTodoItem(task, now)),
                onToggle: (task) async => toggleWorkspaceTask(context, ref, task),
                onArchive: (task) async => archiveWorkspaceTask(context, ref, task),
              ),
            ],
            const SizedBox(height: 16),
            _TimelineCardSection(
              title: '今天',
              count: timeline.today.length,
              accent: ZenTheme.accentGreen,
              highlighted: true,
              entries: timeline.today,
              showDate: false,
              now: now,
              emptyHint: '今天接下来没有截止、开放或日程安排',
              statusResolver: resolveReminderStatus,
              onOpen: (entry) =>
                  showUnifiedItemDetails(context, ref, entry.unifiedItem),
              onToggleTodo: (task) => toggleWorkspaceTask(context, ref, task),
            ),
            if (timeline.tomorrow.isNotEmpty) ...[
              const SizedBox(height: 16),
              _TimelineCardSection(
                title: '明天',
                count: timeline.tomorrow.length,
                accent: ZenTheme.statusUpcoming,
                highlighted: false,
                entries: timeline.tomorrow,
                showDate: false,
                now: now,
                statusResolver: resolveReminderStatus,
                onOpen: (entry) =>
                    showUnifiedItemDetails(context, ref, entry.unifiedItem),
                onToggleTodo: (task) => toggleWorkspaceTask(context, ref, task),
              ),
            ],
            if (timeline.thisWeek.isNotEmpty) ...[
              const SizedBox(height: 16),
              _TimelineCardSection(
                title: '本周',
                count: timeline.thisWeek.length,
                accent: ZenTheme.textHeading,
                highlighted: false,
                entries: timeline.thisWeek,
                showDate: true,
                now: now,
                statusResolver: resolveReminderStatus,
                onOpen: (entry) =>
                    showUnifiedItemDetails(context, ref, entry.unifiedItem),
                onToggleTodo: (task) => toggleWorkspaceTask(context, ref, task),
              ),
            ],
            if (timeline.nextWeek.isNotEmpty) ...[
              const SizedBox(height: 16),
              _NextWeekExpansionCard(
                entries: timeline.nextWeek,
                now: now,
                statusResolver: resolveReminderStatus,
                onOpen: (entry) =>
                    showUnifiedItemDetails(context, ref, entry.unifiedItem),
                onToggleTodo: (task) => toggleWorkspaceTask(context, ref, task),
              ),
            ],
          ];

          final unscheduledSection = timeline.unscheduled.isEmpty
              ? null
              : _TaskCardSection(
                  title: '无时间待办',
                  count: timeline.unscheduled.length,
                  accent: ZenTheme.textHeading,
                  background: ZenTheme.backgroundCard,
                  borderColor: ZenTheme.borderSubtle,
                  tasks: timeline.unscheduled.take(5).toList(),
                  now: now,
                  footerAction: timeline.unscheduled.length > 5
                      ? TextButton(
                          onPressed: () => openAllItems(state: 'open'),
                          child: Text(
                            '在全部事项中查看全部 ${timeline.unscheduled.length} 项',
                          ),
                        )
                      : null,
                  onOpen: (task) => showUnifiedItemDetails(
                    context,
                    ref,
                    unifiedTodoItem(task, now),
                  ),
                  onToggle: (task) async =>
                      toggleWorkspaceTask(context, ref, task),
                  onArchive: (task) async =>
                      archiveWorkspaceTask(context, ref, task),
                );

          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 100),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: contentMaxWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _HomeTopHero(
                        dateLabel: _formatHomeDate(now),
                        onAddTodo: () => showDailyTodoCreator(context, ref),
                        onMenuSelected: (value) {
                          switch (value) {
                            case 'sync':
                              showDeviceSync(context);
                            case 'course':
                              showCourseUpdates(context);
                            case 'history':
                              ref
                                  .read(navIndexProvider.notifier)
                                  .setIndex(navIndexHistory);
                            case 'settings':
                              ref
                                  .read(navIndexProvider.notifier)
                                  .setIndex(navIndexSettings);
                          }
                        },
                      ),
                      const SizedBox(height: 16),
                      if (isWide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: mainTimelineSections,
                              ),
                            ),
                            const SizedBox(width: 20),
                            SizedBox(
                              width: 316,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _TodayOverviewCard(
                                    todayCount: timeline.today.length,
                                    overdueCount: timeline.overdue.length,
                                    completedTodayCount:
                                        timeline.completedToday.length,
                                    unscheduledCount:
                                        timeline.unscheduled.length,
                                    onOpenDone: () =>
                                        openAllItems(state: 'done_all'),
                                  ),
                                  if (unscheduledSection != null) ...[
                                    const SizedBox(height: 16),
                                    unscheduledSection,
                                  ],
                                ],
                              ),
                            ),
                          ],
                        )
                      else ...[
                        ...mainTimelineSections,
                        if (unscheduledSection != null) ...[
                          const SizedBox(height: 16),
                          unscheduledSection,
                        ],
                        if (timeline.completedToday.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          _CompletedTodayFooter(
                            count: timeline.completedToday.length,
                            onTap: () => openAllItems(state: 'done_all'),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _HomeTopHero extends StatelessWidget {
  final String dateLabel;
  final VoidCallback onAddTodo;
  final ValueChanged<String> onMenuSelected;

  const _HomeTopHero({
    required this.dateLabel,
    required this.onAddTodo,
    required this.onMenuSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            runAlignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '首页',
                    style: ZenTheme.headingPage.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    dateLabel,
                    style: ZenTheme.labelMedium.copyWith(
                      color: ZenTheme.textMuted,
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton.icon(
                    onPressed: onAddTodo,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('添加事项'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  PopupMenuButton<String>(
                    tooltip: '更多管理',
                    icon: const Icon(Icons.more_horiz, color: ZenTheme.textMuted),
                    onSelected: onMenuSelected,
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'sync', child: Text('设备同步')),
                      PopupMenuItem(value: 'course', child: Text('课程信息')),
                      PopupMenuItem(value: 'history', child: Text('修改记录')),
                      PopupMenuItem(value: 'settings', child: Text('设置')),
                    ],
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          const WorkspaceStatusBar(embedded: true),
        ],
      ),
    );
  }
}

class _TodayOverviewCard extends StatelessWidget {
  final int todayCount;
  final int overdueCount;
  final int completedTodayCount;
  final int unscheduledCount;
  final VoidCallback onOpenDone;

  const _TodayOverviewCard({
    required this.todayCount,
    required this.overdueCount,
    required this.completedTodayCount,
    required this.unscheduledCount,
    required this.onOpenDone,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ZenTheme.backgroundWarm,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: ZenTheme.borderWarm),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '今日概览',
              style: ZenTheme.headingSection.copyWith(
                fontSize: 14,
                color: ZenTheme.textHeading,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                _OverviewMetric(
                  label: '今日排期',
                  value: '$todayCount',
                  color: ZenTheme.accentGreen,
                ),
                _OverviewMetric(
                  label: '无时间待办',
                  value: '$unscheduledCount',
                  color: ZenTheme.textHeading,
                ),
                if (overdueCount > 0)
                  _OverviewMetric(
                    label: '已过截止',
                    value: '$overdueCount',
                    color: ZenTheme.statusOverdue,
                  ),
              ],
            ),
            if (completedTodayCount > 0) ...[
              const SizedBox(height: 12),
              _CompletedTodayFooter(
                count: completedTodayCount,
                onTap: onOpenDone,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _OverviewMetric extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _OverviewMetric({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: ZenTheme.backgroundCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ZenTheme.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: ZenTheme.headingSection.copyWith(
              fontSize: 16,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: ZenTheme.labelSmall.copyWith(color: ZenTheme.textMuted),
          ),
        ],
      ),
    );
  }
}

class _TimelineCardSection extends StatelessWidget {
  final String title;
  final int count;
  final Color accent;
  final bool highlighted;
  final List<HomeTimelineEntry> entries;
  final bool showDate;
  final DateTime now;
  final String? emptyHint;
  final ItemReminderStatus Function(HomeTimelineEntry) statusResolver;
  final ValueChanged<HomeTimelineEntry> onOpen;
  final ValueChanged<TodoTask> onToggleTodo;

  const _TimelineCardSection({
    required this.title,
    required this.count,
    required this.accent,
    required this.highlighted,
    required this.entries,
    required this.showDate,
    required this.now,
    this.emptyHint,
    required this.statusResolver,
    required this.onOpen,
    required this.onToggleTodo,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ZenTheme.backgroundCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: highlighted ? ZenTheme.borderSage : ZenTheme.borderSubtle,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            decoration: BoxDecoration(
              color: highlighted
                  ? ZenTheme.backgroundToday
                  : ZenTheme.backgroundPale,
              border: Border(
                left: highlighted
                    ? BorderSide(color: accent, width: 3.5)
                    : BorderSide.none,
                bottom: const BorderSide(color: ZenTheme.borderSubtle),
              ),
            ),
            child: Row(
              children: [
                Text(
                  '$title · $count',
                  style: ZenTheme.headingSection.copyWith(
                    fontSize: highlighted ? 16 : 14,
                    color: accent,
                  ),
                ),
              ],
            ),
          ),
          if (entries.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Text(
                emptyHint ?? '暂无安排',
                style: ZenTheme.labelMedium.copyWith(color: ZenTheme.textMuted),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < entries.length; i++) ...[
                    _TimelineEntryRow(
                      entry: entries[i],
                      showDate: showDate,
                      isFirst: i == 0,
                      isLast: i == entries.length - 1,
                      now: now,
                      reminderStatus: statusResolver(entries[i]),
                      onOpen: () => onOpen(entries[i]),
                      onToggleTodo: entries[i].todo == null
                          ? null
                          : () => onToggleTodo(entries[i].todo!),
                    ),
                    if (i < entries.length - 1)
                      Divider(
                        height: 1,
                        indent: showDate ? 86 : 70,
                        color: ZenTheme.borderSubtle,
                      ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _NextWeekExpansionCard extends StatelessWidget {
  final List<HomeTimelineEntry> entries;
  final DateTime now;
  final ItemReminderStatus Function(HomeTimelineEntry) statusResolver;
  final ValueChanged<HomeTimelineEntry> onOpen;
  final ValueChanged<TodoTask> onToggleTodo;

  const _NextWeekExpansionCard({
    required this.entries,
    required this.now,
    required this.statusResolver,
    required this.onOpen,
    required this.onToggleTodo,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ZenTheme.backgroundPale,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: ZenTheme.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: false,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          title: Text(
            '下周 (${entries.length})',
            style: ZenTheme.headingSection.copyWith(
              fontSize: 14,
              color: ZenTheme.textMuted,
            ),
          ),
          children: [
            for (var i = 0; i < entries.length; i++) ...[
              _TimelineEntryRow(
                entry: entries[i],
                showDate: true,
                isFirst: i == 0,
                isLast: i == entries.length - 1,
                now: now,
                reminderStatus: statusResolver(entries[i]),
                onOpen: () => onOpen(entries[i]),
                onToggleTodo: entries[i].todo == null
                    ? null
                    : () => onToggleTodo(entries[i].todo!),
              ),
              if (i < entries.length - 1)
                const Divider(
                  height: 1,
                  indent: 86,
                  color: ZenTheme.borderSubtle,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TimelineEntryRow extends StatelessWidget {
  final HomeTimelineEntry entry;
  final bool showDate;
  final bool isFirst;
  final bool isLast;
  final DateTime now;
  final ItemReminderStatus? reminderStatus;
  final VoidCallback onOpen;
  final VoidCallback? onToggleTodo;

  const _TimelineEntryRow({
    required this.entry,
    required this.showDate,
    required this.isFirst,
    required this.isLast,
    required this.now,
    this.reminderStatus,
    required this.onOpen,
    this.onToggleTodo,
  });

  @override
  Widget build(BuildContext context) {
    final badge = _kindStyle(entry.kind);
    final local = entry.time.toLocal();
    final hhmm = DateFormat('HH:mm').format(local);
    final datePart = showDate ? DateFormat('M/d').format(local) : null;
    final inProgress = entry.isInProgressAt(now);
    final dotColor = inProgress ? ZenTheme.statusToday : badge.dotColor;

    return InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: showDate ? 60 : 46,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (datePart != null)
                      Text(
                        datePart,
                        style: ZenTheme.labelSmall.copyWith(
                          fontSize: 11,
                          color: ZenTheme.textMuted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    Text(
                      hhmm,
                      style: ZenTheme.labelMedium.copyWith(
                        fontWeight: FontWeight.w600,
                        color: entry.kind == HomeTimelineKind.deadline
                            ? ZenTheme.statusDeadlineStrong
                            : ZenTheme.textHeading,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 22,
                child: Column(
                  children: [
                    Expanded(
                      child: Container(
                        width: 1.5,
                        color: isFirst
                            ? Colors.transparent
                            : ZenTheme.borderSubtle,
                      ),
                    ),
                    Container(
                      width: inProgress ? 10 : 8,
                      height: inProgress ? 10 : 8,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                        border: inProgress
                            ? Border.all(
                                color: ZenTheme.statusTodayBg,
                                width: 2,
                              )
                            : null,
                      ),
                    ),
                    Expanded(
                      child: Container(
                        width: 1.5,
                        color: isLast
                            ? Colors.transparent
                            : ZenTheme.borderSubtle,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (onToggleTodo != null) ...[
                            SizedBox(
                              width: 24,
                              height: 24,
                              child: Checkbox(
                                value: entry.todo?.isCompleted ?? false,
                                onChanged: (_) => onToggleTodo!(),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Text(
                              entry.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: ZenTheme.bodyMain.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (reminderStatus != null &&
                              reminderStatus!.state !=
                                  ItemReminderDeliveryState.none)
                            _ReminderStatusIcon(status: reminderStatus!),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: badge.background,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              badge.label,
                              style: ZenTheme.labelSmall.copyWith(
                                fontSize: 11,
                                color: badge.foreground,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (inProgress)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: ZenTheme.statusTodayBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '进行中',
                                style: ZenTheme.labelSmall.copyWith(
                                  fontSize: 11,
                                  color: ZenTheme.statusToday,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          if (entry.courseLabel != null)
                            Text(
                              entry.courseLabel!,
                              style: ZenTheme.labelSmall.copyWith(
                                color: ZenTheme.textMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          if (entry.endTime != null)
                            Text(
                              '至 ${DateFormat('HH:mm').format(entry.endTime!.toLocal())}',
                              style: ZenTheme.labelSmall.copyWith(
                                color: ZenTheme.textMuted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          if (entry.location != null &&
                              entry.location!.trim().isNotEmpty)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.place_outlined,
                                  size: 13,
                                  color: ZenTheme.textMuted,
                                ),
                                const SizedBox(width: 2),
                                Flexible(
                                  child: Text(
                                    entry.location!.trim(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: ZenTheme.labelSmall,
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReminderStatusIcon extends StatelessWidget {
  final ItemReminderStatus status;

  const _ReminderStatusIcon({required this.status});

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (status.state) {
      ItemReminderDeliveryState.scheduled => (
        Icons.notifications_active_outlined,
        ZenTheme.statusSuccess,
      ),
      ItemReminderDeliveryState.portableTrayOnly => (
        Icons.notifications_none_rounded,
        ZenTheme.textMuted,
      ),
      ItemReminderDeliveryState.needsAction => (
        Icons.notification_important_outlined,
        ZenTheme.statusOverdue,
      ),
      ItemReminderDeliveryState.none => (
        Icons.notifications_off_outlined,
        ZenTheme.textMuted,
      ),
    };

    return Tooltip(
      message: status.tooltip,
      child: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Icon(icon, size: 16, color: color),
      ),
    );
  }
}

class _TaskCardSection extends StatelessWidget {
  final String title;
  final int count;
  final Color accent;
  final Color background;
  final Color borderColor;
  final List<TodoTask> tasks;
  final DateTime now;
  final Widget? footerAction;
  final ValueChanged<TodoTask> onOpen;
  final Future<void> Function(TodoTask) onToggle;
  final Future<void> Function(TodoTask) onArchive;

  const _TaskCardSection({
    required this.title,
    required this.count,
    required this.accent,
    required this.background,
    required this.borderColor,
    required this.tasks,
    required this.now,
    this.footerAction,
    required this.onOpen,
    required this.onToggle,
    required this.onArchive,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$title · $count',
              style: ZenTheme.headingSection.copyWith(
                fontSize: 14,
                color: accent,
              ),
            ),
            const SizedBox(height: 6),
            for (final task in tasks)
              WorkspaceTaskRow(
                key: ValueKey(task.id),
                task: task,
                now: now,
                onOpen: () => onOpen(task),
                onToggle: () async => onToggle(task),
                onArchive: () async => onArchive(task),
              ),
            if (footerAction != null)
              Align(alignment: Alignment.centerRight, child: footerAction),
          ],
        ),
      ),
    );
  }
}

class _CompletedTodayFooter extends StatelessWidget {
  final int count;
  final VoidCallback onTap;

  const _CompletedTodayFooter({required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ZenTheme.backgroundMuted,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              const Icon(
                Icons.check_circle_outline,
                size: 16,
                color: ZenTheme.statusSuccess,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '今天完成 · $count',
                  style: ZenTheme.labelMedium.copyWith(
                    color: ZenTheme.statusSuccessStrong,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Icon(
                Icons.chevron_right,
                size: 18,
                color: ZenTheme.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _formatHomeDate(DateTime date) {
  const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  final weekday = weekdays[(date.weekday - 1).clamp(0, 6)];
  return '${DateFormat('M月d日').format(date)} · $weekday';
}

({String label, Color background, Color foreground, Color dotColor}) _kindStyle(
  HomeTimelineKind kind,
) {
  switch (kind) {
    case HomeTimelineKind.event:
      return (
        label: '日程',
        background: ZenTheme.statusUpcomingBg,
        foreground: ZenTheme.statusUpcoming,
        dotColor: ZenTheme.statusUpcoming,
      );
    case HomeTimelineKind.scheduledTodo:
      return (
        label: '安排',
        background: ZenTheme.statusTodoBg,
        foreground: ZenTheme.statusUpcoming,
        dotColor: ZenTheme.accentMatcha,
      );
    case HomeTimelineKind.opening:
      return (
        label: '开放',
        background: ZenTheme.statusSuccessLightBg,
        foreground: ZenTheme.statusSuccessStrong,
        dotColor: ZenTheme.accentGreen,
      );
    case HomeTimelineKind.deadline:
      return (
        label: '截止',
        background: ZenTheme.statusDeadlineBg,
        foreground: ZenTheme.statusDeadlineText,
        dotColor: ZenTheme.statusDeadlineText,
      );
  }
}
