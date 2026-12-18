import '../models/reminder_rule.dart';
import '../models/todo_task.dart';
import 'planner_service.dart';
import 'recurrence_service.dart';
import 'today_list_service.dart';

/// Derives explicit execution blocks whose expected end has already passed.
///
/// This is a projection over [TodayListService]'s actionable list. Keeping
/// that source of truth means opening dates, attention dates, deadlines,
/// routine skips and archived/completed tasks retain the same Today meaning.
/// A missed block is never persisted and remains discoverable across dates
/// until the student completes it, moves it, or clears its schedule.
class TodayMissedService {
  const TodayMissedService._();

  static List<TodoTask> build({
    required Iterable<TodoTask> todos,
    required DateTime now,
    Iterable<ReminderRule> rules = const [],
  }) {
    final actionable = TodayListService.build(
      todos: todos,
      rules: rules,
      now: now,
    ).actionable;
    return fromActionable(actionable, now: now, rules: rules);
  }

  /// Applies only the end-time boundary to an already projected actionable
  /// list. The helper keeps the boundary easy to test without duplicating
  /// TodayListService's lifecycle rules.
  static List<TodoTask> fromActionable(
    Iterable<TodoTask> actionable, {
    required DateTime now,
    Iterable<ReminderRule> rules = const [],
  }) {
    final recurring = <String, ReminderRule>{};
    for (final rule in rules) {
      if (rule.isActive &&
          !rule.isCustomReminder &&
          rule.targetType == 'todo' &&
          rule.targetId != null &&
          const [
            'daily',
            'weekly',
            'every_n_days',
            'monthly',
          ].contains(rule.scheduleType)) {
        recurring.putIfAbsent(rule.targetId!, () => rule);
      }
    }
    final missed = <TodoTask>[];
    for (final todo in actionable) {
      // A routine without an explicit execution block is still a floating
      // todo. Its recurrence anchor does not create a missed appointment.
      if (todo.scheduledAt == null) continue;
      final routine = recurring[todo.id];
      final occurrence = routine == null
          ? null
          : RecurrenceService.occurrenceOn(routine, calendarDate(now));
      if (routine != null && occurrence == null) continue;
      final scheduledAt = occurrence?.scheduledTime ?? todo.scheduledAt!;
      final plannedEnd = scheduledAt.add(
        Duration(minutes: todoPlanningMinutes(todo)),
      );
      if (!plannedEnd.isAfter(now)) {
        missed.add(
          occurrence == null ? todo : todo.copyWith(scheduledAt: scheduledAt),
        );
      }
    }
    missed.sort(TodayListService.compare);
    return missed;
  }
}
