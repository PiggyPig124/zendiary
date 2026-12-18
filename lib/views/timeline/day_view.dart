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
import '../../services/today_list_service.dart';
import '../../services/event_overlap_service.dart';
import 'timeline_data.dart';
import 'timeline_shared.dart';

class DayView extends ConsumerWidget {
  final DateTime day;
  final void Function(DiaryEntry entry, DateTime startAt)? onReschedule;
  final ValueChanged<UnifiedItem>? onItemTap;

  const DayView({
    super.key,
    required this.day,
    this.onReschedule,
    this.onItemTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final events = ref.watch(timelineEntriesProvider);
    final todos = ref.watch(todoListProvider);
    final rules = ref.watch(reminderRuleProvider);
    final now = ref.watch(currentTimeProvider);
    final baseSummary = buildTimelineDaySummary(
      day: day,
      events: events,
      todos: todos,
      // Historical overdue work belongs on Today. A future (or historical)
      // day should stay focused on that day's own deadlines.
      includeOverdueDeadlines: isSameDay(day, now),
      // Floating tasks are managed from Plan's unscheduled strip. Including
      // them here would repeat the same task on every day in the calendar.
      floatingTodoPolicy: TimelineFloatingTodoPolicy.exclude,
      rules: rules,
    );
    final timelineSummary = mergeTimelineCrossDayEvents(
      baseSummary,
      events: events,
      rules: rules,
    );
    final summary = isSameDay(day, now)
        ? _mergeTodayActionables(
            timelineSummary,
            TodayListService.build(
              todos: todos,
              rules: rules,
              now: now,
            ).actionable,
          )
        : timelineSummary;

    if (summary.totalCount == 0 && summary.completedCount == 0) {
      return _EmptyDay(day: day);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        ZenTheme.pagePaddingHorizontal,
        ZenTheme.pagePaddingVertical,
        ZenTheme.pagePaddingHorizontal,
        ZenTheme.listBottomPadding,
      ),
      children: [
        _DaySummaryHeader(summary: summary),
        const SizedBox(height: ZenTheme.sectionGap),
        DayTimelineSection(
          day: day,
          events: summary.events,
          now: now,
          onEdit: (entry) => _showEditDialog(context, ref, entry),
          onReschedule: onReschedule,
          onItemTap: onItemTap,
        ),
        const SizedBox(height: ZenTheme.sectionGap),
        _TodoSection(
          day: day,
          deadlineTodos: summary.deadlineTodos,
          actionTodos: summary.actionTodos,
          onItemTap: onItemTap,
        ),
      ],
    );
  }

  void _showEditDialog(BuildContext context, WidgetRef ref, DiaryEntry event) {
    final rule = ref
        .read(reminderRuleProvider.notifier)
        .ruleForTarget('event', event.id);
    final isRecurring =
        rule != null &&
        rule.isActive &&
        rule.scheduleType != 'once' &&
        rule.scheduleType != 'custom';
    showDialog<TimelineEventFormData>(
      context: context,
      builder: (_) => TimelineEventDialog(
        initialContent: event.content,
        initialTime: event.sortTime,
        initialDurationMinutes: event.durationMinutes,
        initialLocation: event.location ?? '',
        initialReminder: ReminderFormData.fromRule(rule),
        reminderEditable: !isRecurring,
        isEdit: true,
      ),
    ).then((data) {
      if (data == null || !context.mounted) return;
      if (isRecurring) {
        // Editing a repeating row edits this occurrence only. The source
        // event and future classes keep the rule's original schedule.
        final originalDate =
            RecurrenceService.originalDateForOccurrence(rule, event.sortTime) ??
            event.sortTime;
        RecurrenceOverride? previous;
        for (final override in rule.overrides) {
          if (RecurrenceService.isSameDate(
            override.originalDate,
            originalDate,
          )) {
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
            duration: Duration(seconds: 2),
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
        return;
      }
      final updatedEntry = event.copyWith(
        content: data.content,
        category: 'event',
        eventTime: data.eventTime,
        durationMinutes: data.durationMinutes,
        clearDurationMinutes: data.durationMinutes == null,
        location: data.location,
        clearLocation: data.location.isEmpty,
      );
      final previousEntry = event;
      final previousRule = rule;
      ref.read(allEntriesProvider.notifier).editEntryFull(updatedEntry);
      syncEventReminderRule(ref, updatedEntry, data.reminder);
      final updatedRule = ref
          .read(reminderRuleProvider)
          .cast<ReminderRule?>()
          .firstWhere(
            (value) =>
                value?.targetType == 'event' && value?.targetId == event.id,
            orElse: () => null,
          );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '事件已调整到 ${DateFormat('M月d日 HH:mm').format(updatedEntry.sortTime)}',
          ),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              ref
                  .read(allEntriesProvider.notifier)
                  .editEntryFull(previousEntry);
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
    });
  }
}

TimelineDaySummary _mergeTodayActionables(
  TimelineDaySummary summary,
  Iterable<TodoTask> todayActionables,
) {
  final existingIds = {
    ...summary.deadlineTodos.map((todo) => todo.id),
    ...summary.actionTodos.map((todo) => todo.id),
  };
  final additions = todayActionables
      .where((todo) => existingIds.add(todo.id))
      .toList();
  if (additions.isEmpty) return summary;
  final actionTodos = [...summary.actionTodos, ...additions]
    ..sort(TodayListService.compare);
  return TimelineDaySummary(
    day: summary.day,
    events: summary.events,
    deadlineTodos: summary.deadlineTodos,
    actionTodos: actionTodos,
    completedTodos: summary.completedTodos,
    items: [
      ...summary.items,
      ...additions.map(
        (todo) => TimelineDayItem(
          type: TimelineDayItemType.todo,
          id: todo.id,
          title: todo.title,
          time: todo.scheduledAt ?? todo.deadline,
          meta: todo.scheduledAt == null ? 'today' : 'scheduled',
        ),
      ),
    ],
  );
}

// ── 日摘要头部 ──

class _DaySummaryHeader extends StatelessWidget {
  final TimelineDaySummary summary;

