import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/recurrence_override.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/services/reminder_timing_policy.dart';
import 'package:zendiary/services/runtime_reminder_service.dart';

void main() {
  test('empty advance lists use one shared role-based default', () {
    expect(
      ReminderTimingPolicy.defaultAdvanceMinutes(
        ReminderRule(title: 'event', targetType: 'event'),
      ),
      10,
    );
    expect(
      ReminderTimingPolicy.defaultAdvanceMinutes(
        ReminderRule(title: 'todo', targetType: 'todo', note: '事项提醒'),
      ),
      60,
    );
    expect(
      ReminderTimingPolicy.defaultAdvanceMinutes(
        ReminderRule(title: 'todo', targetType: 'todo', note: '作业截止提醒'),
      ),
      60,
    );
    expect(
      ReminderTimingPolicy.defaultAdvanceMinutes(
        ReminderRule(title: 'todo', targetType: 'todo', note: '开放提醒'),
      ),
      0,
    );
  });

  test('portable opening reminder can fire before the opening time', () {
    final opening = DateTime(2026, 9, 18, 9);
    final rule = ReminderRule(
      id: 'opening-beforehand',
      title: 'Quiz',
      targetType: 'todo',
      targetId: 'quiz',
      anchorTime: opening,
      advanceMinutes: const [60],
      note: '开放提醒',
    );

    final hits = RuntimeReminderService.dueReminders(
      [rule],
      opening.subtract(const Duration(minutes: 60)),
      knownTodoIds: {'quiz'},
      todoDeadlines: {'quiz': opening.add(const Duration(hours: 2))},
    );

    expect(hits, hasLength(1));
    expect(hits.single.advanceMinutes, 60);
  });

  test('portable runtime ignores an orphan todo rule', () {
    final rule = ReminderRule(
      id: 'orphan-todo',
      title: '已删除事项',
      targetType: 'todo',
      targetId: 'missing',
      anchorTime: DateTime(2026, 9, 18, 9),
      advanceMinutes: const [0],
    );

    expect(
      RuntimeReminderService.dueReminders(
        [rule],
        DateTime(2026, 9, 18, 9),
        knownTodoIds: const {},
      ),
      isEmpty,
    );
  });

  test('explicit advance points are filtered and de-duplicated', () {
    final rule = ReminderRule(
      title: '复习',
      advanceMinutes: const [30, -5, 30, 0],
    );

    expect(ReminderTimingPolicy.advancesFor(rule), [30, 0]);
  });

  test('runtime follows the todo deadline after it moves', () {
    final oldDeadline = DateTime(2026, 9, 18, 8);
    final currentDeadline = DateTime(2026, 9, 18, 10);
    final rule = ReminderRule(
      id: 'deadline-moved',
      title: '实验报告',
      targetType: 'todo',
      targetId: 'report',
      anchorTime: oldDeadline,
      advanceMinutes: const [0],
      note: '作业截止提醒',
    );

    final hits = RuntimeReminderService.dueReminders(
      [rule],
      currentDeadline,
      knownTodoIds: {'report'},
      todoDeadlines: {'report': currentDeadline},
    );

    expect(hits, hasLength(1));
    expect(hits.single.occurrenceTime, currentDeadline);
  });

  test('runtime follows the todo opening time after it moves', () {
    final oldOpening = DateTime(2026, 9, 18, 8);
    final currentOpening = DateTime(2026, 9, 18, 10);
    final rule = ReminderRule(
      id: 'opening-moved',
      title: 'Quiz',
      targetType: 'todo',
      targetId: 'quiz',
      anchorTime: oldOpening,
      advanceMinutes: const [0],
      note: '开放提醒',
    );

    final hits = RuntimeReminderService.dueReminders(
      [rule],
      currentOpening,
      knownTodoIds: {'quiz'},
      todoOpeningAt: {'quiz': currentOpening},
      todoDeadlines: {'quiz': currentOpening.add(const Duration(hours: 2))},
    );

    expect(hits, hasLength(1));
    expect(hits.single.occurrenceTime, currentOpening);
  });

  test('runtime ignores an event rule whose source is no longer present', () {
    final rule = ReminderRule(
      id: 'missing-event',
      title: '已删除课程',
      targetType: 'event',
      targetId: 'deleted-event',
      anchorTime: DateTime(2026, 9, 18, 10),
      advanceMinutes: const [0],
    );

    expect(
      RuntimeReminderService.dueReminders(
        [rule],
        DateTime(2026, 9, 18, 10),
        eventTimes: const {},
      ),
      isEmpty,
    );
  });

  test('moved recurring occurrences keep their original runtime key', () {
    final original = DateTime(2026, 9, 7, 9);
    final moved = DateTime(2026, 9, 8, 10);
    final rule = ReminderRule(
      id: 'moved-class',
      title: '线性代数',
      targetType: 'event',
      targetId: 'class',
      scheduleType: 'weekly',
      byDay: const [DateTime.monday],
      anchorTime: original,
      advanceMinutes: const [0],
      overrides: [RecurrenceOverride(originalDate: original, newTime: moved)],
    );

    final hit = RuntimeReminderService.dueReminders(
      [rule],
      moved,
      knownEventIds: {'class'},
    ).single;

    expect(hit.occurrenceTime, moved);
    expect(hit.originalOccurrenceTime, original);
    expect(hit.key, 'moved-class:${original.toIso8601String()}:0');
  });

  test('duplicate runtime rules produce one hit', () {
    final rule = ReminderRule(
      id: 'same-rule',
      title: '同一提醒',
      anchorTime: DateTime(2026, 9, 18, 10),
      advanceMinutes: const [0],
    );

    final hits = RuntimeReminderService.dueReminders([
      rule,
      rule.copyWith(title: '重复行'),
    ], DateTime(2026, 9, 18, 10));

    expect(hits, hasLength(1));
  });

  test('recovery coalesces multiple due lead times for one occurrence', () {
    final occurrence = DateTime(2026, 9, 18, 10);
    final rule = ReminderRule(
      id: 'coalesce-lead-times',
      title: '考试',
      anchorTime: occurrence,
      advanceMinutes: const [30, 15, 0],
    );

    final hits = RuntimeReminderService.dueReminders([
      rule,
    ], DateTime(2026, 9, 18, 9, 50));

    expect(hits, hasLength(1));
    expect(hits.single.advanceMinutes, 15);
    expect(hits.single.fireTime, DateTime(2026, 9, 18, 9, 45));
  });

  test(
    'dismissing the latest recovery hit does not revive an older lead time',
    () {
      final occurrence = DateTime(2026, 9, 18, 10);
      final rule = ReminderRule(
        id: 'dismiss-latest-recovery',
        title: '考试',
        anchorTime: occurrence,
        advanceMinutes: const [30, 15, 0],
      );

      final hits = RuntimeReminderService.dueReminders(
        [rule],
        DateTime(2026, 9, 18, 9, 50),
        dismissedKeys: {
          'dismiss-latest-recovery:${occurrence.toIso8601String()}:15',
        },
      );

      expect(hits, isEmpty);
    },
  );

  test('different custom reminders for one target stay independent', () {
    final occurrence = DateTime(2026, 9, 18, 10);
    ReminderRule custom(String id) => ReminderRule(
      id: id,
      title: id,
      targetType: 'todo',
      targetId: 'essay',
      anchorTime: occurrence,
      advanceMinutes: const [0],
      note: '自定义提醒',
    );

    final hits = RuntimeReminderService.dueReminders(
      [custom('bring-notes'), custom('bring-calculator')],
      occurrence,
      knownTodoIds: {'essay'},
    );

    expect(hits, hasLength(2));
    expect(hits.map((hit) => hit.rule.id), ['bring-notes', 'bring-calculator']);
  });

  test('recovery keeps separate reminder rounds independent', () {
    final rule = ReminderRule(
      id: 'separate-rounds',
      title: '每日复习',
      scheduleType: 'daily',
      anchorTime: DateTime(2026, 9, 17, 9),
      advanceMinutes: const [0],
    );

    final hits = RuntimeReminderService.dueReminders(
      [rule],
      DateTime(2026, 9, 18, 9, 10),
      graceWindow: const Duration(hours: 25),
    );

    expect(hits, hasLength(2));
    expect(hits.map((hit) => hit.occurrenceTime), [
      DateTime(2026, 9, 17, 9),
      DateTime(2026, 9, 18, 9),
    ]);
  });

  test('custom reminder remains eligible on the next recurrence', () {
    final rule = ReminderRule(
      id: 'custom-next-cycle',
      title: '复习',
      targetType: 'todo',
      targetId: 'essay',
      note: '自定义提醒',
      scheduleType: 'daily',
      anchorTime: DateTime(2026, 9, 17, 9),
      advanceMinutes: const [0],
    );

    final hits = RuntimeReminderService.dueReminders(
      [rule],
      DateTime(2026, 9, 18, 9, 10),
      graceWindow: const Duration(hours: 25),
      knownTodoIds: {'essay'},
    );

    expect(hits, hasLength(2));
    expect(hits.map((hit) => hit.occurrenceTime), [
      DateTime(2026, 9, 17, 9),
      DateTime(2026, 9, 18, 9),
    ]);
  });

  test('recovery keeps different reminder rules independent', () {
    final occurrence = DateTime(2026, 9, 18, 10);
    final first = ReminderRule(
      id: 'first-round',
      title: '考试',
      anchorTime: occurrence,
      advanceMinutes: const [0],
    );
    final second = ReminderRule(
      id: 'second-round',
      title: '带计算器',
      anchorTime: occurrence,
      advanceMinutes: const [0],
    );

    final hits = RuntimeReminderService.dueReminders([
      first,
      second,
    ], occurrence.add(const Duration(minutes: 5)));

    expect(hits, hasLength(2));
    expect(hits.map((hit) => hit.rule.id), ['first-round', 'second-round']);
  });

  test('a recurring todo resets when any active rule is due today', () {
    final todo = TodoTask(
      id: 'multi-rule-todo',
      title: '复习',
      createdAt: DateTime(2026, 9, 1),
      isCompleted: true,
    );
    final mondayRule = ReminderRule(
      id: 'monday-rule',
      title: todo.title,
      targetType: 'todo',
      targetId: todo.id,
      scheduleType: 'weekly',
      byDay: const [DateTime.monday],
      anchorTime: DateTime(2026, 9, 7, 9),
    );
    final tuesdayRule = ReminderRule(
      id: 'tuesday-rule',
      title: todo.title,
      targetType: 'todo',
      targetId: todo.id,
      scheduleType: 'weekly',
      byDay: const [DateTime.tuesday],
      anchorTime: DateTime(2026, 9, 1, 9),
    );

    final resets = RuntimeReminderService.computeRecurringTodoResets(
      [todo],
      [mondayRule, tuesdayRule],
      DateTime(2026, 9, 7, 8),
    );

    expect(resets, hasLength(1));
    expect(todo.isCompleted, isFalse);
  });

  test(
    'a recurring todo completed today stays complete after a process restart',
    () {
      final now = DateTime(2026, 9, 7, 21);
      final todo = TodoTask(
        id: 'restart-safe-daily',
        title: '每日复习',
        createdAt: DateTime(2026, 9, 1),
        isCompleted: true,
        completedAt: DateTime(2026, 9, 7, 20),
      );
      final rule = ReminderRule(
        id: 'restart-safe-daily-rule',
        title: todo.title,
        targetType: 'todo',
        targetId: todo.id,
        scheduleType: 'daily',
        anchorTime: DateTime(2026, 9, 1, 20),
        advanceMinutes: const [0],
      );

      final resets = RuntimeReminderService.computeRecurringTodoResets(
        [todo],
        [rule],
        now,
      );

      expect(resets, isEmpty);
      expect(todo.isCompleted, isTrue);
    },
  );

  test('recurring reset compares completedAt by local calendar day', () {
    final local = DateTime.now().toLocal();
    final now = DateTime(local.year, local.month, local.day, 10);
    final completedAt = DateTime(now.year, now.month, now.day, 1).toUtc();
    final rule = ReminderRule(
      id: 'local-day-rule',
      title: '每日复习',
      targetType: 'todo',
      targetId: 'local-day-todo',
      scheduleType: 'daily',
      anchorTime: DateTime(now.year, now.month, now.day, 8),
    );
    final todo = TodoTask(
      id: 'local-day-todo',
      title: '每日复习',
      createdAt: now.subtract(const Duration(days: 10)),
      isCompleted: true,
      completedAt: completedAt,
    );

    final sameDayResets = RuntimeReminderService.computeRecurringTodoResets(
      [todo],
      [rule],
      now,
    );
    expect(sameDayResets, isEmpty);
    expect(todo.isCompleted, isTrue);

    final nextDayResets = RuntimeReminderService.computeRecurringTodoResets(
      [todo],
      [rule],
      DateTime(now.year, now.month, now.day + 1, 10),
    );
    expect(nextDayResets, hasLength(1));
    expect(todo.isCompleted, isFalse);
  });
}
