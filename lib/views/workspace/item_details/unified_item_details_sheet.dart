import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/zen_theme.dart';
import '../../../models/diary_entry.dart';
import '../../../models/notebook_entry.dart';
import '../../../models/reminder_rule.dart';
import '../../../models/unified_item.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/notebook_provider.dart';
import '../../../providers/notification_provider.dart';
import '../../../providers/reminder_rule_provider.dart';
import '../../../services/planner_service.dart';
import '../../../services/recurrence_service.dart';
import '../../../services/system_notification_service.dart';
import '../../common/task_attention_fields.dart';
import '../../navigation_state.dart';
import '../../timeline/timeline_data.dart';
import '../item_reminders_panel.dart';
import '../task_context_panel.dart';
import '../task_context_summary.dart';
import '../workspace_shared_helpers.dart';
import '../workspace_task_actions.dart';
import 'item_details_actions.dart';

Future<void> showUnifiedItemEditor(
  BuildContext context,
  WidgetRef ref,
  UnifiedItem item,
) async {
  final actions = ItemDetailsActions(item: item, actionContext: context);
  if (item.source == UnifiedItemSource.todo) {
    await actions.editTodoContent(context, ref, closeDetails: false);
  } else if (item.source == UnifiedItemSource.event) {
    await actions.editEvent(context, ref, closeDetails: false);
  }
}

Future<void> showUnifiedItemDetails(
  BuildContext context,
  WidgetRef ref,
  UnifiedItem item, {
  bool fromNotification = false,
  String? notificationPayload,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    constraints: const BoxConstraints(maxWidth: 680),
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => SingleChildScrollView(
      child: _UnifiedItemDetails(
        item: item,
        actionContext: context,
        fromNotification: fromNotification,
        notificationPayload: notificationPayload,
      ),
    ),
  );
}

class _UnifiedItemDetails extends ConsumerWidget {
  final UnifiedItem item;
  final BuildContext actionContext;
  final bool fromNotification;
  final String? notificationPayload;

