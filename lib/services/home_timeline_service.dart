import '../models/diary_entry.dart';
import '../models/reminder_rule.dart';
import '../models/todo_task.dart';
import '../models/unified_item.dart';
import 'planner_service.dart';
import 'recurrence_service.dart';
import 'today_list_service.dart';
import 'workbench_service.dart';

enum HomeTimelineKind {
  event,
  scheduledTodo,
  opening,
  deadline,
}

class HomeTimelineEntry {
  final DateTime time;
  final DateTime? endTime;
  final HomeTimelineKind kind;
  final String title;
  final String? courseLabel;
  final String? location;
  final UnifiedItem unifiedItem;
  final TodoTask? todo;
  final String targetType;
  final String targetId;

  const HomeTimelineEntry({
    required this.time,
    this.endTime,
    required this.kind,
    required this.title,
    this.courseLabel,
    this.location,
    required this.unifiedItem,
    this.todo,
    required this.targetType,
    required this.targetId,
  });

  bool isInProgressAt(DateTime now) =>
      endTime != null && !time.isAfter(now) && now.isBefore(endTime!);
}

class HomeTimeline {
  final List<TodoTask> overdue;
  final List<HomeTimelineEntry> today;
  final List<HomeTimelineEntry> tomorrow;
  final List<HomeTimelineEntry> thisWeek;
  final List<HomeTimelineEntry> nextWeek;
  final List<TodoTask> unscheduled;
  final List<TodoTask> completedToday;
  final TodayList list;

  const HomeTimeline({
    required this.overdue,
    required this.today,
    required this.tomorrow,
    required this.thisWeek,
    required this.nextWeek,
    required this.unscheduled,
    required this.completedToday,
    required this.list,
  });

  bool get hasUpcoming =>
      today.isNotEmpty ||
      tomorrow.isNotEmpty ||
      thisWeek.isNotEmpty ||
      nextWeek.isNotEmpty;
}

class HomeTimelineService {
  const HomeTimelineService._();

  static const _recurringScheduleTypes = {
    'daily',
    'weekly',
    'every_n_days',
    'monthly',
  };

  static HomeTimeline build({
    required List<TodoTask> tasks,
    required List<DiaryEntry> events,
    required List<ReminderRule> rules,
    required DateTime now,
  }) {
    final todayStart = calendarDate(now);
    final tomorrowStart = todayStart.add(const Duration(days: 1));
    final dayAfterTomorrow = todayStart.add(const Duration(days: 2));
    final nextMonday = todayStart.add(Duration(days: 8 - todayStart.weekday));
    final nextWeekStart =
        nextMonday.isBefore(dayAfterTomorrow) ? dayAfterTomorrow : nextMonday;
    final nextWeekEnd = nextMonday.add(const Duration(days: 7));

    final list = TodayListService.build(todos: tasks, rules: rules, now: now);

    final todayItems = <HomeTimelineEntry>[];
    final tomorrowItems = <HomeTimelineEntry>[];
    final thisWeekItems = <HomeTimelineEntry>[];
    final nextWeekItems = <HomeTimelineEntry>[];
    final timelineTodoIds = <String>{};

    void addEntry(HomeTimelineEntry entry) {
      final at = entry.time;
      if (!at.isBefore(tomorrowStart)) {
        if (at.isBefore(dayAfterTomorrow)) {
          tomorrowItems.add(entry);
        } else if (at.isBefore(nextWeekStart)) {
          thisWeekItems.add(entry);
        } else if (at.isBefore(nextWeekEnd)) {
          nextWeekItems.add(entry);
        }
        return;
      }
      // Today bucket: keep in-progress or upcoming items (for today's start-before-midnight events,
      // keep if endTime is after now).
      final ends = entry.endTime ?? entry.time;
      if (entry.isInProgressAt(now) || !ends.isBefore(now)) {
        if (!at.isBefore(todayStart) || entry.isInProgressAt(now)) {
          todayItems.add(entry);
        }
      }
    }

    for (final event in _scheduledEvents(
      events: events,
      rules: rules,
      from: todayStart.subtract(const Duration(days: 1)),
      to: nextWeekEnd,
    )) {
      final start = event.eventTime;
      if (start == null) continue;
      addEntry(
        HomeTimelineEntry(
          time: start,
          endTime: event.endTime,
          kind: HomeTimelineKind.event,
          title: event.content,
          location: event.location,
          unifiedItem: unifiedEventItem(event),
          targetType: 'event',
          targetId: event.id,
        ),
      );
    }

    for (final task in tasks) {
      if (task.isArchived || task.isCompleted) continue;
      final course = task.courseCode.isNotEmpty ? task.courseCode : null;
      final title = WorkbenchService.displayTitle(task);
      final item = unifiedTodoItem(task, now);

      if (task.opensAt != null &&
          !task.opensAt!.isBefore(now) &&
          task.opensAt!.isBefore(nextWeekEnd)) {
        timelineTodoIds.add(task.id);
        addEntry(
          HomeTimelineEntry(
            time: task.opensAt!,
            kind: HomeTimelineKind.opening,
            title: title,
            courseLabel: course,
            unifiedItem: item,
            todo: task,
            targetType: 'todo',
            targetId: task.id,
          ),
        );
      }

      if (task.deadline != null &&
          task.deadline!.isAfter(now) &&
          task.deadline!.isBefore(nextWeekEnd)) {
        timelineTodoIds.add(task.id);
        addEntry(
          HomeTimelineEntry(
            time: task.deadline!,
            kind: HomeTimelineKind.deadline,
            title: title,
            courseLabel: course,
            unifiedItem: item,
            todo: task,
            targetType: 'todo',
            targetId: task.id,
          ),
        );
      }

      if (task.scheduledAt != null &&
          !task.scheduledAt!.isBefore(todayStart) &&
          task.scheduledAt!.isBefore(nextWeekEnd)) {
        final end = task.scheduledAt!.add(
          Duration(minutes: todoPlanningMinutes(task)),
        );
        if (!end.isBefore(now)) {
          timelineTodoIds.add(task.id);
          addEntry(
            HomeTimelineEntry(
              time: task.scheduledAt!,
              endTime: end,
              kind: HomeTimelineKind.scheduledTodo,
              title: title,
              courseLabel: course,
              unifiedItem: item,
              todo: task,
              targetType: 'todo',
              targetId: task.id,
            ),
          );
        }
      }
    }

    int compareEntries(HomeTimelineEntry a, HomeTimelineEntry b) {
      final t = a.time.compareTo(b.time);
      if (t != 0) return t;
      final k = a.kind.index.compareTo(b.kind.index);
      if (k != 0) return k;
      return a.title.compareTo(b.title);
    }

    todayItems.sort(compareEntries);
    tomorrowItems.sort(compareEntries);
    thisWeekItems.sort(compareEntries);
    nextWeekItems.sort(compareEntries);

    final unscheduled = list.actionable
        .where((task) => !timelineTodoIds.contains(task.id))
        .toList();

    return HomeTimeline(
      overdue: list.expired,
      today: todayItems,
      tomorrow: tomorrowItems,
      thisWeek: thisWeekItems,
      nextWeek: nextWeekItems,
      unscheduled: unscheduled,
      completedToday: list.completedOn(now),
      list: list,
    );
  }

