import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/zen_theme.dart';
import '../../models/diary_entry.dart';
import '../../models/recurrence_override.dart';
import '../../models/reminder_rule.dart';
import '../../models/todo_task.dart';
import '../../models/unified_item.dart';
import '../../providers/app_providers.dart';
import '../../providers/reminder_rule_provider.dart';
import '../../services/planner_service.dart';
import '../../services/recurrence_service.dart';
import '../../services/unified_item_service.dart';
import '../timeline/day_view.dart';
import '../timeline/month_view.dart';
import '../timeline/timeline_data.dart';
import '../timeline/timeline_shared.dart';
import '../timeline/week_view.dart';
import 'item_details/unified_item_details_sheet.dart';
import 'workspace_shared_helpers.dart';

class PlanView extends ConsumerStatefulWidget {
  const PlanView({super.key});

  @override
  ConsumerState<PlanView> createState() => _PlanViewState();
}

class _PlanViewState extends ConsumerState<PlanView> {
  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(timelineViewModeProvider);
    final day = ref.watch(selectedDayProvider);
    final entries = ref.watch(timelineEntriesProvider);
    final rules = ref.watch(reminderRuleProvider);
    final standaloneReminderItems = mode == TimelineViewMode.day
        ? buildStandaloneReminderItemsForDay(rules: rules, day: day)
        : const <UnifiedItem>[];
    final batchEvents = _eventsInBatchRange(entries, rules, mode, day);
    final period = switch (mode) {
      TimelineViewMode.day => DateFormat('M月d日').format(day),
      TimelineViewMode.week =>
        '${DateFormat('M月d日').format(startOfWeek(day))} – ${DateFormat('M月d日').format(startOfWeek(day).add(const Duration(days: 6)))}',
      TimelineViewMode.month => DateFormat('yyyy年M月').format(day),
    };
    return Column(
      children: [
        WorkspaceHeader(
          title: '日历',
          subtitle: '$period · 安排时间，也给自己留出余量',
          actions: [
            IconButton(
              tooltip: '上一页',
              onPressed: () => _move(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            IconButton(
              tooltip: '今天',
              onPressed: () =>
                  ref.read(selectedDayProvider.notifier).set(DateTime.now()),
              icon: const Icon(Icons.today_outlined),
            ),
            IconButton(
              tooltip: '下一页',
              onPressed: () => _move(1),
              icon: const Icon(Icons.chevron_right),
            ),
            IconButton(
              tooltip: '批量改期',
              onPressed: batchEvents.isEmpty
                  ? null
                  : () => _showBatchReschedulePicker(context, batchEvents),
              icon: const Icon(Icons.event_available_outlined),
            ),
            SegmentedButton<TimelineViewMode>(
              segments: const [
                ButtonSegment(value: TimelineViewMode.day, label: Text('日')),
                ButtonSegment(value: TimelineViewMode.week, label: Text('周')),
                ButtonSegment(value: TimelineViewMode.month, label: Text('月')),
              ],
              selected: {mode},
              onSelectionChanged: (value) =>
                  ref.read(timelineViewModeProvider.notifier).set(value.first),
              style: SegmentedButton.styleFrom(
                backgroundColor: ZenTheme.backgroundCard,
                foregroundColor: ZenTheme.textBody,
                selectedBackgroundColor: ZenTheme.backgroundPale,
                selectedForegroundColor: ZenTheme.accentGreen,
                side: const BorderSide(color: ZenTheme.borderSage),
              ),
            ),
          ],
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: _planTimelineContent(
              context,
              ref,
              mode,
              day,
              standaloneReminderItems,
            ),
          ),
        ),
      ],
    );
  }