  const _DaySummaryHeader({required this.summary});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final title = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              DateFormat('M月d日 EEEE', 'zh_CN').format(summary.day),
              style: ZenTheme.dateDisplay,
            ),
            const SizedBox(height: ZenTheme.spaceXs),
            Text('${summary.totalCount} 项安排', style: ZenTheme.labelMedium),
          ],
        );
        final chips = Wrap(
          spacing: ZenTheme.spaceSm,
          runSpacing: ZenTheme.spaceSm,
          alignment: WrapAlignment.end,
          children: [
            _CountChip(label: '${summary.eventCount} 个固定事件'),
            _CountChip(label: '${summary.deadlineCount} 个截止'),
            _CountChip(label: '${summary.todoCount} 个可做'),
            if (summary.completedCount > 0)
              _CountChip(
                label: '${summary.completedCount} 个已完成',
                textColor: ZenTheme.textMuted,
              ),
          ],
        );
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: ZenTheme.spaceXs),
          child: constraints.maxWidth < 760
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [title, const SizedBox(height: 8), chips],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: title),
                    const SizedBox(width: ZenTheme.spaceLg),
                    Flexible(
                      child: Align(alignment: Alignment.topRight, child: chips),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

// ── 固定时间 section ──

class DayTimelineSection extends StatelessWidget {
  final DateTime day;
  final List<DiaryEntry> events;
  final DateTime? now;
  final ValueChanged<DiaryEntry> onEdit;
  final void Function(DiaryEntry entry, DateTime startAt)? onReschedule;
  final ValueChanged<UnifiedItem>? onItemTap;

  const DayTimelineSection({
    super.key,
    required this.day,
    required this.events,
    this.now,
    required this.onEdit,
    this.onReschedule,
    this.onItemTap,
  });

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: '时间线',
      child: _FixedTimeRail(
        day: day,
        events: events,
        now: now,
        onEdit: onEdit,
        onReschedule: onReschedule,
        onItemTap: onItemTap,
      ),
    );
  }
}

// ── 固定时间轴 ──

class TimelineRailLayout {
  static const int startHour = 0;
  static const int endHour = 24;
  static const int totalMinutes = (endHour - startHour) * 60;
  static const double emptyHeight = 96;
  static const double minHeight = 180;
  static const double eventHeight = 34;
  static const double minContentGap = 42;
  static const double heightPerEvent = 80;

  final double height;
  final Map<int, double> _contentTops;

  const TimelineRailLayout._({
    required this.height,
    required this._contentTops,
  });

  factory TimelineRailLayout.compute(List<DateTime> times) {
    if (times.isEmpty) {
      return const TimelineRailLayout._(height: emptyHeight, contentTops: {});
    }

    final height = (times.length * heightPerEvent).clamp(
      minHeight,
      double.infinity,
    );
    final sortedTimes = [...times]..sort();
    final contentTops = <int, double>{};
    var lastTop = double.negativeInfinity;

    for (final time in sortedTimes) {
      final anchor = _anchorTopFor(time, height);
      var contentTop = anchor - eventHeight / 2;
      if (contentTop < lastTop + minContentGap) {
        contentTop = lastTop + minContentGap;
      }
      contentTop = contentTop.clamp(0, double.infinity);
      contentTops[time.microsecondsSinceEpoch] = contentTop;
      lastTop = contentTop;
    }

    return TimelineRailLayout._(height: height, contentTops: contentTops);
  }

  double anchorTop(DateTime time) => _anchorTopFor(time, height);

  double contentTop(DateTime time) {
    return _contentTops[time.microsecondsSinceEpoch] ??
        (anchorTop(time) - eventHeight / 2).clamp(0, double.infinity);
  }

  static double _anchorTopFor(DateTime time, double height) {
    final minutes = ((time.hour - startHour) * 60 + time.minute).clamp(
      0,
      totalMinutes,
    );
    return minutes / totalMinutes * height;
  }
}

class _FixedTimeRail extends StatelessWidget {
  final DateTime day;
  final List<DiaryEntry> events;
  final DateTime? now;
  final ValueChanged<DiaryEntry> onEdit;
  final void Function(DiaryEntry entry, DateTime startAt)? onReschedule;
  final ValueChanged<UnifiedItem>? onItemTap;

  const _FixedTimeRail({
    required this.day,
    required this.events,
    this.now,
    required this.onEdit,
    this.onReschedule,
    this.onItemTap,
  });

