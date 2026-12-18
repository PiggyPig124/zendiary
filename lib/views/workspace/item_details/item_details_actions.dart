import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/zen_theme.dart';
import '../../../models/diary_entry.dart';
import '../../../models/notebook_entry.dart';
import '../../../models/recurrence_override.dart';
import '../../../models/reminder_rule.dart';
import '../../../models/todo_task.dart';
import '../../../models/unified_item.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/notebook_provider.dart';
import '../../../providers/reminder_rule_provider.dart';
import '../../../services/recurrence_service.dart';
import '../../../services/planner_service.dart';
import '../../reminder/reminder_view.dart';
import '../../timeline/timeline_data.dart';
import '../../timeline/timeline_shared.dart';
import '../workspace_shared_helpers.dart';
import '../workspace_task_actions.dart';

class TodoContentDialog extends StatefulWidget {
  final TodoTask todo;

  const TodoContentDialog({super.key, required this.todo});

  @override
  State<TodoContentDialog> createState() => _TodoContentDialogState();
}

class _TodoContentDialogState extends State<TodoContentDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _notesController;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.todo.title);
    _notesController = TextEditingController(
      text: widget.todo.subNotes.join('\n'),
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('编辑待办内容'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _titleController,
              autofocus: true,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: '标题',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notesController,
              minLines: 3,
              maxLines: 7,
              decoration: const InputDecoration(
                labelText: '备注（每行一条）',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final title = _titleController.text.trim();
            if (title.isEmpty) return;
            final notes = _notesController.text
                .split('\n')
                .map((line) => line.trim())
                .where((line) => line.isNotEmpty)
                .toList();
            Navigator.pop(context, (title: title, notes: notes));
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class ItemDetailsActions {
  final UnifiedItem item;
  final BuildContext actionContext;

  const ItemDetailsActions({required this.item, required this.actionContext});

  Future<void> editStandaloneReminder(
    BuildContext context,
    WidgetRef ref,
    ReminderRule rule,
  ) async {
    final result = await showDialog<Object>(
      context: context,
      builder: (_) => ReminderEditDialog(existing: rule),
    );
    if (result == null || !context.mounted) return;
    final notifier = ref.read(reminderRuleProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    if (result is bool && result) {
      notifier.archiveRule(rule.id);
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(
          content: const Text('提醒已归档'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () => notifier.updateRule(
              rule.copyWith(
                status: rule.status == 'archived' ? 'active' : rule.status,
              ),
            ),
          ),
        ),
      );
      return;
    }
    if (result is! ReminderEditResult) return;
    final updated = rule.copyWith(
      title: result.title,
      importance: result.importance,
      disturbanceLevel: result.disturbanceLevel,
      scheduleType: result.scheduleType,
      anchorTime: result.anchorTime,
      advanceMinutes: result.advanceMinutes,
      status: result.isActive ? 'active' : 'disabled',
      displayMode: result.displayMode,
      startDate: rule.startDate ?? result.anchorTime,
      endDate: result.endDate,
      clearEndDate: result.endDate == null,
      byDay: result.byDay,
      clearByDay: result.byDay == null,
    );
    notifier.updateRule(updated);
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: const Text('提醒已更新'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => notifier.updateRule(rule),
        ),
      ),
    );
  }

  String reminderDetailSummary(ReminderRule rule) {
    final repeat = switch (rule.scheduleType) {
      'daily' => '每天',
      'weekly' => '每周',
      'every_n_days' => '每 ${rule.scheduleInterval} 天',
      'monthly' => '每月',
      _ => '单次',
    };
    final advances = rule.advanceMinutes.isEmpty
        ? '到点'
        : rule.advanceMinutes
              .map((minutes) => minutes == 0 ? '到点' : '提前 $minutes 分钟')
              .join('、');
    final state = rule.status == 'archived'
        ? '已归档'
        : rule.isActive
        ? '已启用'
        : '已暂停';
    return '$state · $repeat · $advances';
  }

  Future<void> scheduleTodo(BuildContext context, WidgetRef ref) async {
    final todo = ref
        .read(todoListProvider)
        .cast<TodoTask?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (todo == null) return;
    final requested = await pickTodoSchedule(
      context,
      todo,
      now: DateTime.now(),
    );
    if (requested == null || !context.mounted) return;
    final applied = applyTodoSchedule(
      context,
      ref,
      todo.id,
      requested,
      closeDetails: true,
    );
    if (!applied && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('待办已更新，未保存新的计划')));
    }
  }

  void deferTodoToTomorrow(BuildContext context, WidgetRef ref) {
    final todo = ref
        .read(todoListProvider)
        .cast<TodoTask?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    final previous = todo?.scheduledAt;
    if (todo == null || previous == null) return;
    final tomorrow = DateTime(
      previous.year,
      previous.month,
      previous.day + 1,
      previous.hour,
      previous.minute,
    );
    if (todo.deadline != null && tomorrow.isAfter(todo.deadline!)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('明天同一时间已晚于截止时间，请选择更早的计划时段。')),
      );
      return;
    }
    final safeDate = respectTodoOpening(todo, tomorrow);
    ref.read(todoListProvider.notifier).rescheduleTodo(todo.id, safeDate);
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '已移到 ${DateFormat('M月d日 HH:mm').format(safeDate)} · ${todo.title}',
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

  Future<void> editTodoDeadline(BuildContext context, WidgetRef ref) async {
    final todo = ref
        .read(todoListProvider)
        .cast<TodoTask?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (todo == null) return;

    final previous = todo.deadline;
    final initial =
        previous ??
        todo.scheduledAt ??
        DateTime.now().add(const Duration(days: 1));
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDate: DateTime(initial.year, initial.month, initial.day),
      helpText: '选择截止日期',
    );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: previous == null
          ? const TimeOfDay(hour: 23, minute: 59)
          : TimeOfDay.fromDateTime(previous),
      helpText: '选择截止时间',
    );
    if (time == null || !context.mounted) return;

    final deadline = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    final issue = todo.copyWith(deadline: deadline).validationMessage;
    if (issue != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(issue)));
      return;
    }
    ref.read(todoListProvider.notifier).setDeadline(item.id, deadline);
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('截止时间已设为 ${DateFormat('M月d日 HH:mm').format(deadline)}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => ref
              .read(todoListProvider.notifier)
              .setDeadline(item.id, previous),
        ),
      ),
    );
  }

  Future<void> editTodoContent(
    BuildContext context,
    WidgetRef ref, {
    bool closeDetails = true,
  }) async {
    final todo = ref
        .read(todoListProvider)
        .cast<TodoTask?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (todo == null) return;

    final updatedValues =
        await showDialog<({String title, List<String> notes})>(
          context: context,
          builder: (_) => TodoContentDialog(todo: todo),
        );
    if (updatedValues == null || !context.mounted) return;
    final latest = ref
        .read(todoListProvider)
        .cast<TodoTask?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (latest == null) return;
    final updated = latest.copyWith(
      title: updatedValues.title,
      subNotes: updatedValues.notes,
    );
    ref.read(todoListProvider.notifier).updateTodo(updated);
    if (closeDetails) Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('待办内容已更新 · ${updated.title}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => ref.read(todoListProvider.notifier).updateTodo(todo),
        ),
      ),
    );
  }

  Future<void> editTodoPriority(BuildContext context, WidgetRef ref) async {
    final todo = ref
        .read(todoListProvider)
        .cast<TodoTask?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (todo == null || todo.isCompleted || todo.isArchived) return;

    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('设置优先级', style: ZenTheme.headingZen),
              const SizedBox(height: 6),
              Text('优先级仅用于列表排序，不会改变截止时间。', style: ZenTheme.emptyStateSub),
              const SizedBox(height: 8),
              for (final option in const [
                ('A', '重要 · 今天优先'),
                ('B', '普通 · 按截止时间'),
                ('C', '次要 · 有空再做'),
              ])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    option.$1 == todo.priority
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: option.$1 == todo.priority
                        ? ZenTheme.accentMatcha
                        : ZenTheme.textMuted,
                  ),
                  title: Text(option.$2),
                  onTap: () => Navigator.pop(sheetContext, option.$1),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || selected == todo.priority || !context.mounted) {
      return;
    }
    final previous = todo.priority;
    ref.read(todoListProvider.notifier).setPriority(todo.id, selected);
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('优先级已调整为 ${workspacePriorityLabel(selected)}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => ref
              .read(todoListProvider.notifier)
              .setPriority(todo.id, previous),
        ),
      ),
    );
  }

  Future<void> editTodoOpening(BuildContext context, WidgetRef ref) async {
    final todo = ref
        .read(todoListProvider)
        .cast<TodoTask?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (todo == null) return;

    final previousOpening = todo.opensAt;
    final previousScheduled = todo.scheduledAt;
    final initial = previousOpening ?? DateTime.now();
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDate: DateTime(initial.year, initial.month, initial.day),
      helpText: '选择开放日期',
    );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: previousOpening == null
          ? const TimeOfDay(hour: 9, minute: 0)
          : TimeOfDay.fromDateTime(previousOpening),
      helpText: '选择开放时间',
    );
    if (time == null || !context.mounted) return;

    final opening = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    final adjustedScheduled =
        previousScheduled != null && previousScheduled.isBefore(opening)
        ? opening
        : previousScheduled;
    final issue = todo.copyWith(opensAt: opening).validationMessage;
    if (issue != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(issue)));
      return;
    }
    ref.read(todoListProvider.notifier).setOpensAt(item.id, opening);
    if (adjustedScheduled != previousScheduled) {
      ref
          .read(todoListProvider.notifier)
          .rescheduleTodo(item.id, adjustedScheduled);
    }
    Navigator.pop(context);
    final message = adjustedScheduled != previousScheduled
        ? '开放时间已更新，执行计划已顺延到 ${DateFormat('M月d日 HH:mm').format(opening)}'
        : '开放时间已设为 ${DateFormat('M月d日 HH:mm').format(opening)}';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            ref
                .read(todoListProvider.notifier)
                .setOpensAt(item.id, previousOpening);
            ref
                .read(todoListProvider.notifier)
                .rescheduleTodo(item.id, previousScheduled);
          },
        ),
      ),
    );
  }

  void scheduleTodoToday(BuildContext context, WidgetRef ref) {
    final todo = ref
        .read(todoListProvider)
        .cast<TodoTask?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (todo == null) return;
    final now = DateTime.now();
    final slot = suggestTodoScheduleSlot(
      todo,
      now,
      events: plannerEventsForDay(ref, now),
      scheduledTodos: ref.read(todoListProvider),
    );
    scheduleTodoAt(
      context,
      ref,
      todo,
      slot,
      message: '已安排到 ${DateFormat('HH:mm').format(slot)} · ${todo.title}',
    );
    Navigator.pop(context);
  }

  Future<void> editEvent(
    BuildContext context,
    WidgetRef ref, {
    bool closeDetails = true,
  }) async {
    final entry = ref
        .read(allEntriesProvider)
        .cast<DiaryEntry?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (entry == null) return;
    final rule = ref
        .read(reminderRuleProvider)
        .cast<ReminderRule?>()
        .firstWhere(
          (value) =>
              value?.targetType == 'event' &&
              value?.targetId == entry.id &&
              value != null &&
              !value.isCustomReminder,
          orElse: () => null,
        );
    final isRecurring =
        rule != null &&
        rule.isActive &&
        rule.scheduleType != 'once' &&
        rule.scheduleType != 'custom';
    final initialStart = item.startAt ?? entry.eventTime ?? DateTime.now();
    final initialDuration = item.endAt != null
        ? item.endAt!.difference(initialStart).inMinutes
        : entry.durationMinutes;
    final data = await showDialog<TimelineEventFormData>(
      context: context,
      builder: (_) => TimelineEventDialog(
        initialContent: item.title,
        initialTime: initialStart,
        initialDurationMinutes: initialDuration,
        initialLocation: item.location ?? entry.location ?? '',
        initialReminder: ReminderFormData.fromRule(rule),
        reminderEditable: !isRecurring,
        isEdit: true,
      ),
    );
    if (data == null || !context.mounted) return;
    if (isRecurring) {
      final originalDate =
          RecurrenceService.originalDateForOccurrence(rule, initialStart) ??
          initialStart;
      RecurrenceOverride? previous;
      for (final override in rule.overrides) {
        if (isSameDay(override.originalDate, originalDate)) {
          previous = override;
          break;
        }
      }
      ref
          .read(reminderRuleProvider.notifier)
          .updateOccurrence(
            rule.id,
            originalDate,
            newTime: data.eventTime,
            clearNewTime: false,
            newDurationMinutes: data.durationMinutes,
            clearNewDurationMinutes: data.durationMinutes == null,
            newContent: data.content,
            newLocation: data.location,
            clearNewLocation: data.location.isEmpty,
          );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('重复实例已调整（仅影响当天）'),
          duration: const Duration(seconds: 2),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              final notifier = ref.read(reminderRuleProvider.notifier);
              if (previous == null) {
                notifier.removeOverride(rule.id, originalDate);
              } else {
                notifier.upsertOverride(rule.id, previous);
              }
            },
          ),
        ),
      );
      if (closeDetails) Navigator.pop(context);
      return;
    }
    final updated = entry.copyWith(
      content: data.content,
      eventTime: data.eventTime,
      durationMinutes: data.durationMinutes,
      clearDurationMinutes: data.durationMinutes == null,
      location: data.location,
      clearLocation: data.location.isEmpty,
    );
    final previousEntry = entry;
    final previousRule = rule;
    ref.read(allEntriesProvider.notifier).editEntryFull(updated);
    syncEventReminderRule(ref, updated, data.reminder);
    final updatedRule = ref
        .read(reminderRuleProvider)
        .cast<ReminderRule?>()
        .firstWhere(
          (value) =>
              value?.targetType == 'event' &&
              value?.targetId == entry.id &&
              value != null &&
              !value.isCustomReminder,
          orElse: () => null,
        );
    final messenger = ScaffoldMessenger.of(context);
    if (closeDetails) Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '事件已调整到 ${DateFormat('M月d日 HH:mm').format(updated.sortTime)}',
        ),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            ref.read(allEntriesProvider.notifier).editEntryFull(previousEntry);
            final notifier = ref.read(reminderRuleProvider.notifier);
            if (previousRule != null) {
              notifier.upsertRuleForTarget(previousRule);
            } else if (updatedRule != null) {
              notifier.removeRuleWithoutCascade(updatedRule.id);
            }
          },
        ),
      ),
    );
  }

  void toggleEventCompletion(BuildContext context, WidgetRef ref) {
    final source = ref
        .read(allEntriesProvider)
        .cast<DiaryEntry?>()
        .firstWhere((entry) => entry?.id == item.id, orElse: () => null);
    if (source == null) return;
    final rule = ref
        .read(reminderRuleProvider)
        .cast<ReminderRule?>()
        .firstWhere(
          (value) =>
              value?.targetType == 'event' &&
              value?.targetId == source.id &&
              value != null &&
              !value.isCustomReminder,
          orElse: () => null,
        );
    final recurring =
        rule != null &&
        rule.isActive &&
        rule.scheduleType != 'once' &&
        rule.scheduleType != 'custom';
    final occurrenceTime = item.startAt ?? source.sortTime;
    if (recurring) {
      final originalDate =
          RecurrenceService.originalDateForOccurrence(rule, occurrenceTime) ??
          DateTime(
            occurrenceTime.year,
            occurrenceTime.month,
            occurrenceTime.day,
          );
      RecurrenceOverride? previous;
      for (final override in rule.overrides) {
        if (isSameDay(override.originalDate, originalDate)) {
          previous = override;
          break;
        }
      }
      final notifier = ref.read(reminderRuleProvider.notifier);
      if (!item.isCompleted) {
        notifier.upsertOverride(
          rule.id,
          previous?.copyWith(isCompleted: true, completedAt: DateTime.now()) ??
              RecurrenceOverride(
                originalDate: originalDate,
                isCompleted: true,
                completedAt: DateTime.now(),
              ),
        );
      } else if (previous == null) {
        if (isSameDay(occurrenceTime, source.sortTime)) {
          ref
              .read(allEntriesProvider.notifier)
              .editEntryFull(source.copyWith(isCompleted: false));
        }
      } else if (previous.newContent != null ||
          previous.newTime != null ||
          previous.newDurationMinutes != null ||
          previous.clearDurationMinutes ||
          previous.newLocation != null ||
          previous.clearLocation ||
          previous.note != null) {
        notifier.upsertOverride(
          rule.id,
          previous.copyWith(isCompleted: false, clearCompletedAt: true),
        );
      } else {
        notifier.removeOverride(rule.id, originalDate);
      }
    } else {
      final completed = !source.isCompleted;
      ref
          .read(allEntriesProvider.notifier)
          .editEntryFull(source.copyWith(isCompleted: completed));
      if (completed) {
        ref
            .read(reminderRuleProvider.notifier)
            .archiveActiveRulesForCompletion('event', source.id);
      } else {
        ref
            .read(reminderRuleProvider.notifier)
            .restoreCompletedRulesForTarget('event', source.id);
      }
    }
    Navigator.pop(context);
  }

  void restoreOccurrence(
    BuildContext context,
    WidgetRef ref,
    ReminderRule rule,
    DateTime originalDate,
  ) {
    ref
        .read(reminderRuleProvider.notifier)
        .removeOverride(rule.id, originalDate);
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已恢复本次原规则'), duration: Duration(seconds: 2)),
    );
  }

  void convertToTodo(BuildContext context, WidgetRef ref) {
    final source = ref
        .read(allEntriesProvider)
        .cast<DiaryEntry?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (source == null) return;
    final todo = ref
        .read(todoListProvider.notifier)
        .addTodo(
          item.title,
          sourceEntryId: source.id,
          priority: item.priority,
          tags: item.tags,
        );
    ref.read(allEntriesProvider.notifier).archiveEntry(source.id);
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('已转为待办 · ${todo.title}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            ref.read(todoListProvider.notifier).archiveTodo(todo.id);
            ref
                .read(allEntriesProvider.notifier)
                .archiveEntry(source.id, archived: false);
          },
        ),
      ),
    );
  }

  void convertToNote(BuildContext context, WidgetRef ref) {
    final source = ref
        .read(allEntriesProvider)
        .cast<DiaryEntry?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (source == null) return;
    final lines = item.title.split('\n');
    final title = lines.first.trim();
    final note = NotebookEntry(
      title: title.isEmpty ? '无标题' : title,
      content: item.title,
      tags: item.tags,
    );
    ref.read(notebookListProvider.notifier).addNote(note);
    ref.read(allEntriesProvider.notifier).archiveEntry(source.id);
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('已转为笔记 · ${note.title}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            ref.read(notebookListProvider.notifier).archiveNote(note.id);
            ref
                .read(allEntriesProvider.notifier)
                .archiveEntry(source.id, archived: false);
          },
        ),
      ),
    );
  }

  Future<void> convertToEvent(BuildContext context, WidgetRef ref) async {
    final source = ref
        .read(allEntriesProvider)
        .cast<DiaryEntry?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (source == null) return;
    final previousRule = ref
        .read(reminderRuleProvider)
        .cast<ReminderRule?>()
        .firstWhere(
          (value) =>
              value?.targetType == 'event' &&
              value?.targetId == source.id &&
              value != null &&
              !value.isCustomReminder,
          orElse: () => null,
        );
    final data = await showDialog<TimelineEventFormData>(
      context: context,
      builder: (_) => TimelineEventDialog(
        initialContent: item.title,
        initialTime: DateTime.now(),
        initialReminder: ReminderFormData.defaults(),
      ),
    );
    if (data == null || !context.mounted) return;
    ref
        .read(allEntriesProvider.notifier)
        .convertToEvent(
          source.id,
          data.eventTime,
          location: data.location,
          durationMinutes: data.durationMinutes,
        );
    final updated = ref
        .read(allEntriesProvider)
        .cast<DiaryEntry?>()
        .firstWhere((value) => value?.id == source.id, orElse: () => null);
    if (updated == null) return;
    syncEventReminderRule(ref, updated, data.reminder);
    final updatedRule = ref
        .read(reminderRuleProvider)
        .cast<ReminderRule?>()
        .firstWhere(
          (value) =>
              value?.targetType == 'event' &&
              value?.targetId == source.id &&
              value != null &&
              !value.isCustomReminder,
          orElse: () => null,
        );
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('已转为事件 · ${updated.content}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            ref.read(allEntriesProvider.notifier).editEntryFull(source);
            final notifier = ref.read(reminderRuleProvider.notifier);
            if (previousRule != null) {
              notifier.upsertRuleForTarget(previousRule);
            } else if (updatedRule != null) {
              notifier.removeRuleWithoutCascade(updatedRule.id);
            }
          },
        ),
      ),
    );
  }

  Future<void> showConversionMenu(BuildContext context, WidgetRef ref) async {
    final choices = switch (item.source) {
      UnifiedItemSource.todo => const [
        ('todo_note', '转为笔记'),
        ('todo_event', '转为事件'),
      ],
      UnifiedItemSource.note => const [
        ('note_todo', '转为待办'),
        ('note_event', '转为事件'),
      ],
      UnifiedItemSource.event => const [
        ('event_todo', '转为待办'),
        ('event_note', '转为笔记'),
      ],
      _ => const <(String, String)>[],
    };
    if (choices.isEmpty) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('转换类型', style: ZenTheme.headingZen),
              const SizedBox(height: 6),
              Text('原事项会先归档；新事项创建成功后可随时撤销。', style: ZenTheme.emptyStateSub),
              const SizedBox(height: 10),
              ...choices.map(
                (choice) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    choice.$1.endsWith('note')
                        ? Icons.notes_outlined
                        : choice.$1.endsWith('event')
                        ? Icons.schedule_outlined
                        : Icons.checklist_outlined,
                  ),
                  title: Text(choice.$2),
                  onTap: () => Navigator.pop(sheetContext, choice.$1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case 'todo_note':
        _convertTodoToNote(context, ref);
      case 'todo_event':
        await _convertTodoToEvent(context, ref);
      case 'note_todo':
        _convertNoteToTodo(context, ref);
      case 'note_event':
        await _convertNoteToEvent(context, ref);
      case 'event_todo':
        _convertEventToTodo(context, ref);
      case 'event_note':
        _convertEventToNote(context, ref);
    }
  }

  void _convertTodoToNote(BuildContext context, WidgetRef ref) {
    final todo = ref
        .read(todoListProvider)
        .cast<TodoTask?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (todo == null) return;
    final body = todo.subNotes
        .where((line) => line.trim().isNotEmpty)
        .join('\n');
    final note = NotebookEntry(
      title: todo.title,
      content: body.trim().isEmpty ? todo.title : body,
      tags: todo.tags,
    );
    ref.read(notebookListProvider.notifier).addNote(note);
    ref.read(todoListProvider.notifier).archiveTodo(todo.id);
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('已转为笔记 · ${todo.title}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            ref.read(notebookListProvider.notifier).archiveNote(note.id);
            ref
                .read(todoListProvider.notifier)
                .archiveTodo(todo.id, archived: false);
          },
        ),
      ),
    );
  }

  void _convertNoteToTodo(BuildContext context, WidgetRef ref) {
    final notebook = ref
        .read(notebookListProvider)
        .cast<NotebookEntry?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    final diary = ref
        .read(allEntriesProvider)
        .cast<DiaryEntry?>()
        .firstWhere(
          (value) => value?.id == item.id && value?.category == 'note',
          orElse: () => null,
        );
    if (notebook == null && diary == null) return;
    final title = (notebook?.title ?? item.title).trim();
    final todo = ref
        .read(todoListProvider.notifier)
        .addTodo(
          title.isEmpty ? '无标题' : title,
          priority: item.priority,
          tags: item.tags,
        );
    if (notebook != null) {
      ref.read(notebookListProvider.notifier).archiveNote(notebook.id);
    } else {
      ref.read(allEntriesProvider.notifier).archiveEntry(diary!.id);
    }
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('已转为待办 · ${todo.title}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            ref.read(todoListProvider.notifier).archiveTodo(todo.id);
            if (notebook != null) {
              ref
                  .read(notebookListProvider.notifier)
                  .archiveNote(notebook.id, archived: false);
            } else {
              ref
                  .read(allEntriesProvider.notifier)
                  .archiveEntry(diary!.id, archived: false);
            }
          },
        ),
      ),
    );
  }

  Future<void> _convertTodoToEvent(BuildContext context, WidgetRef ref) async {
    final todo = ref
        .read(todoListProvider)
        .cast<TodoTask?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (todo == null) return;
    final data = await showDialog<TimelineEventFormData>(
      context: context,
      builder: (_) => TimelineEventDialog(
        initialContent: todo.title,
        initialTime: todo.scheduledAt ?? DateTime.now(),
        initialReminder: ReminderFormData.defaults(),
      ),
    );
    if (data == null || !context.mounted) return;
    final entry = ref
        .read(allEntriesProvider.notifier)
        .addEvent(
          data.content,
          data.eventTime,
          location: data.location,
          durationMinutes: data.durationMinutes,
        );
    if (entry == null) return;
    syncEventReminderRule(ref, entry, data.reminder);
    ref.read(todoListProvider.notifier).archiveTodo(todo.id);
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('已转为事件 · ${entry.content}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            ref.read(allEntriesProvider.notifier).archiveEntry(entry.id);
            ref
                .read(todoListProvider.notifier)
                .archiveTodo(todo.id, archived: false);
          },
        ),
      ),
    );
  }

  Future<void> _convertNoteToEvent(BuildContext context, WidgetRef ref) async {
    final notebook = ref
        .read(notebookListProvider)
        .cast<NotebookEntry?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    final diary = ref
        .read(allEntriesProvider)
        .cast<DiaryEntry?>()
        .firstWhere(
          (value) => value?.id == item.id && value?.category == 'note',
          orElse: () => null,
        );
    if (notebook == null && diary == null) return;
    final content = notebook?.content.trim().isNotEmpty == true
        ? notebook!.content
        : diary?.content ?? item.title;
    final data = await showDialog<TimelineEventFormData>(
      context: context,
      builder: (_) => TimelineEventDialog(
        initialContent: content,
        initialTime: DateTime.now(),
        initialReminder: ReminderFormData.defaults(),
      ),
    );
    if (data == null || !context.mounted) return;
    final entry = ref
        .read(allEntriesProvider.notifier)
        .addEvent(
          data.content,
          data.eventTime,
          location: data.location,
          durationMinutes: data.durationMinutes,
        );
    if (entry == null) return;
    syncEventReminderRule(ref, entry, data.reminder);
    if (notebook != null) {
      ref.read(notebookListProvider.notifier).archiveNote(notebook.id);
    } else {
      ref.read(allEntriesProvider.notifier).archiveEntry(diary!.id);
    }
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('已转为事件 · ${entry.content}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            ref.read(allEntriesProvider.notifier).archiveEntry(entry.id);
            if (notebook != null) {
              ref
                  .read(notebookListProvider.notifier)
                  .archiveNote(notebook.id, archived: false);
            } else {
              ref
                  .read(allEntriesProvider.notifier)
                  .archiveEntry(diary!.id, archived: false);
            }
          },
        ),
      ),
    );
  }

  void _convertEventToTodo(BuildContext context, WidgetRef ref) {
    final entry = ref
        .read(allEntriesProvider)
        .cast<DiaryEntry?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (entry == null) return;
    final todo = ref
        .read(todoListProvider.notifier)
        .addTodo(
          item.title,
          priority: item.priority,
          scheduledAt: entry.eventTime,
          tags: entry.tags,
        );
    ref.read(allEntriesProvider.notifier).archiveEntry(entry.id);
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('已转为待办 · ${todo.title}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            ref.read(todoListProvider.notifier).archiveTodo(todo.id);
            ref
                .read(allEntriesProvider.notifier)
                .archiveEntry(entry.id, archived: false);
          },
        ),
      ),
    );
  }

  void _convertEventToNote(BuildContext context, WidgetRef ref) {
    final entry = ref
        .read(allEntriesProvider)
        .cast<DiaryEntry?>()
        .firstWhere((value) => value?.id == item.id, orElse: () => null);
    if (entry == null) return;
    final note = NotebookEntry(
      title: item.title,
      content: entry.content,
      tags: entry.tags,
    );
    ref.read(notebookListProvider.notifier).addNote(note);
    ref.read(allEntriesProvider.notifier).archiveEntry(entry.id);
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('已转为笔记 · ${note.title}'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            ref.read(notebookListProvider.notifier).archiveNote(note.id);
            ref
                .read(allEntriesProvider.notifier)
                .archiveEntry(entry.id, archived: false);
          },
        ),
      ),
    );
  }

  void toggleArchive(BuildContext context, WidgetRef ref) {
    if (item.source == UnifiedItemSource.todo) {
      final latest = ref
          .read(todoListProvider)
          .where((todo) => todo.id == item.id)
          .firstOrNull;
      if (latest == null) return;
      unawaited(archiveWorkspaceTask(actionContext, ref, latest));
      Navigator.pop(context);
      return;
    }
    final archived = !item.isArchived;
    final messenger = ScaffoldMessenger.of(context);

    void apply(bool value) {
      switch (item.source) {
        case UnifiedItemSource.event:
        case UnifiedItemSource.draft:
          ref
              .read(allEntriesProvider.notifier)
              .archiveEntry(item.id, archived: value);
        case UnifiedItemSource.todo:
          ref
              .read(todoListProvider.notifier)
              .archiveTodo(item.id, archived: value);
        case UnifiedItemSource.note:
          if (ref
              .read(notebookListProvider)
              .any((note) => note.id == item.id)) {
            ref
                .read(notebookListProvider.notifier)
                .archiveNote(item.id, archived: value);
          } else {
            ref
                .read(allEntriesProvider.notifier)
                .archiveEntry(item.id, archived: value);
          }
        case UnifiedItemSource.reminder:
          final rule = ref
              .read(reminderRuleProvider)
              .cast<ReminderRule?>()
              .firstWhere(
                (value) => value?.id == (item.sourceId ?? item.id),
                orElse: () => null,
              );
          if (rule != null) {
            ref
                .read(reminderRuleProvider.notifier)
                .updateRule(
                  rule.copyWith(status: value ? 'archived' : 'active'),
                );
          }
      }
    }

    apply(archived);
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text(archived ? '已归档事项' : '已恢复事项'),
        action: SnackBarAction(label: '撤销', onPressed: () => apply(!archived)),
      ),
    );
  }

  Future<void> deleteItem(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('永久删除事项？'),
        content: Text(
          '“${item.title}”将从工作区删除，关联的提醒和来源内容也可能被移除。若只是暂时不处理，建议使用“归档事项”。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ZenTheme.statusOverdue,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('永久删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    switch (item.source) {
      case UnifiedItemSource.event:
      case UnifiedItemSource.draft:
        ref.read(allEntriesProvider.notifier).deleteEntry(item.id);
      case UnifiedItemSource.todo:
        ref.read(todoListProvider.notifier).deleteTodo(item.id);
      case UnifiedItemSource.note:
        if (ref.read(notebookListProvider).any((note) => note.id == item.id)) {
          ref.read(notebookListProvider.notifier).deleteNote(item.id);
        } else {
          ref.read(allEntriesProvider.notifier).deleteEntry(item.id);
        }
      case UnifiedItemSource.reminder:
        ref
            .read(reminderRuleProvider.notifier)
            .deleteRule(item.sourceId ?? item.id);
    }
    Navigator.pop(context);
  }

  Future<void> editTags(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController(text: item.tags.join('，'));
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('编辑标签'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '用逗号或空格分隔标签'),
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !context.mounted) return;
    final tags = value
        .split(RegExp('[,，\\s]+'))
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toSet()
        .toList();
    switch (item.source) {
      case UnifiedItemSource.event:
      case UnifiedItemSource.draft:
        final entry = ref
            .read(allEntriesProvider)
            .cast<DiaryEntry?>()
            .firstWhere((value) => value?.id == item.id, orElse: () => null);
        if (entry != null) {
          ref
              .read(allEntriesProvider.notifier)
              .editEntryFull(entry.copyWith(tags: tags));
        }
      case UnifiedItemSource.todo:
        final todo = ref
            .read(todoListProvider)
            .cast<TodoTask?>()
            .firstWhere((value) => value?.id == item.id, orElse: () => null);
        if (todo != null) {
          todo.tags = tags;
          ref.read(todoListProvider.notifier).updateTodo(todo);
        }
      case UnifiedItemSource.note:
        final note = ref
            .read(notebookListProvider)
            .cast<NotebookEntry?>()
            .firstWhere((value) => value?.id == item.id, orElse: () => null);
        if (note != null) {
          ref
              .read(notebookListProvider.notifier)
              .updateNote(note.copyWith(tags: tags));
        } else {
          final diaryNote = ref
              .read(allEntriesProvider)
              .cast<DiaryEntry?>()
              .firstWhere((value) => value?.id == item.id, orElse: () => null);
          if (diaryNote != null) {
            ref
                .read(allEntriesProvider.notifier)
                .editEntryFull(diaryNote.copyWith(tags: tags));
          }
        }
      case UnifiedItemSource.reminder:
        break;
    }
    Navigator.pop(context);
  }
}