  Widget _planTimelineContent(
    BuildContext context,
    WidgetRef ref,
    TimelineViewMode mode,
    DateTime day,
    List<UnifiedItem> standaloneReminderItems,
  ) {
    final timeline = switch (mode) {
      TimelineViewMode.day => DayView(
        key: const ValueKey('plan-day'),
        day: day,
        onReschedule: (entry, startAt) => _rescheduleEvent(entry, startAt),
        onItemTap: (item) => showUnifiedItemDetails(context, ref, item),
      ),
      TimelineViewMode.week => WeekView(
        key: const ValueKey('plan-week'),
        weekStart: startOfWeek(day),
        focusDay: day,
        onItemTap: (item) => showUnifiedItemDetails(context, ref, item),
        onScheduleTodo: (todo, targetDay) =>
            _scheduleTodoFromWeekCard(context, ref, todo, targetDay),
      ),
      TimelineViewMode.month => MonthView(
        key: const ValueKey('plan-month'),
        monthStart: DateTime(day.year, day.month),
        onItemTap: (item) => showUnifiedItemDetails(context, ref, item),
      ),
    };
    if (mode != TimelineViewMode.day || standaloneReminderItems.isEmpty) {
      return timeline;
    }
    return Column(
      key: const ValueKey('plan-day-with-reminders'),
      children: [
        Expanded(child: timeline),
        WorkspaceReminderSection(
          title: '当日提醒',
          items: standaloneReminderItems,
          onTap: (item) => showUnifiedItemDetails(context, ref, item),
        ),
      ],
    );
  }

  void _move(int direction) {
    final mode = ref.read(timelineViewModeProvider);
    final day = ref.read(selectedDayProvider);
    final next = switch (mode) {
      TimelineViewMode.day => day.add(Duration(days: direction)),
      TimelineViewMode.week => day.add(Duration(days: direction * 7)),
      TimelineViewMode.month => DateTime(day.year, day.month + direction, 1),
    };
    ref.read(selectedDayProvider.notifier).set(next);
  }

  List<DiaryEntry> _eventsInBatchRange(
    List<DiaryEntry> events,
    List<ReminderRule> rules,
    TimelineViewMode mode,
    DateTime selectedDay,
  ) {
    final start = switch (mode) {
      TimelineViewMode.day => DateTime(
        selectedDay.year,
        selectedDay.month,
        selectedDay.day,
      ),
      TimelineViewMode.week => startOfWeek(selectedDay),
      TimelineViewMode.month => DateTime(selectedDay.year, selectedDay.month),
    };
    final end = switch (mode) {
      TimelineViewMode.day => start.add(const Duration(days: 1)),
      TimelineViewMode.week => start.add(const Duration(days: 7)),
      TimelineViewMode.month => DateTime(start.year, start.month + 1),
    };
    return _eventsForPlanPeriod(events, rules, start, end);
  }