  @override
  Widget build(BuildContext context) {
    final sortedEvents = [...events]
      ..sort((left, right) => left.sortTime.compareTo(right.sortTime));
    if (sortedEvents.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: _EmptyLine(text: '这一天没有固定时间事件'),
      );
    }

    final currentTime = now ?? DateTime.now();
    final showNow = isSameDay(day, currentTime);
    final groups = groupOverlappingEvents(sortedEvents);
    return _AlignedEventLanes(
      day: day,
      entries: sortedEvents,
      now: showNow ? currentTime : null,
      overlapGroups: [
        for (final group in groups)
          if (group.length > 1) group,
      ],
      onEdit: onEdit,
      onReschedule: onReschedule,
      onItemTap: onItemTap,
    );
  }
}

/// Shared vertical coordinates stay fixed when lanes scroll sideways.
class _AlignedEventLanes extends StatefulWidget {
  final DateTime day;
  final List<DiaryEntry> entries;
  final DateTime? now;
  final List<List<DiaryEntry>> overlapGroups;
  final ValueChanged<DiaryEntry> onEdit;
  final void Function(DiaryEntry entry, DateTime startAt)? onReschedule;
  final ValueChanged<UnifiedItem>? onItemTap;
  const _AlignedEventLanes({
    required this.day,
    required this.entries,
    this.now,
    this.overlapGroups = const [],
    required this.onEdit,
    this.onReschedule,
    this.onItemTap,
  });
  @override
  State<_AlignedEventLanes> createState() => _AlignedEventLanesState();
}