  const _UnifiedItemDetails({
    required this.item,
    required this.actionContext,
    this.fromNotification = false,
    this.notificationPayload,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    final sourceTodo = this.item.source == UnifiedItemSource.todo
        ? ref
              .watch(todoListProvider)
              .where((todo) => todo.id == this.item.id)
              .firstOrNull
        : null;
    final item = sourceTodo == null
        ? this.item
        : unifiedTodoItem(sourceTodo, now);
    final actions = ItemDetailsActions(
      item: item,
      actionContext: actionContext,
    );
    final time = item.startAt == null
        ? null
        : DateFormat('M月d日 HH:mm').format(item.startAt!);
    final opens = sourceTodo?.opensAt == null
        ? null
        : '开放 ${DateFormat('M月d日 HH:mm').format(sourceTodo!.opensAt!)}';
    final due = item.deadline == null
        ? null
        : '截止 ${DateFormat('M月d日 HH:mm').format(item.deadline!)}';
    final scheduled = item.scheduledAt == null
        ? null
        : '计划 ${DateFormat('M月d日 HH:mm').format(item.scheduledAt!)}';
    final scheduleWarning = sourceTodo == null
        ? null
        : todoScheduleDeadlineWarning(sourceTodo);
    final sourceNotebookNote = item.source == UnifiedItemSource.note
        ? ref
              .read(notebookListProvider)
              .cast<NotebookEntry?>()
              .firstWhere((note) => note?.id == item.id, orElse: () => null)
        : null;
    final sourceDiaryNote = item.source == UnifiedItemSource.note
        ? ref
              .read(allEntriesProvider)
              .cast<DiaryEntry?>()
              .firstWhere(
                (entry) => entry?.id == item.id && entry?.category == 'note',
                orElse: () => null,
              )
        : null;
    DiaryEntry? sourceCapture;
    if (item.source == UnifiedItemSource.event ||
        item.source == UnifiedItemSource.draft) {
      sourceCapture = ref
          .read(allEntriesProvider)
          .cast<DiaryEntry?>()
          .firstWhere((entry) => entry?.id == item.id, orElse: () => null);
    } else if (item.source == UnifiedItemSource.todo &&
        sourceTodo?.sourceEntryId != null) {
      final sourceId = sourceTodo!.sourceEntryId;
      sourceCapture = ref
          .read(allEntriesProvider)
          .cast<DiaryEntry?>()
          .firstWhere((entry) => entry?.id == sourceId, orElse: () => null);
    }
    final noteBody = sourceNotebookNote?.content ?? sourceDiaryNote?.content;
    final originalCapture = sourceCapture?.content.trim();
    final showOriginalCapture =
        originalCapture != null &&
        originalCapture.isNotEmpty &&
        originalCapture != item.title.trim();
    final canScheduleToday =
        sourceTodo == null || isTodoOpenAt(sourceTodo, now);
    final canPlanTodo =
        item.source == UnifiedItemSource.todo &&
        sourceTodo != null &&
        !sourceTodo.isCompleted &&
        !sourceTodo.isArchived;
    final showQuickToday =
        canPlanTodo &&
        canScheduleToday &&
        (item.scheduledAt == null || !isSameDay(item.scheduledAt!, now));
    final scheduledToday =
        canPlanTodo &&
        item.scheduledAt != null &&
        isSameDay(item.scheduledAt!, now);
    final tomorrowAtSameTime = scheduledToday
        ? DateTime(
            item.scheduledAt!.year,
            item.scheduledAt!.month,
            item.scheduledAt!.day + 1,
            item.scheduledAt!.hour,
            item.scheduledAt!.minute,
          )
        : null;
    final canDeferToTomorrow =
        tomorrowAtSameTime != null &&
        (sourceTodo?.deadline == null ||
            !tomorrowAtSameTime.isAfter(sourceTodo!.deadline!));
    final recurringTodo = item.source == UnifiedItemSource.todo
        ? routineRuleForTodo(item.id, ref.read(reminderRuleProvider))
        : null;
    final routineDueToday =
        recurringTodo != null &&
        (isRoutineDueOnDate(item.id, now, ref.read(reminderRuleProvider)) ||
            isRoutineSkippedOnDate(
              item.id,
              now,
              ref.read(reminderRuleProvider),
            ));
    final routineSkippedToday =
        recurringTodo != null &&
        isRoutineSkippedOnDate(item.id, now, ref.read(reminderRuleProvider));
    final reminderRules = ref.watch(reminderRuleProvider);
    final sourceReminder = item.source == UnifiedItemSource.reminder
        ? reminderRules.cast<ReminderRule?>().firstWhere(
            (rule) => rule?.id == (item.sourceId ?? item.id),
            orElse: () => null,
          )
        : null;
    ReminderRule? snoozeRule;
    if (item.source == UnifiedItemSource.event) {
      snoozeRule = reminderRules.cast<ReminderRule?>().firstWhere(
        (rule) =>
            rule?.targetType == 'event' &&
            rule?.targetId == item.id &&
            rule!.isActive,
        orElse: () => null,
      );
    } else if (item.source == UnifiedItemSource.todo) {
      final todoRules = reminderRules
          .where(
            (rule) =>
                rule.targetType == 'todo' &&
                rule.targetId == item.id &&
                rule.isActive,
          )
          .toList();
      snoozeRule = todoRules.cast<ReminderRule?>().firstWhere(
        (rule) => rule?.note == '事项提醒',
        orElse: () => todoRules.cast<ReminderRule?>().firstWhere(
          (_) => true,
          orElse: () => null,
        ),
      );
    } else if (item.source == UnifiedItemSource.reminder) {
      snoozeRule = sourceReminder?.isActive == true ? sourceReminder : null;
    }
    final receivedOccurrence = fromNotification
        ? SystemNotificationService.notificationDateFromPayload(
            notificationPayload,
          )
        : null;
    final snoozeAnchor =
        receivedOccurrence ?? item.startAt ?? item.scheduledAt ?? item.deadline;
    final canSnoozeFallbackEvent =
        item.source == UnifiedItemSource.event &&
        fromNotification &&
        snoozeRule == null &&
        SystemNotificationService.isTimelineFallbackPayload(
          notificationPayload,
          item.id,
        );
    final snoozePayload = fromNotification && notificationPayload != null
        ? notificationPayload
        : snoozeRule == null
        ? notificationPayload
        : snoozeAnchor == null
        ? null
        : SystemNotificationService.occurrencePayload(
            snoozeRule.id,
            snoozeAnchor,
          );
    final canSnooze =
        fromNotification &&
        !item.isCompleted &&
        snoozeAnchor != null &&
        (snoozeRule != null || canSnoozeFallbackEvent) &&
        snoozePayload != null &&
        SystemNotificationService.supportsSnooze;

    Widget snoozeButton() {
      final anchor = snoozeAnchor;
      if (!canSnooze || anchor == null) {
        return const SizedBox.shrink();
      }
      return OutlinedButton.icon(
        onPressed: () async {
          final scheduled = await SystemNotificationService.snooze(
            title: item.title,
            payload: snoozePayload,
          );
          ref.invalidate(snoozePreviewProvider);
          if (!context.mounted) return;
          Navigator.pop(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                scheduled ? '已设为 15 分钟后再次提醒 · ${item.title}' : '当前环境暂不能注册稍后提醒',
              ),
            ),
          );
        },
        icon: const Icon(Icons.snooze_outlined),
        label: const Text('稍后 15 分钟'),
      );
    }

