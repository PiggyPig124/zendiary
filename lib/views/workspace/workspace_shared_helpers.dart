import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../core/theme/zen_theme.dart';
import '../../models/diary_entry.dart';
import '../../models/reminder_rule.dart';
import '../../models/todo_task.dart';
import '../../models/unified_item.dart';
import '../../providers/app_providers.dart';
import '../../providers/reminder_rule_provider.dart';
import '../../services/planner_service.dart';
import '../todo/todo_create_dialog.dart';
import '../todo/todo_view.dart' show monthlyAnchorAfter;
import '../timeline/timeline_data.dart';

class WorkspaceHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  const WorkspaceHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: ZenTheme.borderSubtle)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final titleBlock = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: ZenTheme.headingPage),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: ZenTheme.labelMedium,
                ),
              ],
            ],
          );
          final actionBlock = Wrap(
            spacing: 4,
            runSpacing: 4,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: actions,
          );
          if (constraints.maxWidth < 860 && actions.isNotEmpty) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                titleBlock,
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerRight, child: actionBlock),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: titleBlock),
              if (actions.isNotEmpty) actionBlock,
            ],
          );
        },
      ),
    );
  }
}

Future<TodoTask?> showDailyTodoCreator(
  BuildContext context,
  WidgetRef ref, {
  String initialCourse = '',
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  TodoTask? created;
  await showDialog<TodoCreateResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => TodoCreateDialog(
      initialCourse: initialCourse,
      onSave: (result) async {
        final todo = TodoTask(
          id: const Uuid().v4(),
          title: result.title,
          createdAt: DateTime.now(),
          taskKind: result.taskKind,
          attentionDate: result.attentionDate,
          opensAt: result.opensAt,
          deadline: result.deadline,
          priority: result.priority,
          tags: result.tags,
          category: result.course.isEmpty ? 'general' : 'course',
          context: TaskContext(course: result.course),
        );
        final now = DateTime.now();
        final routine = result.scheduleType == 'once'
            ? null
            : ReminderRule(
                id: 'todo-routine-${todo.id}',
                title: todo.title,
                targetType: 'todo',
                targetId: todo.id,
                scheduleType: result.scheduleType,
                scheduleInterval: result.scheduleInterval,
                anchorTime: result.scheduleType == 'monthly'
                    ? monthlyAnchorAfter(now, result.scheduleDay ?? now.day)
                    : calendarDate(now),
                disturbanceLevel: 'silent',
                advanceMinutes: const [0],
                scheduleDay: result.scheduleDay,
                byDay: result.byDay,
                byMonthDay: result.scheduleDay == null
                    ? null
                    : [result.scheduleDay!],
                endDate: result.endDate,
              );
        created = await container
            .read(todoListProvider.notifier)
            .createTodo(todo, routine: routine);
      },
    ),
  );
  return created;
}

class WorkspaceReminderSection extends StatefulWidget {
  final List<UnifiedItem> items;
  final ValueChanged<UnifiedItem> onTap;
  final String title;

  const WorkspaceReminderSection({
    super.key,
    required this.items,
    required this.onTap,
    this.title = '今日提醒',
  });

  @override
  State<WorkspaceReminderSection> createState() =>
      _WorkspaceReminderSectionState();
}

class _WorkspaceReminderSectionState extends State<WorkspaceReminderSection> {
  static const _previewCount = 3;
  bool showAll = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: ZenTheme.backgroundMuted,
        borderRadius: BorderRadius.circular(ZenTheme.radiusLg),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 2),
            child: Row(
              children: [
                const Icon(
                  Icons.notifications_none_outlined,
                  size: 18,
                  color: ZenTheme.textMuted,
                ),
                const SizedBox(width: 8),
                Text(widget.title, style: ZenTheme.headingSection),
                const Spacer(),
                Text('${widget.items.length} 项', style: ZenTheme.labelSmall),
              ],
            ),
          ),
          ...widget.items
              .take(showAll ? widget.items.length : _previewCount)
              .map(
                (item) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: WorkspaceItemTile(
                    item: item,
                    onTap: () => widget.onTap(item),
                  ),
                ),
              ),
          if (widget.items.length > _previewCount)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => showAll = !showAll),
                child: Text(
                  showAll
                      ? '收起提醒'
                      : '查看其余 ${widget.items.length - _previewCount} 项提醒',
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class WorkspaceItemTile extends StatelessWidget {
  final UnifiedItem item;
  final VoidCallback? onToggle;
  final VoidCallback onTap;
  final Widget? trailing;
  final String? hint;

  const WorkspaceItemTile({
    super.key,
    required this.item,
    required this.onTap,
    this.onToggle,
    this.trailing,
    this.hint,
  });

  @override
  Widget build(BuildContext context) {
    final metadata = <String>[
      if (item.startAt != null)
        item.endAt == null
            ? DateFormat('HH:mm').format(item.startAt!)
            : '${DateFormat('HH:mm').format(item.startAt!)}–${DateFormat('HH:mm').format(item.endAt!)}',
      if (item.scheduledAt != null)
        '计划 ${DateFormat('M/d HH:mm').format(item.scheduledAt!)}',
      if (item.deadline != null)
        '截止 ${DateFormat('M/d HH:mm').format(item.deadline!)}',
    ].join(' · ');
    final fullMetadata = hint == null || metadata.isEmpty
        ? hint ?? metadata
        : '$metadata · $hint';
    return Material(
      color: ZenTheme.transparent,
      child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 2),
        leading: onToggle == null
            ? Icon(
                workspaceSourceIcon(item.source),
                size: 17,
                color: workspaceSourceColor(item),
              )
            : WorkspaceCheckbox(value: item.isCompleted, onChanged: onToggle!),
        title: Text(
          item.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: ZenTheme.textStyle(
            fontSize: 14,
            color: item.isCompleted
                ? ZenTheme.textCompleted
                : ZenTheme.textBody,
            decoration: item.isCompleted ? TextDecoration.lineThrough : null,
          ),
        ),
        subtitle: fullMetadata.isEmpty
            ? null
            : Text(fullMetadata, style: ZenTheme.labelSmall),
        trailing: trailing,
        onTap: onTap,
      ),
    );
  }
}

