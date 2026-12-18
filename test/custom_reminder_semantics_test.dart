import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/services/runtime_reminder_service.dart';
import 'package:zendiary/services/system_notification_service.dart';
import 'package:zendiary/services/today_list_service.dart';
import 'package:zendiary/services/today_focus_service.dart';
import 'package:zendiary/services/notification_target_resolver.dart';
import 'package:zendiary/views/timeline/timeline_data.dart';

class _ExtraReminderAdapter implements NotificationSchedulingAdapter {
  final times = <DateTime>[];
  final titles = <String>[];
  @override
  Future<void> cancel(int id) async {}
  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    titles.add(title);
  }

  @override
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime triggerAt,
    String? payload,
  }) async {
    times.add(triggerAt);
    titles.add(title);
  }
}

void main() {
  final now = DateTime(2026, 9, 8, 9);
  final event = DiaryEntry(
    id: 'class',
    content: '数学课',
    timestamp: now,
    category: 'event',
    eventTime: DateTime(2026, 9, 8, 14),
  );
  final todo = TodoTask(
    id: 'essay',
    title: '论文',
    createdAt: now,
    deadline: DateTime(2026, 9, 10, 18),
  );
  ReminderRule extra(
    String id,
    String type,
    String target,
    DateTime time, {
    String repeat = 'once',
  }) => ReminderRule(
    id: id,
    title: id,
    targetType: type,
    targetId: target,
    anchorTime: time,
    advanceMinutes: const [0],
    scheduleType: repeat,
    note: '自定义提醒',
  );

  test('extra reminder notification opens source at its real time', () {
    final reminderTime = now.add(const Duration(hours: 1));
    final eventReminder = extra(
      'event-extra',
      'event',
      event.id,
      reminderTime,
      repeat: 'weekly',
    );
    final eventItem = NotificationTargetResolver.resolve(
      payload: '${eventReminder.id}|sample',
      rules: [eventReminder],
      todos: [todo],
      events: [event],
      now: now,
      occurrenceTime: reminderTime,
    );
    expect(eventItem?.startAt, event.eventTime);
    final todoReminder = extra(
      'todo-extra',
      'todo',
      todo.id,
      reminderTime,
      repeat: 'weekly',
    );
    final todoItem = NotificationTargetResolver.resolve(
      payload: '${todoReminder.id}|sample',
      rules: [todoReminder],
      todos: [todo],
      events: [event],
      now: now,
      occurrenceTime: reminderTime,
    );
    expect(todoItem?.scheduledAt, isNull);
    expect(todoItem?.deadline, todo.deadline);
  });

  test(
    'multiple extra event reminders use their own times in both schedulers',
    () async {
      SharedPreferences.setMockInitialValues({});
      final first = now.add(const Duration(hours: 1));
      final second = now.add(const Duration(hours: 2));
      final rules = [
        extra('拿课本', 'event', event.id, first),
        extra('出门', 'event', event.id, second),
      ];
      final fake = _ExtraReminderAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      await SystemNotificationService.reconcile(
        rules: rules,
        todos: [],
        events: [event],
        now: now,
      );
      expect(fake.times, [first, second]);
      final hits = RuntimeReminderService.dueReminders(
        rules,
        first,
        eventTimes: {event.id: event.eventTime},
        knownEventIds: {event.id},
      );
      expect(hits.single.occurrenceTime, first);
      expect(hits.single.rule.title, '拿课本');
    },
  );

  test('same-time custom reminders for one event stay separate', () async {
    SharedPreferences.setMockInitialValues({});
    final reminderTime = now.add(const Duration(hours: 1));
    final rules = [
      extra('带课本', 'event', event.id, reminderTime),
      extra('带计算器', 'event', event.id, reminderTime),
    ];
    final fake = _ExtraReminderAdapter();
    SystemNotificationService.debugUseSchedulingAdapter(fake);

    await SystemNotificationService.reconcile(
      rules: rules,
      todos: const [],
      events: [event],
      now: now,
    );

    expect(fake.times, [reminderTime, reminderTime]);
    final hits = RuntimeReminderService.dueReminders(
      rules,
      reminderTime,
      eventTimes: {event.id: event.eventTime},
      knownEventIds: {event.id},
    );
    expect(hits, hasLength(2));
  });

  test(
    'extra todo reminder does not move to its deadline or lose its title',
    () async {
      SharedPreferences.setMockInitialValues({});
      final time = now.add(const Duration(hours: 1));
      final rule = extra('找参考资料', 'todo', todo.id, time);
      final fake = _ExtraReminderAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      await SystemNotificationService.reconcile(
        rules: [rule],
        todos: [todo],
        now: now,
      );
      expect(fake.times, [time]);
      expect(fake.titles, ['找参考资料']);
      final hits = RuntimeReminderService.dueReminders(
        [rule],
        time,
        knownTodoIds: {todo.id},
        todoDeadlines: {todo.id: todo.deadline},
        todoScheduledAt: {todo.id: null},
      );
      expect(hits.single.occurrenceTime, time);
    },
  );

  test(
    'weekly extra reminder does not hide a floating todo or reopen completed work',
    () {
      final nextWeek = now.add(const Duration(days: 7));
      final rule = extra('检查论文', 'todo', todo.id, nextWeek, repeat: 'weekly');
      expect(
        TodayListService.build(
          todos: [todo],
          rules: [rule],
          now: now,
        ).actionable.single.id,
        todo.id,
      );
      final done = todo.copyWith(isCompleted: true);
      expect(
        RuntimeReminderService.computeRecurringTodoResets(
          [done],
          [rule],
          nextWeek,
        ),
        isEmpty,
      );
      expect(done.isCompleted, isTrue);
    },
  );

  test('repeated event reminders do not generate extra classes', () {
    final nextDay = now.add(const Duration(days: 1));
    final rule = extra('提醒看讲义', 'event', event.id, nextDay, repeat: 'daily');
    expect(
      projectRecurringEvents(day: nextDay, events: [event], rules: [rule]),
      isEmpty,
    );
    final focus = TodayFocusService.build(
      now: now,
      events: [event],
      todos: [],
      rules: [rule],
    );
    expect(focus.next.single.startAt, event.eventTime);
  });

  test('completed source cancels even repeated extra reminders', () async {
    SharedPreferences.setMockInitialValues({});
    final fake = _ExtraReminderAdapter();
    SystemNotificationService.debugUseSchedulingAdapter(fake);
    final rules = [
      extra(
        '论文检查',
        'todo',
        todo.id,
        now.add(const Duration(hours: 1)),
        repeat: 'daily',
      ),
      extra(
        '课堂提醒',
        'event',
        event.id,
        now.add(const Duration(hours: 2)),
        repeat: 'daily',
      ),
    ];
    await SystemNotificationService.reconcile(
      rules: rules,
      todos: [todo.copyWith(isCompleted: true)],
      events: [event.copyWith(isCompleted: true)],
      now: now,
    );
    expect(fake.times, isEmpty);
  });
}