    final recurringEvent = item.source == UnifiedItemSource.event
        ? ref
              .read(reminderRuleProvider)
              .cast<ReminderRule?>()
              .firstWhere(
                (rule) =>
                    rule?.targetType == 'event' &&
                    rule?.targetId == item.id &&
                    rule!.isActive &&
                    !rule.isCustomReminder &&
                    rule.scheduleType != 'once' &&
                    rule.scheduleType != 'custom',
                orElse: () => null,
              )
        : null;
    final recurringReminder =
        item.source == UnifiedItemSource.reminder &&
            sourceReminder != null &&
            sourceReminder.isActive &&
            sourceReminder.scheduleType != 'once' &&
            sourceReminder.scheduleType != 'custom'
        ? sourceReminder
        : null;
    final occurrenceRule = recurringEvent ?? recurringReminder;
    final occurrenceOriginalDate =
        occurrenceRule == null || item.startAt == null
        ? null
        : RecurrenceService.originalDateForOccurrence(
            occurrenceRule,
            item.startAt!,
          );
    final hasOccurrenceOverride =
        occurrenceRule != null &&
        occurrenceOriginalDate != null &&
        occurrenceRule.overrides.any(
          (override) =>
              isSameDay(override.originalDate, occurrenceOriginalDate) &&
              (override.newTime != null ||
                  override.newDurationMinutes != null ||
                  override.clearDurationMinutes ||
                  override.newContent != null ||
                  override.newLocation != null ||
                  override.clearLocation),
        );
    final hasOccurrenceSkip =
        occurrenceRule != null &&
        occurrenceOriginalDate != null &&
        occurrenceRule.skipDates.any(
          (date) => isSameDay(date, occurrenceOriginalDate),
        );

