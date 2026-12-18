import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/recurrence_override.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/services/today_missed_service.dart';

void main() {
  final today = DateTime(2026, 9, 7);
  final todo = TodoTask(
    id: 'practice',
    title: '练习听力',
    createdAt: DateTime(2026, 9, 6),
    scheduledAt: DateTime(2026, 9, 6, 18),
    estimatedMinutes: 30,
  );
  final rule = ReminderRule(
    title: '练习听力',
    targetType: 'todo',
    targetId: todo.id,
    scheduleType: 'daily',
    anchorTime: todo.scheduledAt,
  );

  test('yesterday routine timestamp is not a missed block this morning', () {
    expect(
      TodayMissedService.build(
        todos: [todo],
        rules: [rule],
        now: today.add(const Duration(hours: 9)),
      ),
      isEmpty,
    );
  });

  test('missed routine shows today occurrence and does not mutate source', () {
    final missed = TodayMissedService.build(
      todos: [todo],
      rules: [rule],
      now: today.add(const Duration(hours: 19)),
    ).single;
    expect(missed.scheduledAt, today.add(const Duration(hours: 18)));
    expect(missed.id, todo.id);
    expect(todo.scheduledAt, DateTime(2026, 9, 6, 18));
  });

  test('moving today routine later prevents a false missed block', () {
    final changed = rule.copyWith(
      overrides: [
        RecurrenceOverride(
          originalDate: today,
          newTime: today.add(const Duration(hours: 21)),
        ),
      ],
    );
    expect(
      TodayMissedService.build(
        todos: [todo],
        rules: [changed],
        now: today.add(const Duration(hours: 19)),
      ),
      isEmpty,
    );
  });

  test('skipped occurrence and unscheduled routine never become missed', () {
    expect(
      TodayMissedService.fromActionable(
        [todo],
        rules: [
          rule.copyWith(skipDates: [today]),
        ],
        now: today.add(const Duration(hours: 23)),
      ),
      isEmpty,
    );
    expect(
      TodayMissedService.build(
        todos: [todo.copyWith(clearScheduledAt: true)],
        rules: [rule],
        now: today.add(const Duration(hours: 23)),
      ),
      isEmpty,
    );
  });
}