  static List<DiaryEntry> _scheduledEvents({
    required Iterable<DiaryEntry> events,
    required Iterable<ReminderRule> rules,
    required DateTime from,
    required DateTime to,
  }) {
    final sourceEvents = events
        .where(
          (event) =>
              event.category == 'event' &&
              event.eventTime != null &&
              !event.isArchived,
        )
        .toList();
    final eventById = {for (final event in sourceEvents) event.id: event};
    final recurringTargetIds = rules
        .where(
          (rule) =>
              rule.isActive &&
              !rule.isCustomReminder &&
              rule.targetType == 'event' &&
              rule.targetId != null &&
              _recurringScheduleTypes.contains(rule.scheduleType),
        )
        .map((rule) => rule.targetId!)
        .toSet();
    final result = <DiaryEntry>[];

    for (final rule in rules) {
      if (!rule.isActive ||
          rule.isCustomReminder ||
          rule.targetType != 'event' ||
          rule.targetId == null ||
          !_recurringScheduleTypes.contains(rule.scheduleType)) {
        continue;
      }
      final source = eventById[rule.targetId!];
      if (source == null) continue;
      final occurrences = RecurrenceService.occurrencesBetween(
        rule,
        from,
        to.subtract(const Duration(microseconds: 1)),
      );
      for (final occurrence in occurrences) {
        if (occurrence.override?.isCompleted == true) continue;
        final override = occurrence.override;
        result.add(
          source.copyWith(
            content: override?.newContent ?? source.content,
            eventTime: occurrence.scheduledTime,
            durationMinutes: override?.newDurationMinutes,
            clearDurationMinutes: override?.clearDurationMinutes == true,
            location: override?.newLocation,
            clearLocation: override?.clearLocation == true,
            isCompleted: false,
          ),
        );
      }
    }

    for (final event in sourceEvents) {
      if (event.isCompleted || recurringTargetIds.contains(event.id)) continue;
      final key =
          '${event.id}|${event.eventTime?.toIso8601String()}|${event.endTime?.toIso8601String()}';
      final exists = result.any(
        (v) =>
            '${v.id}|${v.eventTime?.toIso8601String()}|${v.endTime?.toIso8601String()}' ==
            key,
      );
      if (!exists) result.add(event);
    }
    return result;
  }
}