    final courseBadge = sourceTodo != null && sourceTodo.courseCode.isNotEmpty
        ? sourceTodo.courseCode
        : null;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  workspaceSourceIcon(item.source),
                  color: ZenTheme.accentMatcha,
                ),
                const SizedBox(width: 8),
                Text(
                  workspaceSourceLabel(item.source),
                  style: ZenTheme.labelMedium,
                ),
                if (courseBadge != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: ZenTheme.backgroundPale,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      courseBadge,
                      style: ZenTheme.labelSmall.copyWith(
                        color: ZenTheme.accentGreen,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Text(
              item.title,
              style: ZenTheme.headingZen.copyWith(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                height: 1.35,
              ),
            ),
            if (time != null) ...[
              const SizedBox(height: 8),
              Text(
                item.endAt == null
                    ? time
                    : '$time – ${DateFormat('HH:mm').format(item.endAt!)}',
                style: ZenTheme.bodyMain,
              ),
            ],
            if (opens != null) ...[
              const SizedBox(height: 4),
              Text(opens, style: ZenTheme.labelMedium),
            ],
            if (due != null) ...[
              const SizedBox(height: 4),
              Text(due, style: ZenTheme.labelMedium),
            ],
            if (item.source == UnifiedItemSource.note &&
                noteBody != null &&
                noteBody.trim().isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('正文', style: ZenTheme.labelMedium),
              const SizedBox(height: 6),
              SelectableText(noteBody, style: ZenTheme.bodyMain),
            ],
            const SizedBox(height: 12),
            if (item.source == UnifiedItemSource.todo)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    onPressed: () {
                      final latest = ref
                          .read(todoListProvider)
                          .where((todo) => todo.id == item.id)
                          .firstOrNull;
                      if (latest == null) return;
                      unawaited(
                        toggleWorkspaceTask(actionContext, ref, latest),
                      );
                      Navigator.pop(context);
                    },
                    icon: const Icon(Icons.check),
                    label: Text(
                      item.isCompleted && !item.isArchived ? '标记未完成' : '完成待办',
                    ),
                  ),
                  if (canSnooze) snoozeButton(),
                ],
              ),
            if (item.source == UnifiedItemSource.event)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    onPressed: () => actions.toggleEventCompletion(context, ref),
                    icon: Icon(
                      item.isCompleted
                          ? Icons.undo_outlined
                          : Icons.check_outlined,
                    ),
                    label: Text(item.isCompleted ? '标记未完成' : '标记完成'),
                  ),
                  if (canSnooze) snoozeButton(),
                ],
              ),
            if (item.source == UnifiedItemSource.reminder &&
                sourceReminder != null &&
                !item.isArchived) ...[
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => actions.editStandaloneReminder(
                      context,
                      ref,
                      sourceReminder,
                    ),
                    icon: const Icon(Icons.edit_notifications_outlined),
                    label: const Text('编辑提醒'),
                  ),
                  if (canSnooze) snoozeButton(),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                actions.reminderDetailSummary(sourceReminder),
                style: ZenTheme.labelMedium,
              ),
            ],
            if (item.source == UnifiedItemSource.note &&
                sourceNotebookNote != null)
              FilledButton.icon(
                onPressed: () {
                  ref
                      .read(selectedNoteIdProvider.notifier)
                      .select(sourceNotebookNote.id);
                  ref.read(navIndexProvider.notifier).setIndex(navIndexNotes);
                  Navigator.pop(context);
                },
                icon: const Icon(Icons.edit_note_outlined),
                label: const Text('打开笔记'),
              ),
            if (sourceTodo != null) ...[
              const SizedBox(height: 14),
              TaskContextPanel(
                todoId: sourceTodo.id,
                section: TaskContextSection.progressOnly,
              ),
            ],
            const SizedBox(height: 12),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(top: 6),
              title: const Text('更多信息'),
              children: [
                if (showOriginalCapture) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('原文', style: ZenTheme.labelMedium),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SelectableText(
                      originalCapture,
                      style: ZenTheme.labelSmall.copyWith(
                        color: ZenTheme.textCompleted,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (sourceTodo != null && sourceTodo.subNotes.isNotEmpty) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('备注', style: ZenTheme.labelMedium),
                  ),
                  const SizedBox(height: 4),
                  for (final note in sourceTodo.subNotes)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text('• $note', style: ZenTheme.bodyMain),
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
                if (scheduled != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(scheduled, style: ZenTheme.labelMedium),
                  ),
                if (scheduleWarning != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      scheduleWarning,
                      style: ZenTheme.labelMedium.copyWith(
                        color: ZenTheme.statusOverdue,
                      ),
                    ),
                  ),
                if (item.location != null && item.location!.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(item.location!, style: ZenTheme.labelMedium),
                  ),
                if (item.tags.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: item.tags
                          .map(
                            (tag) => Chip(
                              label: Text('#$tag', style: ZenTheme.labelSmall),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ],
                if (canPlanTodo)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 0,
                      children: [
                        TextButton.icon(
                          onPressed: () =>
                              actions.editTodoContent(context, ref),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: const Text('编辑内容'),
                        ),
                        TextButton.icon(
                          onPressed: () =>
                              actions.editTodoPriority(context, ref),
                          icon: const Icon(
                            Icons.priority_high_outlined,
                            size: 18,
                          ),
                          label: Text(
                            '优先级 · ${workspacePriorityLabel(item.priority)}',
                          ),
                        ),
                      ],
                    ),
                  ),
                if (item.source == UnifiedItemSource.event)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => actions.editEvent(context, ref),
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('编辑事件时间与内容'),
                    ),
                  ),
                if (item.source == UnifiedItemSource.todo &&
                    sourceTodo != null) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if (showQuickToday)
                          TextButton.icon(
                            onPressed: () =>
                                actions.scheduleTodoToday(context, ref),
                            icon: const Icon(Icons.today_outlined),
                            label: Text(
                              item.scheduledAt == null ? '排进今天（可选）' : '改到今天',
                            ),
                          ),
                        if (canDeferToTomorrow)
                          TextButton.icon(
                            onPressed: () =>
                                actions.deferTodoToTomorrow(context, ref),
                            icon: const Icon(Icons.redo_outlined),
                            label: const Text('移到明天同一时间'),
                          ),
                        if (canPlanTodo)
                          TextButton.icon(
                            onPressed: () => actions.scheduleTodo(context, ref),
                            icon: const Icon(Icons.event_available_outlined),
                            label: Text(
                              item.scheduledAt == null ? '排进日程（可选）' : '调整排期',
                            ),
                          ),
                        TextButton.icon(
                          onPressed: () =>
                              actions.editTodoDeadline(context, ref),
                          icon: const Icon(Icons.flag_outlined),
                          label: Text(
                            item.deadline == null ? '设置截止时间' : '调整截止时间',
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () =>
                              actions.editTodoOpening(context, ref),
                          icon: const Icon(Icons.lock_clock_outlined),
                          label: Text(
                            sourceTodo.opensAt == null ? '设置开放时间' : '调整开放时间',
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () async {
                            final todo = ref
                                .read(todoListProvider)
                                .where((t) => t.id == item.id)
                                .firstOrNull;
                            if (todo == null) return;
                            final updated = await showTaskAttentionDialog(
                              context,
                              todo,
                            );
                            if (updated == null || !context.mounted) return;
                            ref
                                .read(todoListProvider.notifier)
                                .updateTodo(updated);
                            Navigator.pop(context);
                          },
                          icon: const Icon(Icons.edit_calendar_outlined),
                          label: const Text('任务类型与关注日期'),
                        ),
                      ],
                    ),
                  ),
                  if (routineDueToday) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          final notifier = ref.read(
                            reminderRuleProvider.notifier,
                          );
                          final day = DateTime(now.year, now.month, now.day);
                          if (routineSkippedToday) {
                            notifier.removeSkipDate(recurringTodo.id, day);
                          } else {
                            notifier.addSkipDate(recurringTodo.id, day);
                          }
                          final messenger = ScaffoldMessenger.of(context);
                          Navigator.pop(context);
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                routineSkippedToday
                                    ? '已恢复今天的例行事项 · ${item.title}'
                                    : '已跳过今天的例行事项 · ${item.title}',
                              ),
                              action: SnackBarAction(
                                label: '撤销',
                                onPressed: () {
                                  if (routineSkippedToday) {
                                    notifier.addSkipDate(recurringTodo.id, day);
                                  } else {
                                    notifier.removeSkipDate(
                                      recurringTodo.id,
                                      day,
                                    );
                                  }
                                },
                              ),
                            ),
                          );
                        },
                        icon: Icon(
                          routineSkippedToday
                              ? Icons.event_available_outlined
                              : Icons.event_busy_outlined,
                        ),
                        label: Text(routineSkippedToday ? '恢复今天' : '跳过今天'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  ItemRemindersPanel(
                    targetType: 'todo',
                    targetId: sourceTodo.id,
                    itemTitle: sourceTodo.title,
                    defaultAnchorTime:
                        sourceTodo.scheduledAt ?? sourceTodo.deadline,
                  ),
                  const SizedBox(height: 10),
                  TaskContextPanel(
                    todoId: sourceTodo.id,
                    section: TaskContextSection.sourceOnly,
                  ),
                ],
                if (item.source == UnifiedItemSource.event) ...[
                  const SizedBox(height: 8),
                  ItemRemindersPanel(
                    targetType: 'event',
                    targetId: item.id,
                    itemTitle: item.title,
                    defaultAnchorTime: item.startAt,
                  ),
                ],
                if (hasOccurrenceOverride)
                  Builder(
                    builder: (context) {
                      final rule = occurrenceRule;
                      final originalDate = occurrenceOriginalDate;
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => actions.restoreOccurrence(
                            context,
                            ref,
                            rule,
                            originalDate,
                          ),
                          icon: const Icon(Icons.restore_outlined, size: 18),
                          label: const Text('恢复本次原规则'),
                        ),
                      );
                    },
                  ),
                if (occurrenceRule != null && occurrenceOriginalDate != null)
                  Builder(
                    builder: (context) {
                      final rule = occurrenceRule;
                      final originalDate = occurrenceOriginalDate;
                      final isReminder =
                          item.source == UnifiedItemSource.reminder;
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: () {
                            final messenger = ScaffoldMessenger.of(context);
                            final notifier = ref.read(
                              reminderRuleProvider.notifier,
                            );
                            if (hasOccurrenceSkip) {
                              notifier.removeSkipDate(rule.id, originalDate);
                            } else {
                              notifier.addSkipDate(rule.id, originalDate);
                            }
                            Navigator.pop(context);
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  hasOccurrenceSkip
                                      ? (isReminder ? '已恢复本次提醒' : '已恢复本次出现')
                                      : (isReminder ? '已跳过本次提醒' : '已跳过本次出现'),
                                ),
                                action: SnackBarAction(
                                  label: '撤销',
                                  onPressed: () {
                                    if (hasOccurrenceSkip) {
                                      notifier.addSkipDate(
                                        rule.id,
                                        originalDate,
                                      );
                                    } else {
                                      notifier.removeSkipDate(
                                        rule.id,
                                        originalDate,
                                      );
                                    }
                                  },
                                ),
                              ),
                            );
                          },
                          icon: Icon(
                            hasOccurrenceSkip
                                ? Icons.event_available_outlined
                                : Icons.event_busy_outlined,
                          ),
                          label: Text(
                            hasOccurrenceSkip
                                ? (isReminder ? '恢复本次提醒' : '恢复本次出现')
                                : (isReminder ? '跳过本次提醒' : '跳过本次出现'),
                          ),
                        ),
                      );
                    },
                  ),
                if (item.source != UnifiedItemSource.reminder)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => actions.editTags(context, ref),
                      icon: const Icon(Icons.sell_outlined, size: 18),
                      label: const Text('编辑标签'),
                    ),
                  ),
                if (item.source == UnifiedItemSource.draft)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: () => actions.convertToTodo(context, ref),
                          icon: const Icon(Icons.checklist_outlined),
                          label: const Text('转为待办'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => actions.convertToNote(context, ref),
                          icon: const Icon(Icons.notes_outlined),
                          label: const Text('转为笔记'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => actions.convertToEvent(context, ref),
                          icon: const Icon(Icons.schedule_outlined),
                          label: const Text('转为事件'),
                        ),
                      ],
                    ),
                  ),
                if ((item.source == UnifiedItemSource.todo &&
                        sourceTodo != null) ||
                    (item.source == UnifiedItemSource.note &&
                        (sourceNotebookNote != null ||
                            sourceDiaryNote != null)) ||
                    (item.source == UnifiedItemSource.event &&
                        recurringEvent == null))
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => actions.showConversionMenu(context, ref),
                      icon: const Icon(Icons.transform_outlined),
                      label: const Text('转换类型'),
                    ),
                  ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: () => actions.toggleArchive(context, ref),
                    icon: Icon(
                      item.isArchived
                          ? Icons.unarchive_outlined
                          : Icons.archive_outlined,
                    ),
                    label: Text(item.isArchived ? '恢复到工作区' : '归档事项'),
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => actions.deleteItem(context, ref),
                    icon: const Icon(
                      Icons.delete_outline,
                      color: ZenTheme.statusOverdue,
                    ),
                    label: const Text(
                      '删除事项',
                      style: TextStyle(color: ZenTheme.statusOverdue),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