/// A small checkbox with a 40 px interaction target for list rows.
class WorkspaceCheckbox extends StatelessWidget {
  final bool value;
  final VoidCallback onChanged;

  const WorkspaceCheckbox({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ZenTheme.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(ZenTheme.radiusSm),
        onTap: onChanged,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: Checkbox(
              value: value,
              onChanged: (_) => onChanged(),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
      ),
    );
  }
}

List<DiaryEntry> plannerEventsForDay(WidgetRef ref, DateTime day) {
  final entries = ref.read(timelineEntriesProvider);
  final projected = buildTimelineDaySummary(
    day: day,
    events: entries,
    todos: ref.read(todoListProvider),
    rules: ref.read(reminderRuleProvider),
    floatingTodoPolicy: TimelineFloatingTodoPolicy.exclude,
  ).events;
  return [...entries, ...projected];
}

TodoTask? currentTodo(WidgetRef ref, String id) {
  for (final todo in ref.read(todoListProvider)) {
    if (todo.id == id) return todo;
  }
  return null;
}

TodoTask? currentTodoInContainer(ProviderContainer container, String id) {
  for (final todo in container.read(todoListProvider)) {
    if (todo.id == id) return todo;
  }
  return null;
}

Future<DateTime?> pickTodoSchedule(
  BuildContext context,
  TodoTask todo, {
  required DateTime now,
}) async {
  final initial =
      todo.scheduledAt ?? suggestTodoSchedule(todo, now)?.scheduledAt ?? now;
  final date = await showDatePicker(
    context: context,
    firstDate: DateTime(2020),
    lastDate: DateTime(2100),
    initialDate: DateTime(initial.year, initial.month, initial.day),
  );
  if (date == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(initial),
    initialEntryMode: TimePickerEntryMode.input,
  );
  if (time == null || !context.mounted) return null;
  return DateTime(date.year, date.month, date.day, time.hour, time.minute);
}

/// Lets the user choose a reminder trigger without changing a todo's plan.
/// The current clock is only the picker starting point; no task duration,
/// opening, deadline, or planner slot is inferred from it.
Future<DateTime?> pickExplicitReminderTime(
  BuildContext context, {
  DateTime? initial,
}) async {
  final base = initial ?? DateTime.now();
  final date = await showDatePicker(
    context: context,
    firstDate: DateTime(2020),
    lastDate: DateTime(2100),
    initialDate: DateTime(base.year, base.month, base.day),
    helpText: '选择提醒日期',
  );
  if (date == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(base),
    initialEntryMode: TimePickerEntryMode.input,
    helpText: '选择提醒时间',
  );
  if (time == null || !context.mounted) return null;
  return DateTime(date.year, date.month, date.day, time.hour, time.minute);
}

bool applyTodoSchedule(
  BuildContext context,
  WidgetRef ref,
  String todoId,
  DateTime requested, {
  bool closeDetails = false,
}) {
  final latest = currentTodo(ref, todoId);
  if (latest == null || latest.isCompleted || latest.isArchived) return false;
  final previous = latest.scheduledAt;
  final safeDate = respectTodoOpening(latest, requested);
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.of(context);
  container.read(todoListProvider.notifier).rescheduleTodo(latest.id, safeDate);
  if (closeDetails && context.mounted) Navigator.pop(context);
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        safeDate.isAtSameMomentAs(requested)
            ? '计划已调整到 ${DateFormat('M月d日 HH:mm').format(safeDate)}'
            : '待办尚未开放，计划已调整到 ${DateFormat('M月d日 HH:mm').format(safeDate)}',
      ),
      action: SnackBarAction(
        label: '撤销',
        onPressed: () {
          final current = currentTodoInContainer(container, todoId);
          if (current == null || current.isCompleted || current.isArchived) {
            return;
          }
          final currentSchedule = current.scheduledAt;
          if (currentSchedule == null ||
              !currentSchedule.isAtSameMomentAs(safeDate)) {
            return;
          }
          container
              .read(todoListProvider.notifier)
              .rescheduleTodo(todoId, previous);
        },
      ),
    ),
  );
  return true;
}