  Future<void> _showBatchReschedulePicker(
    BuildContext context,
    List<DiaryEntry> events,
  ) async {
    final selectedIds = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final selected = <String>{};
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final height = MediaQuery.sizeOf(context).height * .78;
            return SafeArea(
              child: SizedBox(
                height: height,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('批量改期', style: ZenTheme.headingZen),
                      const SizedBox(height: 4),
                      Text(
                        '选择事件后移动到同一天，原来的时刻和时长会保留；重复课程只改对应课次。',
                        style: ZenTheme.emptyStateSub,
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: ListView.separated(
                          itemCount: events.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final event = events[index];
                            final start = event.eventTime!;
                            final end = event.endTime;
                            final time = end == null
                                ? DateFormat('M月d日 HH:mm').format(start)
                                : '${DateFormat('M月d日 HH:mm').format(start)}–${DateFormat('HH:mm').format(end)}';
                            final eventKey = _batchEventKey(event);
                            return CheckboxListTile(
                              value: selected.contains(eventKey),
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                compactItemTitle(event.content),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(time),
                              onChanged: (value) => setSheetState(() {
                                if (value == true) {
                                  selected.add(eventKey);
                                } else {
                                  selected.remove(eventKey);
                                }
                              }),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Text(
                            '已选择 ${selected.length} 项',
                            style: ZenTheme.labelMedium,
                          ),
                          const Spacer(),
                          FilledButton(
                            onPressed: selected.isEmpty
                                ? null
                                : () => Navigator.pop(
                                    sheetContext,
                                    Set<String>.from(selected),
                                  ),
                            child: const Text('选择日期'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    if (selectedIds == null || selectedIds.isEmpty || !context.mounted) return;
    final selectedEvents = events
        .where((event) => selectedIds.contains(_batchEventKey(event)))
        .toList();
    if (selectedEvents.isEmpty) return;
    final currentDay = ref.read(selectedDayProvider);
    final picked = await showDatePicker(
      context: context,
      initialDate: currentDay,
      firstDate: DateTime(1970),
      lastDate: DateTime(2100),
      helpText: '把选中事件移动到哪一天？',
      cancelText: '取消',
      confirmText: '移动',
    );
    if (picked == null || !context.mounted) return;
    _applyBatchReschedule(
      context,
      selectedEvents,
      DateTime(picked.year, picked.month, picked.day),
    );
  }

  void _applyBatchReschedule(
    BuildContext context,
    List<DiaryEntry> selected,
    DateTime targetDay,
  ) {
    final ruleNotifier = ref.read(reminderRuleProvider.notifier);
    final previousEntries = <String, DiaryEntry>{};
    final previousRules = <String, ReminderRule?>{};
    final previousOverrides = <String, RecurrenceOverride?>{};
    final recurringDates = <String, DateTime>{};
    final recurringRuleIds = <String, String>{};
    var changed = 0;

    for (final event in selected) {
      final start = event.eventTime;
      if (start == null) continue;
      final eventKey = _batchEventKey(event);
      final movedStart = DateTime(
        targetDay.year,
        targetDay.month,
        targetDay.day,
        start.hour,
        start.minute,
        start.second,
      );
      final rule = ref
          .read(reminderRuleProvider)
          .cast<ReminderRule?>()
          .firstWhere(
            (value) =>
                value?.targetType == 'event' &&
                value?.targetId == event.id &&
                value != null &&
                !value.isCustomReminder,
            orElse: () => null,
          );
      final recurring =
          rule != null &&
          rule.isActive &&
          rule.scheduleType != 'once' &&
          rule.scheduleType != 'custom';
      if (recurring) {
        final originalDate =
            RecurrenceService.originalDateForOccurrence(rule, start) ??
            DateTime(start.year, start.month, start.day);
        RecurrenceOverride? previous;
        for (final override in rule.overrides) {
          if (isSameDay(override.originalDate, originalDate)) {
            previous = override;
            break;
          }
        }
        recurringDates[eventKey] = originalDate;
        recurringRuleIds[eventKey] = rule.id;
        previousOverrides[eventKey] = previous;
        ruleNotifier.updateOccurrence(
          rule.id,
          originalDate,
          newTime: movedStart,
          newDurationMinutes: event.durationMinutes,
          clearNewDurationMinutes: event.durationMinutes == null,
        );
      } else {
        previousEntries[eventKey] = event;
        previousRules[eventKey] = rule;
        ref
            .read(allEntriesProvider.notifier)
            .rescheduleEvent(
              event.id,
              movedStart,
              durationMinutes: event.durationMinutes,
            );
      }
      changed++;
    }

    if (changed == 0) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '已将 $changed 个事件移到 ${DateFormat('M月d日').format(targetDay)}（保留原时间）',
        ),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            final diaryNotifier = ref.read(allEntriesProvider.notifier);
            for (final entry in previousEntries.entries) {
              diaryNotifier.editEntryFull(entry.value);
              final previousRule = previousRules[entry.key];
              if (previousRule != null) {
                ruleNotifier.upsertRuleForTarget(previousRule);
              }
            }
            for (final entry in recurringDates.entries) {
              final previous = previousOverrides[entry.key];
              final ruleId = recurringRuleIds[entry.key];
              if (ruleId == null) continue;
              final rule = ref
                  .read(reminderRuleProvider)
                  .cast<ReminderRule?>()
                  .firstWhere(
                    (value) => value?.id == ruleId,
                    orElse: () => null,
                  );
              if (rule == null) continue;
              if (previous == null) {
                ruleNotifier.removeOverride(rule.id, entry.value);
              } else {
                ruleNotifier.upsertOverride(rule.id, previous);
              }
            }
          },
        ),
      ),
    );
  }

  String _batchEventKey(DiaryEntry event) =>
      '${event.id}|${event.sortTime.toIso8601String()}';

  void _scheduleTodoFromWeekCard(
    BuildContext context,
    WidgetRef ref,
    TodoTask todo,
    DateTime targetDay,
  ) {
    final now = DateTime.now();
    final target = DateTime(targetDay.year, targetDay.month, targetDay.day);
    final requested =
        suggestTodoBatchSlots(
          [todo],
          target,
          now,
          events: plannerEventsForDay(ref, target),
          scheduledTodos: ref.read(todoListProvider),
        )[todo.id] ??
        suggestedTodoScheduleForDay(target, now);
    scheduleTodoAt(
      context,
      ref,
      todo,
      requested,
      message:
          '已安排到 ${DateFormat('M月d日 HH:mm').format(requested)} · ${todo.title}',
    );
  }

  List<DiaryEntry> _eventsForPlanPeriod(
    List<DiaryEntry> entries,
    List<ReminderRule> rules,
    DateTime periodStart,
    DateTime periodEnd,
  ) {
    final result = <String, DiaryEntry>{};
    void add(DiaryEntry event) {
      if (event.eventTime == null) return;
      final key =
          '${event.id}|${event.sortTime.toIso8601String()}|${event.endTime?.toIso8601String()}';
      result[key] = event;
    }

    for (final event in eventsOverlappingPeriod(
      entries,
      periodStart,
      periodEnd,
    )) {
      add(event);
    }

    for (
      var cursor = DateTime(
        periodStart.year,
        periodStart.month,
        periodStart.day,
      );
      cursor.isBefore(periodEnd);
      cursor = cursor.add(const Duration(days: 1))
    ) {
      final summary = buildTimelineDaySummary(
        day: cursor,
        events: entries,
        todos: const [],
        floatingTodoPolicy: TimelineFloatingTodoPolicy.exclude,
        rules: rules,
      );
      for (final event in summary.events) {
        add(event);
      }
    }
    return result.values.toList();
  }

  void _rescheduleEvent(DiaryEntry entry, DateTime startAt) {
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
    final isProjection =
        rule != null &&
        rule.isActive &&
        rule.scheduleType != 'once' &&
        rule.scheduleType != 'custom';
    if (isProjection) {
      final originalDate =
          RecurrenceService.originalDateForOccurrence(rule, entry.sortTime) ??
          entry.sortTime;
      RecurrenceOverride? previous;
      for (final item in rule.overrides) {
        if (isSameDay(item.originalDate, originalDate)) {
          previous = item;
          break;
        }
      }
      ref
          .read(reminderRuleProvider.notifier)
          .updateOccurrence(
            rule.id,
            originalDate,
            newTime: startAt,
            newDurationMinutes: entry.durationMinutes,
            clearNewDurationMinutes: entry.durationMinutes == null,
          );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('重复实例已调整'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              if (previous == null) {
                ref
                    .read(reminderRuleProvider.notifier)
                    .removeOverride(rule.id, originalDate);
              } else {
                ref
                    .read(reminderRuleProvider.notifier)
                    .upsertOverride(rule.id, previous);
              }
            },
          ),
        ),
      );
    } else {
      final previousStart = entry.eventTime;
      ref
          .read(allEntriesProvider.notifier)
          .rescheduleEvent(
            entry.id,
            startAt,
            durationMinutes: entry.durationMinutes,
          );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('事件已调整'),
          action: previousStart == null
              ? null
              : SnackBarAction(
                  label: '撤销',
                  onPressed: () => ref
                      .read(allEntriesProvider.notifier)
                      .rescheduleEvent(
                        entry.id,
                        previousStart,
                        durationMinutes: entry.durationMinutes,
                      ),
                ),
        ),
      );
    }
  }
}
