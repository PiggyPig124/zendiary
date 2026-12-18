import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/zen_theme.dart';
import '../../models/todo_task.dart';
import '../../models/unified_item.dart';
import '../../providers/app_providers.dart';
import '../../providers/notification_provider.dart';
import '../../providers/reminder_rule_provider.dart';
import '../../services/today_list_service.dart';
import '../../services/today_missed_service.dart';
import '../../services/unified_item_service.dart';
import '../common/search_overlay.dart';
import '../common/task_attention_fields.dart';
import '../navigation_state.dart';
import '../timeline/timeline_data.dart';
import '../timeline/timeline_shared.dart';
import 'course_updates_dialog.dart';
import 'dashboard_agenda.dart';
import 'dashboard_frame.dart';
import 'item_details/unified_item_details_sheet.dart';
import 'reminder_status_card.dart';
import 'today_missed_section.dart';
import 'today_page_header.dart';
import 'today_todo_board.dart';
import 'workspace_shared_helpers.dart';

class TodayView extends ConsumerStatefulWidget {
  const TodayView({super.key});

  @override
  ConsumerState<TodayView> createState() => _TodayViewState();
}

class _TodayViewState extends ConsumerState<TodayView> {
  String? _course;

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(currentTimeProvider);
    ref.watch(dayBoundaryProvider);
    final todos = ref.watch(todoListProvider);
    final rules = ref.watch(reminderRuleProvider);
    final entries = ref.watch(timelineEntriesProvider);
    final pendingInboxCount = ref.watch(pendingInboxCountProvider);
    final courses =
        todos
            .where((todo) => !todo.isArchived)
            .map((todo) => todo.courseCode)
            .where((course) => course.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final selectedCourse = courses.contains(_course) ? _course : null;
    final visibleTodos = selectedCourse == null
        ? todos
        : todos.where((todo) => todo.courseCode == selectedCourse).toList();
    final list = TodayListService.build(
      todos: visibleTodos,
      rules: rules,
      now: now,
    );
    final missed = TodayMissedService.fromActionable(
      list.actionable,
      now: now,
      rules: rules,
    );
    final missedIds = missed.map((todo) => todo.id).toSet();
    final actionable = list.actionable
        .where((todo) => !missedIds.contains(todo.id))
        .toList();
    final completedToday = list.completedOn(now);
    final completedTodayIds = completedToday.map((todo) => todo.id).toSet();
    final boardTodos = [...actionable, ...list.upcoming, ...completedToday]
      ..sort(TodayListService.compare);
    final earlierCompleted = list.completed
        .where((todo) => !completedTodayIds.contains(todo.id))
        .toList();
    final summary = buildTimelineDaySummary(
      day: now,
      events: entries,
      todos: todos,
      rules: rules,
      actionPriorityFilter: null,
      floatingTodoPolicy: TimelineFloatingTodoPolicy.exclude,
    );
    final events = mergeTimelineCrossDayEvents(
      summary,
      events: entries,
      rules: rules,
    ).events;
    final reminders = buildStandaloneReminderItemsForDay(
      rules: rules,
      day: now,
    );
    final health = Platform.isAndroid
        ? ref.watch(notificationHealthProvider).asData?.value
        : null;
    void settings() =>
        ref.read(navIndexProvider.notifier).setIndex(navIndexSettings);
    Future<void> edit(TodoTask todo) async {
      final updated = await showTaskAttentionDialog(context, todo);
      if (updated != null) {
        ref.read(todoListProvider.notifier).updateTodo(updated);
      }
    }

    void closeTodo(TodoTask todo) {
      ref.read(todoListProvider.notifier).archiveTodo(todo.id);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已关闭 · ${todo.title}'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () => ref
                .read(todoListProvider.notifier)
                .archiveTodo(todo.id, archived: false),
          ),
        ),
      );
    }

    Widget tile(TodoTask todo, {bool pending = false}) => WorkspaceItemTile(
      item: unifiedTodoItem(todo, now),
      hint: TodayListService.reason(todo, now),
      onToggle: pending ? null : () => toggleTodayTodo(context, ref, todo),
      onTap: () => pending
          ? edit(todo)
          : showUnifiedItemDetails(context, ref, unifiedTodoItem(todo, now)),
      trailing: PopupMenuButton<String>(
        tooltip: '处理事项',
        onSelected: (action) {
          if (action == 'edit') {
            edit(todo);
            return;
          }
          if (action == 'details') {
            showUnifiedItemDetails(context, ref, unifiedTodoItem(todo, now));
            return;
          }
          closeTodo(todo);
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'edit', child: Text('类型与关注日期')),
          if (todo.deadline != null && !now.isBefore(todo.deadline!))
            const PopupMenuItem(value: 'details', child: Text('补做 / 查看详情')),
          const PopupMenuItem(value: 'close', child: Text('关闭事项')),
        ],
      ),
    );
    Widget folded(
      String title,
      List<TodoTask> values, {
      bool pending = false,
    }) => Card(
      child: ExpansionTile(
        title: Text('$title (${values.length})'),
        children: values.map((todo) => tile(todo, pending: pending)).toList(),
      ),
    );
    Widget sectionShortcut(
      String title,
      List<TodoTask> values, {
      bool pending = false,
    }) => TextButton(
      style: TextButton.styleFrom(
        foregroundColor: ZenTheme.textMuted,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 32),
        textStyle: ZenTheme.labelSmall,
      ),
      child: Text('查看$title · ${values.length}'),
      onPressed: () {
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => Consumer(
            builder: (context, sheetRef, _) {
              final ids = values.map((todo) => todo.id).toSet();
              final currentValues = sheetRef
                  .watch(todoListProvider)
                  .where((todo) => ids.contains(todo.id) && !todo.isArchived);
              return SafeArea(
                child: SizedBox(
                  height: MediaQuery.sizeOf(context).height * .65,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(title, style: ZenTheme.headingSection),
                      ),
                      Expanded(
                        child: ListView(
                          children: [
                            for (final todo in currentValues)
                              tile(todo, pending: pending),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
    return DashboardFrame(
      header: TodayPageHeader(
        date: now,
        onAdd: () => showDailyTodoCreator(context, ref),
        onCapture: () =>
            ref.read(navIndexProvider.notifier).setIndex(navIndexInbox),
        onCourseUpdates: courses.isEmpty
            ? null
            : () => showCourseUpdates(context),
        onSearch: () =>
            showDialog(context: context, builder: (_) => const SearchOverlay()),
        onSettings: settings,
        onReminders: () =>
            ref.read(navIndexProvider.notifier).setIndex(navIndexReminders),
      ),
      filters: courses.isEmpty
          ? null
          : CourseFilterBar(
              courses: courses,
              selected: selectedCourse,
              onSelected: (course) => setState(() => _course = course),
              onReview: () => showCourseUpdates(context),
            ),
      shortcuts:
          list.later.isEmpty && list.expired.isEmpty && list.pending.isEmpty
          ? null
          : Wrap(
              spacing: 8,
              runSpacing: 2,
              children: [
                if (list.later.isNotEmpty) sectionShortcut('之后', list.later),
                if (list.expired.isNotEmpty)
                  sectionShortcut('已截止，待处理', list.expired),
                if (list.pending.isNotEmpty)
                  sectionShortcut('待补充', list.pending, pending: true),
              ],
            ),
      tasks: TodayTodoBoard(
        todos: boardTodos,
        now: now,
        emptyText: list.expired.isEmpty && missed.isEmpty
            ? '今天没有待处理事项'
            : '其余事项已处理',
        collapsible: true,
        initiallyExpanded:
            boardTodos.length <= TodayTodoBoard.collapsedPreviewLimit ||
            completedToday.isNotEmpty,
        onToggle: (todo) => toggleTodayTodo(context, ref, todo),
        onOpen: (todo) =>
            showUnifiedItemDetails(context, ref, unifiedTodoItem(todo, now)),
        onEdit: edit,
        onClose: closeTodo,
      ),
      supporting: [
        if (events.isNotEmpty)
          DashboardAgenda(
            events: events,
            now: now,
            onOpen: (event) =>
                showUnifiedItemDetails(context, ref, unifiedEventItem(event)),
            onCalendar: () {
              ref.read(selectedDayProvider.notifier).set(now);
              ref
                  .read(timelineViewModeProvider.notifier)
                  .set(TimelineViewMode.day);
              ref.read(navIndexProvider.notifier).setIndex(navIndexPlan);
            },
          ),
        if (reminders.isNotEmpty)
          WorkspaceReminderSection(
            items: reminders,
            onTap: (item) => showUnifiedItemDetails(context, ref, item),
          ),
        if (rules.any(
          (rule) => rule.isActive && rule.disturbanceLevel != 'silent',
        ))
          const ReminderStatusCard(compact: true),
        if (pendingInboxCount > 0)
          _TodayInboxPrompt(
            count: pendingInboxCount,
            onOpen: () =>
                ref.read(navIndexProvider.notifier).setIndex(navIndexInbox),
          ),
        if (missed.isNotEmpty)
          TodayMissedSection(
            todos: missed,
            now: now,
            onTap: (todo) => showUnifiedItemDetails(
              context,
              ref,
              unifiedTodoItem(todo, now),
            ),
            onComplete: (todo) => toggleTodayTodo(context, ref, todo),
            onReschedule: (todo) =>
                rescheduleMissedTodo(context, ref, todo, now: now),
            onUnschedule: (todo) => unscheduleMissedTodo(context, ref, todo),
          ),
        if (list.expired.isNotEmpty) folded('已截止，待处理', list.expired),
        if (list.pending.isNotEmpty) folded('待补充', list.pending, pending: true),
        if (list.later.isNotEmpty) folded('之后', list.later),
        if (earlierCompleted.isNotEmpty) folded('已完成', earlierCompleted),
        if (health?.needsAction == true)
          _TodayNotificationHealthBanner(
            message: health!.actionMessage,
            onOpenSettings: settings,
          ),
      ],
    );
  }
}

class _TodayNotificationHealthBanner extends StatelessWidget {
  final String message;
  final VoidCallback onOpenSettings;

  const _TodayNotificationHealthBanner({
    required this.message,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
      decoration: BoxDecoration(
        color: ZenTheme.statusOverdueBg,
        borderRadius: BorderRadius.circular(ZenTheme.radiusMd),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.notifications_off_outlined,
            size: 18,
            color: ZenTheme.statusOverdue,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: ZenTheme.labelSmall.copyWith(color: ZenTheme.textHeading),
            ),
          ),
          TextButton(
            onPressed: onOpenSettings,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              visualDensity: VisualDensity.compact,
            ),
            child: const Text('去设置'),
          ),
        ],
      ),
    );
  }
}

class _TodayInboxPrompt extends StatelessWidget {
  final int count;
  final VoidCallback onOpen;

  const _TodayInboxPrompt({required this.count, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ZenTheme.backgroundMuted,
      borderRadius: BorderRadius.circular(ZenTheme.radiusMd),
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.inbox_outlined, size: 19),
        title: Text('收件箱有 $count 条待确认事项'),
        subtitle: const Text('确认或忽略后，它们就不会继续占用你的注意力。'),
        trailing: const Icon(Icons.chevron_right),
        onTap: onOpen,
      ),
    );
  }
}