Future<void> rescheduleMissedTodo(
  BuildContext context,
  WidgetRef ref,
  TodoTask todo, {
  required DateTime now,
}) async {
  final latest = currentTodo(ref, todo.id);
  if (latest == null || latest.isCompleted || latest.isArchived) return;
  final requested = await pickTodoSchedule(context, latest, now: now);
  if (requested == null || !context.mounted) return;
  final applied = applyTodoSchedule(context, ref, todo.id, requested);
  if (!applied && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('待办已更新，未保存新的计划')));
  }
}

void unscheduleMissedTodo(BuildContext context, WidgetRef ref, TodoTask todo) {
  final latest = currentTodo(ref, todo.id);
  if (latest == null ||
      latest.isCompleted ||
      latest.isArchived ||
      latest.scheduledAt == null) {
    return;
  }
  final previous = latest.scheduledAt!;
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.of(context);
  container.read(todoListProvider.notifier).rescheduleTodo(latest.id, null);
  messenger.showSnackBar(
    SnackBar(
      content: Text('已暂不安排 · ${latest.title}'),
      action: SnackBarAction(
        label: '撤销',
        onPressed: () {
          final current = currentTodoInContainer(container, todo.id);
          if (current == null || current.isCompleted || current.isArchived) {
            return;
          }
          if (current.scheduledAt != null) return;
          container
              .read(todoListProvider.notifier)
              .rescheduleTodo(todo.id, previous);
        },
      ),
    ),
  );
}

void toggleTodayTodo(BuildContext context, WidgetRef ref, TodoTask todo) {
  final wasCompleted = todo.isCompleted;
  final previousCompletedAt = todo.completedAt;
  ref.read(todoListProvider.notifier).toggleTodo(todo.id);
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(
          wasCompleted ? '已恢复为未完成 · ${todo.title}' : '已完成 · ${todo.title}',
        ),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            final notifier = ref.read(todoListProvider.notifier);
            notifier.completeTodos([todo.id], completed: wasCompleted);
            if (wasCompleted) {
              for (final current in ref.read(todoListProvider)) {
                if (current.id != todo.id) continue;
                notifier.updateTodo(
                  current.copyWith(
                    completedAt: previousCompletedAt,
                    clearCompletedAt: previousCompletedAt == null,
                  ),
                );
                break;
              }
            }
          },
        ),
      ),
    );
}

void scheduleTodoAt(
  BuildContext context,
  WidgetRef ref,
  TodoTask todo,
  DateTime scheduledAt, {
  required String message,
}) {
  final previous = todo.scheduledAt;
  final safeDate = respectTodoOpening(todo, scheduledAt);
  ref.read(todoListProvider.notifier).rescheduleTodo(todo.id, safeDate);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        safeDate == scheduledAt
            ? message
            : '待办尚未开放，已安排到 ${DateFormat('M月d日 HH:mm').format(safeDate)}',
      ),
      action: SnackBarAction(
        label: '撤销',
        onPressed: () => ref
            .read(todoListProvider.notifier)
            .rescheduleTodo(todo.id, previous),
      ),
    ),
  );
}

IconData workspaceSourceIcon(UnifiedItemSource source) => switch (source) {
  UnifiedItemSource.event => Icons.schedule_outlined,
  UnifiedItemSource.todo => Icons.check_box_outlined,
  UnifiedItemSource.reminder => Icons.notifications_none_outlined,
  UnifiedItemSource.draft => Icons.inbox_outlined,
  UnifiedItemSource.note => Icons.notes_outlined,
};

String workspaceSourceLabel(UnifiedItemSource source) => switch (source) {
  UnifiedItemSource.event => '事件',
  UnifiedItemSource.todo => '待办',
  UnifiedItemSource.reminder => '提醒',
  UnifiedItemSource.draft => '未分类',
  UnifiedItemSource.note => '笔记',
};

String workspacePriorityLabel(String priority) => switch (priority) {
  'A' => '重要',
  'C' => '次要',
  _ => '普通',
};

Color workspaceSourceColor(UnifiedItem item) {
  if (item.isOverdue) return ZenTheme.statusOverdue;
  if (item.source == UnifiedItemSource.event) return ZenTheme.accentMatcha;
  return ZenTheme.textMuted;
}