class _AlignedEventLanesState extends State<_AlignedEventLanes> {
  final _scroll = ScrollController();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = buildEventLaneLayout(
      widget.entries,
      // Keep a short entry easy to scan while reserving enough room for the
      // time range, title, location and a larger text scale. The interval
      // marker below follows the real duration; cards stay compact instead of
      // becoming large duration backgrounds.
      // The interval marker is also the shared vertical budget for the card.
      // At a narrow width the time range, title and location wrap at the same
      // time, so a font-only estimate can clip the last line. Keep the card
      // compact while reserving a little extra room for that real wrapping.
      minEventHeight: MediaQuery.textScalerOf(context).scale(150) + 20,
    );
    const gutter = 64.0;
    const gap = 16.0;
    const topInset = 28.0;
    final nowLabelGap = MediaQuery.textScalerOf(context).scale(12) * 1.25;
    final bottomInset = (MediaQuery.textScalerOf(context).scale(1) * 30)
        .clamp(30.0, 48.0)
        .toDouble();
    final nowTop = widget.now == null
        ? null
        : layout
              .topForTime(widget.now!)
              .clamp(-topInset + 1, double.infinity)
              .toDouble();
    final contentHeight = nowTop == null || nowTop <= layout.totalHeight
        ? layout.totalHeight
        : nowTop + 12;
    final height = contentHeight + topInset + bottomInset;
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = (constraints.maxWidth - gutter)
            .clamp(1.0, double.infinity)
            .toDouble();
        final laneWidth =
            ((available - gap * (layout.laneCount - 1)) / layout.laneCount)
                .clamp(layout.laneCount == 1 ? 1.0 : 280.0, 400.0)
                .toDouble();
        final width =
            laneWidth * layout.laneCount + gap * (layout.laneCount - 1);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: gutter,
              height: height,
              child: Stack(
                children: [
                  for (final tick in layout.ticks)
                    if (nowTop == null ||
                        (tick.top - nowTop).abs() >= nowLabelGap)
                      Positioned(
                        top: tick.top + topInset - 8,
                        left: 0,
                        right: 10,
                        child: Text(
                          _timelineRailPointLabel(tick.time, widget.day),
                          textAlign: TextAlign.right,
                          style: ZenTheme.labelSmall.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  if (nowTop != null)
                    Positioned(
                      top: (nowTop + topInset - 8)
                          .clamp(0.0, double.infinity)
                          .toDouble(),
                      left: 0,
                      right: 10,
                      child: Text(
                        DateFormat('HH:mm').format(widget.now!),
                        textAlign: TextAlign.right,
                        style: ZenTheme.textStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: ZenTheme.statusToday,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Scrollbar(
                controller: _scroll,
                thumbVisibility: width > available,
                child: SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: Stack(
                      children: [
                        if (nowTop != null)
                          Positioned(
                            top: nowTop + topInset - 0.5,
                            left: 0,
                            right: 0,
                            child: IgnorePointer(child: _TimelineNowLine()),
                          ),
                        for (final placement in layout.entries)
                          Positioned(
                            top: placement.top + topInset,
                            left: placement.lane * (laneWidth + gap) + 6,
                            width: (laneWidth - 6)
                                .clamp(1.0, double.infinity)
                                .toDouble(),
                            child: Stack(
                              key: ValueKey(
                                'aligned-event-${placement.entry.id}',
                              ),
                              children: [
                                _TimelineIntervalMarker(
                                  height: placement.height,
                                  hasEnd: placement.entry.endTime != null,
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(left: 10),
                                  child: Align(
                                    alignment: Alignment.topCenter,
                                    child: _TimelineEventRow(
                                      key: ValueKey(
                                        'compact-event-${placement.entry.id}',
                                      ),
                                      day: widget.day,
                                      entry: placement.entry,
                                      showTime: true,
                                      onEdit: () =>
                                          widget.onEdit(placement.entry),
                                      onReschedule: widget.onReschedule,
                                      onTap: widget.onItemTap == null
                                          ? null
                                          : () => widget.onItemTap!(
                                              unifiedEventItem(placement.entry),
                                            ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        for (final group in widget.overlapGroups)
                          Positioned(
                            top:
                                (layout.topForTime(group.first.sortTime) +
                                        topInset -
                                        22)
                                    .clamp(0.0, double.infinity)
                                    .toDouble(),
                            left: 6,
                            child: IgnorePointer(
                              child: _OverlapGroupLabel(count: group.length),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _OverlapGroupLabel extends StatelessWidget {
  final int count;

  const _OverlapGroupLabel({required this.count});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text('同时段 · $count 项', style: ZenTheme.labelMedium),
    );
  }
}

/// A compact duration guide for an overlapped event. A punctual event gets a
/// start cap only, so the marker never suggests an end time that was not
/// stored with the event.
class _TimelineIntervalMarker extends StatelessWidget {
  final double height;
  final bool hasEnd;

  const _TimelineIntervalMarker({required this.height, required this.hasEnd});

  @override
  Widget build(BuildContext context) {
    final markerHeight = height.clamp(2.0, double.infinity).toDouble();
    final color = ZenTheme.accentMatcha.withValues(alpha: 0.62);
    if (!hasEnd) {
      return SizedBox(
        height: markerHeight,
        child: Align(
          alignment: Alignment.topLeft,
          child: Container(
            width: 10,
            height: 3,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(1.5),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: markerHeight,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 2,
            bottom: 2,
            width: 2,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            width: 10,
            height: 3,
            child: ColoredBox(color: color),
          ),
          Positioned(
            left: 0,
            bottom: 0,
            width: 10,
            height: 3,
            child: ColoredBox(color: color),
          ),
        ],
      ),
    );
  }
}

class _TimelineNowLine extends StatelessWidget {
  const _TimelineNowLine();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: const BoxDecoration(
            color: ZenTheme.statusToday,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Container(
            height: 1,
            color: ZenTheme.statusToday.withValues(alpha: 0.55),
          ),
        ),
      ],
    );
  }
}

// ── 时间线事件行 ──

class _TimelineEventTimeLabel extends StatelessWidget {
  final DateTime day;
  final DiaryEntry entry;

  const _TimelineEventTimeLabel({required this.day, required this.entry});

  @override
  Widget build(BuildContext context) {
    final duration = _timelineDurationLabel(entry.durationMinutes);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 2,
        children: [
          Text(
            timelineIntervalLabel(entry.sortTime, entry.endTime, day: day),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: ZenTheme.labelSmall.copyWith(
              color: ZenTheme.interactiveBrown,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (duration != null)
            Text(
              duration,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: ZenTheme.labelSmall.copyWith(
                color: ZenTheme.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }
}

String? _timelineDurationLabel(int? minutes) {
  if (minutes == null || minutes <= 0) return null;
  final hours = minutes ~/ 60;
  final remainder = minutes % 60;
  if (hours == 0) return '持续 $minutes分钟';
  if (remainder == 0) return '持续 $hours小时';
  return '持续 $hours小时$remainder分钟';
}

String _timelinePointLabel(DateTime time, DateTime day) {
  return timelineIntervalLabel(time, null, day: day).split(' · ').first;
}

String _timelineRailPointLabel(DateTime time, DateTime day) {
  final label = _timelinePointLabel(time, day);
  final separator = label.indexOf(' ');
  return separator < 0
      ? label
      : '${label.substring(0, separator)}\n${label.substring(separator + 1)}';
}

class _TimelineEventRow extends ConsumerStatefulWidget {
  final DateTime day;
  final DiaryEntry entry;
  final bool showTime;
  final VoidCallback onEdit;
  final void Function(DiaryEntry entry, DateTime startAt)? onReschedule;
  final VoidCallback? onTap;

  const _TimelineEventRow({
    super.key,
    required this.day,
    this.showTime = true,
    required this.entry,
    required this.onEdit,
    this.onReschedule,
    this.onTap,
  });

  @override
  ConsumerState<_TimelineEventRow> createState() => _TimelineEventRowState();
}

class _TimelineEventRowState extends ConsumerState<_TimelineEventRow> {
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final completed = widget.entry.isCompleted;
    final cardColor = completed
        ? Color.alphaBlend(
            ZenTheme.backgroundWarm.withValues(alpha: 0.45),
            ZenTheme.backgroundCard,
          )
        : ZenTheme.backgroundCard;

    // 判断是否为重复事件的投影实例（非锚点日）
    bool isProjectedInstance() {
      final rule = ref
          .read(reminderRuleProvider.notifier)
          .ruleForTarget('event', widget.entry.id);
      if (rule?.isActive != true ||
          rule!.scheduleType == 'once' ||
          rule.scheduleType == 'custom') {
        return false;
      }
      final anchorDay = DateTime(
        (rule.anchorTime ?? widget.entry.sortTime).year,
        (rule.anchorTime ?? widget.entry.sortTime).month,
        (rule.anchorTime ?? widget.entry.sortTime).day,
      );
      final today = DateTime(
        widget.entry.sortTime.year,
        widget.entry.sortTime.month,
        widget.entry.sortTime.day,
      );
      return !isSameDay(today, anchorDay);
    }

    final isProjected = isProjectedInstance();

    final content = MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Material(
        color: ZenTheme.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(ZenTheme.radiusSm),
          focusColor: ZenTheme.accentMatcha.withValues(alpha: 0.08),
          hoverColor: ZenTheme.backgroundMuted,
          onFocusChange: (focused) => setState(() => _isFocused = focused),
          onTap: widget.onTap,
          onDoubleTap: widget.onEdit,
          child: Container(
            constraints: const BoxConstraints(minHeight: 34),
            padding: const EdgeInsets.fromLTRB(4, 3, 4, 3),
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(ZenTheme.radiusSm),
              border: Border.all(
                color: _isFocused
                    ? ZenTheme.accentMatcha
                    : ZenTheme.borderSubtle,
                width: _isFocused ? 1.5 : 1,
              ),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: Checkbox(
                      value: completed,
                      onChanged: (value) => _toggleCompleted(value ?? false),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      activeColor: ZenTheme.accentMatcha,
                      checkColor: ZenTheme.contentOnAccent,
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(ZenTheme.radiusXs),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: ZenTheme.spaceSm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.showTime)
                        _TimelineEventTimeLabel(
                          day: widget.day,
                          entry: widget.entry,
                        ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (isProjected) ...[
                            const Tooltip(
                              message: '重复实例（完成仅影响当天）',
                              child: Icon(
                                Icons.repeat,
                                size: 13,
                                color: ZenTheme.textMuted,
                              ),
                            ),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text.rich(
                              timelineTitleSpan(
                                eventDisplayTitle(widget.entry),
                                ZenTheme.textStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: completed
                                      ? ZenTheme.textCompleted
                                      : ZenTheme.textHeading,
                                  decoration: completed
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      if (widget.entry.location?.trim().isNotEmpty == true)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.place_outlined,
                                size: 12,
                                color: ZenTheme.textMuted,
                              ),
                              const SizedBox(width: 3),
                              Expanded(
                                child: Text(
                                  widget.entry.location!.trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: ZenTheme.labelSmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                if (MediaQuery.sizeOf(context).width >= 560)
                  AnimatedOpacity(
                    opacity: _isHovered ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 150),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _actionButton(
                          icon: Icons.edit_outlined,
                          tooltip: '编辑',
                          color: ZenTheme.textMuted,
                          onPressed: widget.onEdit,
                        ),
                        _actionButton(
                          icon: Icons.close,
                          tooltip: '删除',
                          color: ZenTheme.textCompleted,
                          onPressed: () => _confirmDelete(context),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (widget.onReschedule == null) return content;
    return LongPressDraggable<DiaryEntry>(
      data: widget.entry,
      feedback: Material(
        color: ZenTheme.transparent,
        child: SizedBox(width: 280, child: content),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: content),
      child: content,
    );
  }

  void _toggleCompleted(bool completed) {
    // 检查是否是重复事件的投影实例
    final rule = ref
        .read(reminderRuleProvider.notifier)
        .ruleForTarget('event', widget.entry.id);

    final isRecurring =
        rule != null &&
        rule.isActive &&
        rule.scheduleType != 'once' &&
        rule.scheduleType != 'custom';

    if (isRecurring) {
      final occurrenceDay = DateTime(
        widget.entry.sortTime.year,
        widget.entry.sortTime.month,
        widget.entry.sortTime.day,
      );
      final anchor = rule.anchorTime ?? widget.entry.sortTime;
      final anchorDay = DateTime(anchor.year, anchor.month, anchor.day);

      // Every recurring occurrence, including the anchor day, keeps its
      // completion state in the override. This preserves an edited time or
      // title when the user later unchecks the same occurrence.
      final originalDate =
          RecurrenceService.originalDateForOccurrence(
            rule,
            widget.entry.sortTime,
          ) ??
          (isSameDay(occurrenceDay, anchorDay)
              ? anchorDay
              : lastProjectionDay(rule, occurrenceDay, anchor));
      if (originalDate != null) {
        RecurrenceOverride? previous;
        for (final value in rule.overrides) {
          if (isSameDay(value.originalDate, originalDate)) {
            previous = value;
            break;
          }
        }
        final notifier = ref.read(reminderRuleProvider.notifier);
        if (completed) {
          final override =
              previous?.copyWith(
                isCompleted: true,
                completedAt: DateTime.now(),
              ) ??
              RecurrenceOverride(
                originalDate: originalDate,
                isCompleted: true,
                completedAt: DateTime.now(),
              );
          notifier.upsertOverride(rule.id, override);
        } else if (previous == null) {
          // Legacy anchor rows may have stored completion on the source
          // event before occurrence overrides were introduced.
          if (isSameDay(occurrenceDay, anchorDay)) {
            ref
                .read(allEntriesProvider.notifier)
                .editEntryFull(widget.entry.copyWith(isCompleted: false));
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
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(completed ? '已标记当天实例为完成' : '已恢复当天实例'),
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return; // recurring rows are represented by overrides, not source edits
    }

    // 非重复事件 或 锚点日重复事件：正常更新原始条目
    final updated = widget.entry.copyWith(isCompleted: completed);
    ref.read(allEntriesProvider.notifier).editEntryFull(updated);

    if (completed && !isRecurring) {
      // 非重复事件完成时归档规则（现有逻辑）
      ref
          .read(reminderRuleProvider.notifier)
          .archiveActiveRulesForCompletion('event', widget.entry.id);
    } else if (!completed && !isRecurring) {
      ref
          .read(reminderRuleProvider.notifier)
          .restoreCompletedRulesForTarget('event', widget.entry.id);
    }
  }

  Widget _actionButton({
    required IconData icon,
    required String tooltip,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      icon: Icon(icon, size: 16),
      tooltip: tooltip,
      onPressed: onPressed,
      splashRadius: 14,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      color: color,
    );
  }

  void _confirmDelete(BuildContext context) {
    final content = widget.entry.aiSummary ?? widget.entry.content;
    final rule = ref
        .read(reminderRuleProvider.notifier)
        .ruleForTarget('event', widget.entry.id);
    final isRecurring =
        rule != null &&
        rule.isActive &&
        rule.scheduleType != 'once' &&
        rule.scheduleType != 'custom';

    // A projected row represents one class/session, not the source event.
    // Make the safe action explicit so a student cannot accidentally erase
    // an entire semester of recurring classes while trying to cancel today.
    if (isRecurring) {
      final originalDate =
          RecurrenceService.originalDateForOccurrence(
            rule,
            widget.entry.sortTime,
          ) ??
          DateTime(
            widget.entry.sortTime.year,
            widget.entry.sortTime.month,
            widget.entry.sortTime.day,
          );
      showDialog<String>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('处理重复事件'),
          content: Text('“$content”是重复安排。只处理这一次，还是删除整条安排？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'skip'),
              child: const Text('跳过本次'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'delete'),
              child: const Text(
                '删除整条',
                style: TextStyle(color: ZenTheme.statusError),
              ),
            ),
          ],
        ),
      ).then((choice) {
        if (choice == null || !context.mounted) return;
        final notifier = ref.read(reminderRuleProvider.notifier);
        if (choice == 'skip') {
          notifier.addSkipDate(rule.id, originalDate);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('已跳过本次重复事件'),
              action: SnackBarAction(
                label: '撤销',
                onPressed: () => notifier.removeSkipDate(rule.id, originalDate),
              ),
            ),
          );
          return;
        }
        notifier.archiveRulesForTarget('event', widget.entry.id);
        ref.read(allEntriesProvider.notifier).deleteEntry(widget.entry.id);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('重复事件已删除'),
            duration: Duration(seconds: 2),
          ),
        );
      });
      return;
    }

    showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('删除事件'),
        content: Text('确定要删除"$content"吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              '删除',
              style: TextStyle(color: ZenTheme.statusError),
            ),
          ),
        ],
      ),
    ).then((confirmed) {
      if (confirmed != true || !context.mounted) return;
      ref
          .read(reminderRuleProvider.notifier)
          .archiveRulesForTarget('event', widget.entry.id);
      ref.read(allEntriesProvider.notifier).deleteEntry(widget.entry.id);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('事件已删除'), duration: Duration(seconds: 2)),
      );
    });
  }
}

// ── 待办 section ──

class _TodoSection extends StatefulWidget {
  final DateTime day;
  final List<TodoTask> deadlineTodos;
  final List<TodoTask> actionTodos;
  final ValueChanged<UnifiedItem>? onItemTap;

  const _TodoSection({
    required this.day,
    required this.deadlineTodos,
    required this.actionTodos,
    this.onItemTap,
  });

  @override
  State<_TodoSection> createState() => _TodoSectionState();
}

class _TodoSectionState extends State<_TodoSection> {
  bool _showCompleted = false;

  @override
  Widget build(BuildContext context) {
    // 已完成待办已经在两个列表中，按状态分组时不要重复添加。
    final todos = [...widget.deadlineTodos, ...widget.actionTodos];
    final activeTodos = todos.where((todo) => !todo.isCompleted).toList();
    final completedTodos = todos.where((todo) => todo.isCompleted).toList();
    final deadlineIds = widget.deadlineTodos.map((t) => t.id).toSet();

    Widget row(TodoTask todo) => _TodoRow(
      key: ValueKey('todo_${todo.id}'),
      day: widget.day,
      todo: todo,
      isDeadline: deadlineIds.contains(todo.id),
      onTap: widget.onItemTap == null
          ? null
          : () => widget.onItemTap!(unifiedTodoItem(todo, DateTime.now())),
    );

    return _SectionCard(
      title: '截止与待办',
      child: todos.isEmpty
          ? const _EmptyLine(text: '这一天没有需要推进的待办')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (activeTodos.isEmpty)
                  const _EmptyLine(text: '待处理事项已完成')
                else
                  for (final todo in activeTodos) row(todo),
                if (completedTodos.isNotEmpty) ...[
                  if (activeTodos.isNotEmpty)
                    const SizedBox(height: ZenTheme.spaceSm),
                  TextButton.icon(
                    onPressed: () =>
                        setState(() => _showCompleted = !_showCompleted),
                    icon: Icon(
                      _showCompleted ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                    ),
                    label: Text('已完成 ${completedTodos.length} 项'),
                  ),
                  if (_showCompleted)
                    for (final todo in completedTodos) row(todo),
                ],
              ],
            ),
    );
  }
}

// ── 待办行 ──
// 编辑/删除使用 showDialog，但 provider 修改通过 Future.microtask 延迟，
// 避免 dialog route 退出期间修改被父级 watch 的 todoListProvider 触发
// _dependent.isempty 断言

class _TodoRow extends ConsumerStatefulWidget {
  final DateTime day;
  final TodoTask todo;
  final bool isDeadline;
  final VoidCallback? onTap;

  const _TodoRow({
    super.key,
    required this.day,
    required this.todo,
    required this.isDeadline,
    this.onTap,
  });

  @override
  ConsumerState<_TodoRow> createState() => _TodoRowState();
}

class _TodoRowState extends ConsumerState<_TodoRow> {
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final completed = widget.todo.isCompleted;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Material(
        color: ZenTheme.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(ZenTheme.radiusSm),
          focusColor: ZenTheme.accentMatcha.withValues(alpha: 0.08),
          hoverColor: ZenTheme.backgroundMuted,
          onFocusChange: (focused) => setState(() => _isFocused = focused),
          onTap: widget.onTap,
          onDoubleTap: completed ? null : () => _showEditDialog(context),
          child: Container(
            constraints: const BoxConstraints(minHeight: 34),
            padding: const EdgeInsets.fromLTRB(4, 3, 4, 3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(ZenTheme.radiusSm),
              border: _isFocused
                  ? Border.all(color: ZenTheme.accentMatcha, width: 1.5)
                  : null,
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: Checkbox(
                      value: completed,
                      onChanged: (_) => ref
                          .read(todoListProvider.notifier)
                          .toggleTodo(widget.todo.id),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      activeColor: ZenTheme.accentMatcha,
                      checkColor: ZenTheme.contentOnAccent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(ZenTheme.radiusXs),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        style: ZenTheme.textStyle(
                          fontSize: 14,
                          color: completed
                              ? ZenTheme.textCompleted
                              : ZenTheme.textBody,
                          decoration: completed
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                        child: Text(
                          widget.todo.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (!completed &&
                          (widget.isDeadline ||
                              widget.todo.taskKind == TaskKind.timed ||
                              widget.todo.scheduledAt != null)) ...[
                        const SizedBox(height: 3),
                        Wrap(
                          spacing: 4,
                          runSpacing: 3,
                          children: [
                            if (widget.todo.scheduledAt != null)
                              _buildScheduleChip(),
                            if (!widget.isDeadline &&
                                widget.todo.taskKind == TaskKind.timed)
                              _buildAvailabilityChip(),
                            if (widget.isDeadline) _buildDeadlineChip(),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                AnimatedOpacity(
                  opacity: _isHovered ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 150),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.todo.priority.isNotEmpty)
                        _InfoChip(label: '优先级 ${widget.todo.priority}'),
                      ...widget.todo.tags.map(
                        (tag) => _InfoChip(
                          label: tag,
                          color: ZenTheme.surfaceWarm,
                          textColor: ZenTheme.interactiveBrown,
                        ),
                      ),
                      _actionButton(
                        icon: Icons.edit_outlined,
                        tooltip: '编辑',
                        color: ZenTheme.textMuted,
                        onPressed: () => _showEditDialog(context),
                      ),
                      _actionButton(
                        icon: Icons.close,
                        tooltip: '删除',
                        color: ZenTheme.textCompleted,
                        onPressed: () => _confirmDelete(context),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildScheduleChip() {
    final scheduledAt = widget.todo.scheduledAt!;
    final missed = shouldSurfaceMissedScheduledTodo(
      widget.todo,
      DateTime.now(),
    );
    final deadlineWarning = todoScheduleDeadlineWarning(widget.todo);
    final scheduleText = '计划 ${DateFormat('HH:mm').format(scheduledAt)}';
    return _InfoChip(
      label: missed
          ? '错过计划 · 原定 ${DateFormat('M月d日 HH:mm').format(scheduledAt)}'
          : deadlineWarning == null
          ? scheduleText
          : '$scheduleText · 来不及',
      color: missed || deadlineWarning != null
          ? ZenTheme.statusOverdueBg
          : ZenTheme.backgroundMuted,
      textColor: missed || deadlineWarning != null
          ? ZenTheme.statusOverdue
          : ZenTheme.textMuted,
    );
  }

  Widget _buildDeadlineChip() {
    final rules = ref.watch(reminderRuleProvider);
    if (isRoutineTodo(widget.todo.id, rules)) {
      return _InfoChip(
        label: '例行',
        color: ZenTheme.surfaceWarm,
        textColor: ZenTheme.textMuted,
      );
    }
    if (widget.todo.deadline != null) {
      final diff = _daysUntil(widget.todo.deadline!);
      final labelText = switch (diff) {
        < 0 => '已过期',
        0 => '今天截止',
        1 => '明天截止',
        _ => '还剩 $diff 天',
      };
      return _InfoChip(
        label: labelText,
        color: _deadlineBgColor(diff),
        textColor: _deadlineTextColor(diff),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildAvailabilityChip() {
    final opensAt = widget.todo.opensAt;
    final deadline = widget.todo.deadline;
    if (opensAt != null && isSameDay(opensAt, widget.day)) {
      return _InfoChip(
        label: '${DateFormat('HH:mm').format(opensAt)} 开放',
        color: ZenTheme.backgroundMuted,
        textColor: ZenTheme.textMuted,
      );
    }
    if (deadline != null) {
      return _InfoChip(
        label: '开放中 · ${DateFormat('M月d日 HH:mm').format(deadline)} 截止',
        color: ZenTheme.backgroundMuted,
        textColor: ZenTheme.textMuted,
      );
    }
    return const _InfoChip(label: '开放中');
  }

  int _daysUntil(DateTime deadline) {
    final today = DateTime(widget.day.year, widget.day.month, widget.day.day);
    final target = DateTime(deadline.year, deadline.month, deadline.day);
    return target.difference(today).inDays;
  }

  Color _deadlineBgColor(int diff) {
    if (diff < 0) return ZenTheme.statusOverdueBg;
    if (diff == 0) return ZenTheme.statusTodayBg;
    if (diff <= 3) return ZenTheme.statusUpcomingBg;
    return ZenTheme.backgroundWarm;
  }

  Color _deadlineTextColor(int diff) {
    if (diff < 0) return ZenTheme.statusOverdue;
    if (diff == 0) return ZenTheme.statusToday;
    if (diff <= 3) return ZenTheme.statusUpcoming;
    return ZenTheme.interactiveBrown;
  }

  // ── hover 操作按钮 ──

  Widget _actionButton({
    required IconData icon,
    required String tooltip,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      icon: Icon(icon, size: 16),
      tooltip: tooltip,
      onPressed: onPressed,
      splashRadius: 14,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      color: color,
    );
  }

  // ── 编辑对话框 ──
  // 在 Navigator.pop 之前修改 provider，避免 dialog route 退出期间
  // 触发 Riverpod _dependent 断言

  void _showEditDialog(BuildContext ctx) {
    final controller = TextEditingController(text: widget.todo.title);
    void saveAndPop() {
      final newTitle = controller.text.trim();
      if (newTitle.isNotEmpty && newTitle != widget.todo.title) {
        ref.read(todoListProvider.notifier).editTitle(widget.todo.id, newTitle);
      }
      Navigator.pop(ctx);
    }

    showDialog<void>(
      context: ctx,
      builder: (_) => AlertDialog(
        title: const Text('编辑待办'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '待办标题',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => saveAndPop(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          ElevatedButton(onPressed: saveAndPop, child: const Text('保存')),
        ],
      ),
    ).then((_) {
      controller.dispose();
    });
  }

  // ── 删除确认对话框 ──

  void _confirmDelete(BuildContext ctx) {
    showDialog<void>(
      context: ctx,
      builder: (_) => AlertDialog(
        title: const Text('删除待办'),
        content: Text('确定要删除"${widget.todo.title}"吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              ref
                  .read(reminderRuleProvider.notifier)
                  .archiveRulesForTarget('todo', widget.todo.id);
              ref.read(todoListProvider.notifier).deleteTodo(widget.todo.id);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('待办已删除'),
                  duration: Duration(seconds: 2),
                ),
              );
              Navigator.pop(ctx);
            },
            child: const Text(
              '删除',
              style: TextStyle(color: ZenTheme.statusError),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Section 卡片（参数化，含 accent 色条）──

class _SectionCard extends StatelessWidget {
  final String title;
  final Widget child;

  const _SectionCard({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(ZenTheme.cardPadding),
      decoration: BoxDecoration(
        color: ZenTheme.backgroundCard,
        borderRadius: BorderRadius.circular(ZenTheme.radiusCard),
        border: Border.all(color: ZenTheme.borderCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [Text(title, style: ZenTheme.headingSection)]),
          const SizedBox(height: ZenTheme.spaceMd),
          child,
        ],
      ),
    );
  }
}

// ── 小标签组件 ──

class _CountChip extends StatelessWidget {
  final String label;
  final Color textColor;

  const _CountChip({
    required this.label,
    this.textColor = ZenTheme.interactiveBrown,
  });

  @override
  Widget build(BuildContext context) {
    return Text(label, style: ZenTheme.chipText.copyWith(color: textColor));
  }
}

class _InfoChip extends StatelessWidget {
  final String label;
  final Color color;
  final Color textColor;

  const _InfoChip({
    required this.label,
    this.color = ZenTheme.backgroundWarm,
    this.textColor = ZenTheme.interactiveBrown,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(ZenTheme.radiusChip),
      ),
      child: Text(label, style: ZenTheme.caption),
    );
  }
}

class _EmptyLine extends StatelessWidget {
  final String text;

  const _EmptyLine({required this.text});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: ZenTheme.textStyle(fontSize: 13, color: ZenTheme.textMuted),
    );
  }
}

class _EmptyDay extends StatelessWidget {
  final DateTime day;

  const _EmptyDay({required this.day});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.event_available_outlined,
            size: 48,
            color: ZenTheme.textCompleted,
          ),
          const SizedBox(height: ZenTheme.spaceLg),
          Text(
            '${DateFormat('M月d日').format(day)} 暂无安排',
            style: ZenTheme.emptyState,
          ),
          const SizedBox(height: ZenTheme.spaceSm),
          Text('今天可以保持一点余量', style: ZenTheme.emptyStateSub),
        ],
      ),
    );
  }
}
