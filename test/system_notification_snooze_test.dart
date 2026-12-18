import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/services/system_notification_service.dart';

class _FakeNotificationAdapter implements NotificationSchedulingAdapter {
  final List<int> cancelled = [];
  final List<int> shown = [];
  final List<int> scheduled = [];
  final List<DateTime> scheduledTimes = [];
  final List<String> shownBodies = [];
  final List<String?> shownPayloads = [];
  final List<String> scheduledBodies = [];

  @override
  Future<void> cancel(int id) async => cancelled.add(id);

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    shown.add(id);
    shownBodies.add(body);
    shownPayloads.add(payload);
  }

  @override
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime triggerAt,
    String? payload,
  }) async {
    scheduled.add(id);
    scheduledTimes.add(triggerAt);
    scheduledBodies.add(body);
  }
}

ReminderRule _snoozeRule({
  required String id,
  required String todoId,
  String? note,
  String status = 'active',
  String scheduleType = 'once',
  DateTime? anchorTime,
}) {
  return ReminderRule(
    id: id,
    title: '需要处理',
    targetType: 'todo',
    targetId: todoId,
    scheduleType: scheduleType,
    anchorTime: anchorTime ?? DateTime(2099, 9, 18, 10),
    advanceMinutes: const [0],
    status: status,
    note: note,
  );
}

void main() {
  test(
    'a linked punctual event reminder fires only at its chosen time',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeNotificationAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      SystemNotificationService.debugSetPortableWindows(true);
      addTearDown(
        () => SystemNotificationService.debugSetPortableWindows(false),
      );
      final time = DateTime(2026, 11, 14, 18, 50);
      final event = DiaryEntry(
        id: 'sie',
        content: '去SIE',
        timestamp: time,
        category: 'event',
        eventTime: time,
      );
      final rule = ReminderRule(
        id: 'sie-reminder',
        title: '去SIE',
        targetType: 'event',
        targetId: event.id,
        anchorTime: time,
        advanceMinutes: const [0],
        note: '自定义提醒',
      );
      Future<int> run(DateTime now) =>
          SystemNotificationService.runPortableRuntimeFallback(
            rules: [rule],
            allRules: [rule],
            todos: [],
            events: [event],
            now: now,
          );
      expect(await run(time.subtract(const Duration(minutes: 10))), 0);
      expect(fake.shown, isEmpty);
      expect(await run(time.subtract(const Duration(seconds: 1))), 0);
      expect(await run(time), 1);
      expect(fake.shownPayloads.single, startsWith('${rule.id}:'));
      expect(await run(time.add(const Duration(seconds: 30))), 0);
      expect(fake.shown, hasLength(1));
    },
  );

  for (final state in ['paused', 'disabled', 'archived', 'silent']) {
    test(
      'a $state custom event reminder does not create a hidden default',
      () async {
        SharedPreferences.setMockInitialValues({});
        final fake = _FakeNotificationAdapter();
        SystemNotificationService.debugUseSchedulingAdapter(fake);
        SystemNotificationService.debugSetPortableWindows(true);
        addTearDown(
          () => SystemNotificationService.debugSetPortableWindows(false),
        );
        final time = DateTime(2026, 11, 14, 18, 50);
        final event = DiaryEntry(
          id: 'sie',
          content: '去SIE',
          timestamp: time,
          category: 'event',
          eventTime: time,
        );
        final rule = ReminderRule(
          id: 'sie-reminder',
          title: '去SIE',
          targetType: 'event',
          targetId: event.id,
          anchorTime: time,
          advanceMinutes: const [0],
          note: '自定义提醒',
          status: state == 'silent' ? 'active' : state,
          disturbanceLevel: state == 'silent' ? 'silent' : 'normal',
        );
        for (final now in [time.subtract(const Duration(minutes: 10)), time]) {
          expect(
            await SystemNotificationService.runPortableRuntimeFallback(
              rules: rule.isActive ? [rule] : [],
              allRules: [rule],
              todos: [],
              events: [event],
              now: now,
            ),
            0,
          );
        }
        expect(fake.shown, isEmpty);
      },
    );
  }

  test('only a bare event gets the default ten-minute fallback', () async {
    SharedPreferences.setMockInitialValues({});
    final fake = _FakeNotificationAdapter();
    SystemNotificationService.debugUseSchedulingAdapter(fake);
    SystemNotificationService.debugSetPortableWindows(true);
    addTearDown(() => SystemNotificationService.debugSetPortableWindows(false));
    final time = DateTime(2026, 11, 14, 18, 50);
    final event = DiaryEntry(
      id: 'bare',
      content: '行程',
      timestamp: time,
      category: 'event',
      eventTime: time,
    );
    expect(
      await SystemNotificationService.runPortableRuntimeFallback(
        rules: [],
        allRules: [],
        todos: [],
        events: [event],
        now: time.subtract(const Duration(minutes: 10)),
      ),
      1,
    );
    expect(fake.shownPayloads.single, startsWith('timeline:${event.id}:'));
  });

  test(
    'delayed advance reminder uses appointment time, not stale minutes',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeNotificationAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      SystemNotificationService.debugSetPortableWindows(true);
      addTearDown(
        () => SystemNotificationService.debugSetPortableWindows(false),
      );
      final occurrence = DateTime(2099, 9, 18, 10);
      final rule = ReminderRule(
        id: 'delayed-advance',
        title: '交作业',
        anchorTime: occurrence,
        advanceMinutes: const [60],
      );
      await SystemNotificationService.runPortableRuntimeFallback(
        rules: [rule],
        todos: [],
        events: [],
        now: occurrence.subtract(const Duration(minutes: 40)),
      );
      expect(fake.shownBodies, ['开始时间：9月18日 10:00']);
    },
  );

  test('deleted timeline target cannot leave a snooze behind', () async {
    SharedPreferences.setMockInitialValues({});
    final fake = _FakeNotificationAdapter();
    SystemNotificationService.debugUseSchedulingAdapter(fake);
    SystemNotificationService.debugSetPortableWindows(true);
    addTearDown(() => SystemNotificationService.debugSetPortableWindows(false));
    final before = DateTime.now();
    await SystemNotificationService.snooze(
      title: '已删除课程',
      payload: SystemNotificationService.occurrencePayload(
        'timeline:deleted',
        before,
      ),
    );
    final shown = await SystemNotificationService.runPortableRuntimeFallback(
      rules: [],
      todos: [],
      events: [],
      now: before.add(const Duration(minutes: 16)),
    );
    expect(shown, 0);
  });

  test('cleared timeline time invalidates the old timeline snooze', () async {
    SharedPreferences.setMockInitialValues({});
    final fake = _FakeNotificationAdapter();
    SystemNotificationService.debugUseSchedulingAdapter(fake);
    SystemNotificationService.debugSetPortableWindows(true);
    addTearDown(() => SystemNotificationService.debugSetPortableWindows(false));
    final before = DateTime.now();
    final event = DiaryEntry(
      id: 'cleared-timeline',
      content: '已取消排期的课程',
      timestamp: before,
      category: 'event',
      eventTime: before,
    );
    await SystemNotificationService.snooze(
      title: event.content,
      payload: SystemNotificationService.occurrencePayload(
        'timeline:${event.id}',
        before,
      ),
    );

    final shown = await SystemNotificationService.runPortableRuntimeFallback(
      rules: [],
      todos: [],
      events: [event.copyWith(clearEventTime: true)],
      now: before.add(const Duration(minutes: 16)),
    );

    expect(shown, 0);
    expect(fake.shown, isEmpty);
  });

  test('cleared deadline invalidates the old deadline snooze', () async {
    SharedPreferences.setMockInitialValues({});
    final fake = _FakeNotificationAdapter();
    SystemNotificationService.debugUseSchedulingAdapter(fake);
    SystemNotificationService.debugSetPortableWindows(true);
    addTearDown(() => SystemNotificationService.debugSetPortableWindows(false));
    final before = DateTime.now();
    final rule = _snoozeRule(id: 'cleared-deadline', todoId: 'task');
    await SystemNotificationService.snooze(
      title: '作业',
      payload: SystemNotificationService.occurrencePayload(
        rule.id,
        rule.anchorTime!,
      ),
    );
    final shown = await SystemNotificationService.runPortableRuntimeFallback(
      rules: [rule],
      allRules: [rule],
      todos: [TodoTask(id: 'task', title: '作业', createdAt: before)],
      events: [],
      now: before.add(const Duration(minutes: 16)),
    );
    expect(shown, 0);
  });

  test(
    'finishing a daily task early cancels today future occurrence snooze',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeNotificationAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      SystemNotificationService.debugSetPortableWindows(true);
      addTearDown(
        () => SystemNotificationService.debugSetPortableWindows(false),
      );
      final before = DateTime.now();
      final nextDay = calendarDate(before).add(const Duration(days: 1));
      final occurrence = nextDay.add(const Duration(hours: 18));
      final rule = _snoozeRule(
        id: 'early-complete',
        todoId: 'daily',
        scheduleType: 'daily',
        anchorTime: occurrence,
        note: '事项提醒',
      );
      await SystemNotificationService.snooze(
        title: '复习',
        payload: SystemNotificationService.occurrencePayload(
          rule.id,
          occurrence,
        ),
      );
      final shown = await SystemNotificationService.runPortableRuntimeFallback(
        rules: [rule],
        allRules: [rule],
        todos: [
          TodoTask(
            id: 'daily',
            title: '复习',
            createdAt: before,
            isCompleted: true,
          ),
        ],
        events: [],
        now: nextDay.add(const Duration(hours: 12)),
      );
      expect(shown, 0);
    },
  );

  test(
    'packaged recurring reminders skip an occurrence completed earlier today',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeNotificationAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      final today = DateTime(2099, 9, 18);
      final occurrence = today.add(const Duration(hours: 18));
      final todo = TodoTask(
        id: 'packaged-early-complete',
        title: '每日复习',
        createdAt: DateTime(2099, 9, 1),
        isCompleted: true,
        completedAt: today.add(const Duration(hours: 12)),
      );
      final rule = ReminderRule(
        id: 'packaged-early-complete-rule',
        title: todo.title,
        targetType: 'todo',
        targetId: todo.id,
        scheduleType: 'daily',
        anchorTime: DateTime(2099, 9, 1, 18),
        endDate: today,
        advanceMinutes: const [0],
      );

      await SystemNotificationService.reconcile(
        rules: [rule],
        todos: [todo],
        events: const [],
        now: today.add(const Duration(hours: 12)),
      );

      expect(fake.scheduledTimes, isEmpty);
      expect(fake.shown, isEmpty);
      expect(occurrence.isAfter(today), isTrue);
    },
  );

  test('portable fallback uses the todo current opening time', () async {
    SharedPreferences.setMockInitialValues({});
    final fake = _FakeNotificationAdapter();
    SystemNotificationService.debugUseSchedulingAdapter(fake);
    SystemNotificationService.debugSetPortableWindows(true);
    try {
      final oldOpening = DateTime(2099, 9, 18, 9);
      final currentOpening = DateTime(2099, 9, 18, 10);
      final todo = TodoTask(
        id: 'opening-current',
        title: '完成 Quiz',
        createdAt: DateTime(2099, 9, 1),
        opensAt: currentOpening,
        deadline: DateTime(2099, 9, 18, 12),
      );
      final rule = ReminderRule(
        id: 'opening-current-rule',
        title: todo.title,
        targetType: 'todo',
        targetId: todo.id,
        anchorTime: oldOpening,
        advanceMinutes: const [0],
        note: '开放提醒',
      );

      final shown = await SystemNotificationService.runPortableRuntimeFallback(
        rules: [rule],
        allRules: [rule],
        todos: [todo],
        events: const [],
        now: currentOpening,
      );

      expect(shown, 1);
      expect(fake.shownBodies, ['现在开放，可以开始完成']);
    } finally {
      SystemNotificationService.debugSetPortableWindows(false);
    }
  });

  test(
    'packaged deadline reminder follows the todo current deadline',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeNotificationAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      final oldDeadline = DateTime(2099, 9, 18, 10);
      final currentDeadline = DateTime(2099, 9, 18, 11);
      final todo = TodoTask(
        id: 'deadline-current',
        title: '完成报告',
        createdAt: DateTime(2099, 9, 1),
        deadline: currentDeadline,
      );
      final staleRule = ReminderRule(
        id: 'deadline-current-rule',
        title: todo.title,
        targetType: 'todo',
        targetId: todo.id,
        anchorTime: oldDeadline,
        advanceMinutes: const [0],
        note: '作业截止前一小时提醒',
      );

      await SystemNotificationService.reconcile(
        rules: [staleRule],
        todos: [todo],
        events: const [],
        now: DateTime(2099, 9, 18, 9),
      );

      expect(fake.scheduledTimes, [currentDeadline]);
    },
  );

  test(
    'packaged opening reminder is suppressed after the todo deadline',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeNotificationAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      final opening = DateTime(2099, 9, 18, 10);
      final todo = TodoTask(
        id: 'opening-expired',
        title: '完成 Quiz',
        createdAt: DateTime(2099, 9, 1),
        opensAt: opening,
        deadline: opening.add(const Duration(minutes: 5)),
      );
      final rule = ReminderRule(
        id: 'opening-expired-rule',
        title: todo.title,
        targetType: 'todo',
        targetId: todo.id,
        anchorTime: opening,
        advanceMinutes: const [0],
        note: '开放提醒',
      );

      await SystemNotificationService.reconcile(
        rules: [rule],
        todos: [todo],
        events: const [],
        now: opening.add(const Duration(minutes: 10)),
      );

      expect(fake.scheduled, isEmpty);
      expect(fake.shown, isEmpty);
    },
  );

  test(
    'packaged opening reminder recovers while the todo is still actionable',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeNotificationAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      final opening = DateTime(2099, 9, 18, 10);
      final todo = TodoTask(
        id: 'opening-recovery',
        title: '补做 Quiz',
        createdAt: DateTime(2099, 9, 1),
        opensAt: opening,
        deadline: opening.add(const Duration(days: 2)),
      );
      final rule = ReminderRule(
        id: 'opening-recovery-rule',
        title: todo.title,
        targetType: 'todo',
        targetId: todo.id,
        anchorTime: opening,
        advanceMinutes: const [0],
        note: '开放提醒',
      );

      await SystemNotificationService.reconcile(
        rules: [rule],
        todos: [todo],
        events: const [],
        now: opening.add(const Duration(hours: 23)),
      );

      expect(fake.shown, hasLength(1));
      expect(fake.shownBodies, ['现在开放，可以开始完成']);
      expect(fake.scheduled, isEmpty);
    },
  );

  test(
    'packaged recovery coalesces late lead times for one occurrence',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeNotificationAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      final occurrence = DateTime(2099, 9, 18, 10);
      final rule = ReminderRule(
        id: 'packaged-coalesce',
        title: '考试',
        anchorTime: occurrence,
        advanceMinutes: const [30, 15, 0],
      );

      await SystemNotificationService.reconcile(
        rules: [rule],
        todos: const [],
        events: const [],
        now: DateTime(2099, 9, 18, 9, 50),
      );

      expect(fake.shown, hasLength(1));
      expect(fake.scheduledTimes, [occurrence]);
    },
  );

  test('packaged future lead times remain separately scheduled', () async {
    SharedPreferences.setMockInitialValues({});
    final fake = _FakeNotificationAdapter();
    SystemNotificationService.debugUseSchedulingAdapter(fake);
    final occurrence = DateTime(2099, 9, 18, 10);
    final rule = ReminderRule(
      id: 'packaged-future-leads',
      title: '考试',
      anchorTime: occurrence,
      advanceMinutes: const [30, 15, 0],
    );

    await SystemNotificationService.reconcile(
      rules: [rule],
      todos: const [],
      events: const [],
      now: DateTime(2099, 9, 18, 8),
    );

    expect(fake.shown, isEmpty);
    expect(fake.scheduledTimes, [
      DateTime(2099, 9, 18, 9, 30),
      DateTime(2099, 9, 18, 9, 45),
      occurrence,
    ]);
  });

  test(
    'custom todo validation has the same packaged and portable eligibility',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeNotificationAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      final now = DateTime(2099, 9, 18, 9);
      final reminderTime = DateTime(2099, 9, 18, 10);
      final validTodo = TodoTask(
        id: 'valid-custom-todo',
        title: '准备资料',
        createdAt: DateTime(2099, 9, 1),
      );
      final invalidTodo = TodoTask(
        id: 'invalid-custom-todo',
        title: '补充 Quiz 时间',
        taskKind: TaskKind.timed,
        createdAt: DateTime(2099, 9, 1),
      );
      final validRule = ReminderRule(
        id: 'valid-custom-rule',
        title: '准备资料',
        targetType: 'todo',
        targetId: validTodo.id,
        anchorTime: reminderTime,
        advanceMinutes: const [0],
        note: '自定义提醒',
      );
      final invalidRule = ReminderRule(
        id: 'invalid-custom-rule',
        title: '补充 Quiz 时间',
        targetType: 'todo',
        targetId: invalidTodo.id,
        anchorTime: reminderTime,
        advanceMinutes: const [0],
        note: '自定义提醒',
      );
      final invalidAutomaticRule = ReminderRule(
        id: 'invalid-automatic-rule',
        title: '补充 Quiz 时间',
        targetType: 'todo',
        targetId: invalidTodo.id,
        anchorTime: reminderTime,
        advanceMinutes: const [0],
        note: '事项提醒',
      );
      expect(validTodo.validationMessage, isNull);
      expect(invalidTodo.validationMessage, isNotNull);

      await SystemNotificationService.reconcile(
        rules: [validRule, invalidRule, invalidAutomaticRule],
        todos: [validTodo, invalidTodo],
        events: const [],
        now: now,
      );
      expect(fake.scheduledTimes, [reminderTime, reminderTime]);

      SystemNotificationService.debugSetPortableWindows(true);
      try {
        final shown =
            await SystemNotificationService.runPortableRuntimeFallback(
              rules: [validRule, invalidRule, invalidAutomaticRule],
              allRules: [validRule, invalidRule, invalidAutomaticRule],
              todos: [validTodo, invalidTodo],
              events: const [],
              now: reminderTime,
            );
        expect(shown, 2);
        expect(fake.shownBodies, ['提醒时间：9月18日 10:00', '提醒时间：9月18日 10:00']);
      } finally {
        SystemNotificationService.debugSetPortableWindows(false);
      }
    },
  );

  test('portable fallback drops snoozes for invalid todo targets', () async {
    SharedPreferences.setMockInitialValues({});
    final fake = _FakeNotificationAdapter();
    SystemNotificationService.debugUseSchedulingAdapter(fake);
    SystemNotificationService.debugSetPortableWindows(true);
    try {
      final before = DateTime.now();
      final anchor = DateTime(2099, 9, 18, 10);
      final completedTodo = TodoTask(
        id: 'completed-snooze',
        title: '已完成',
        createdAt: DateTime(2099, 9, 1),
        scheduledAt: anchor,
        isCompleted: true,
      );
      final archivedTodo = TodoTask(
        id: 'archived-snooze',
        title: '已归档',
        createdAt: DateTime(2099, 9, 1),
        scheduledAt: anchor,
        isArchived: true,
      );
      final missingRule = _snoozeRule(
        id: 'missing-snooze-rule',
        todoId: 'deleted-snooze',
      );
      final completedRule = _snoozeRule(
        id: 'completed-snooze-rule',
        todoId: completedTodo.id,
      );
      final archivedRule = _snoozeRule(
        id: 'archived-snooze-rule',
        todoId: archivedTodo.id,
      );
      final disabledRule = _snoozeRule(
        id: 'disabled-snooze-rule',
        todoId: 'disabled-snooze',
        status: 'disabled',
      );
      for (final rule in [
        missingRule,
        completedRule,
        archivedRule,
        disabledRule,
      ]) {
        await SystemNotificationService.snooze(
          title: rule.title,
          payload: SystemNotificationService.occurrencePayload(rule.id, anchor),
        );
      }

      final shown = await SystemNotificationService.runPortableRuntimeFallback(
        rules: [missingRule, completedRule, archivedRule],
        allRules: [missingRule, completedRule, archivedRule, disabledRule],
        todos: [completedTodo, archivedTodo],
        events: const [],
        now: before.add(const Duration(minutes: 16)),
      );

      expect(shown, 0);
      expect(fake.shown, isEmpty);
    } finally {
      SystemNotificationService.debugSetPortableWindows(false);
    }
  });

  test(
    'completed recurring todo only drops the current snoozed instance',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeNotificationAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      SystemNotificationService.debugSetPortableWindows(true);
      try {
        final before = DateTime.now();
        final today = DateTime(
          before.year,
          before.month,
          before.day,
          before.hour,
          before.minute,
        );
        final tomorrow = today.add(const Duration(days: 1));
        final todo = TodoTask(
          id: 'recurring-snooze',
          title: '每日复习',
          createdAt: today.subtract(const Duration(days: 3)),
          isCompleted: true,
        );
        final rule = ReminderRule(
          id: 'recurring-snooze-rule',
          title: todo.title,
          targetType: 'todo',
          targetId: todo.id,
          scheduleType: 'daily',
          anchorTime: today,
          advanceMinutes: const [0],
        );
        await SystemNotificationService.snooze(
          title: todo.title,
          payload: SystemNotificationService.occurrencePayload(rule.id, today),
        );
        await SystemNotificationService.snooze(
          title: todo.title,
          payload: SystemNotificationService.occurrencePayload(
            rule.id,
            tomorrow,
          ),
        );

        final shown =
            await SystemNotificationService.runPortableRuntimeFallback(
              rules: [rule],
              allRules: [rule],
              todos: [todo],
              events: const [],
              now: before.add(const Duration(minutes: 16)),
            );

        expect(shown, 1);
        expect(fake.shownPayloads.single, contains(tomorrow.toIso8601String()));
      } finally {
        SystemNotificationService.debugSetPortableWindows(false);
      }
    },
  );

  test('late runtime delivery states the real original time', () async {
    SharedPreferences.setMockInitialValues({});
    final fake = _FakeNotificationAdapter();
    SystemNotificationService.debugUseSchedulingAdapter(fake);
    SystemNotificationService.debugSetPortableWindows(true);
    try {
      final occurrence = DateTime(2099, 9, 18, 10);
      final rule = ReminderRule(
        id: 'late-event-rule',
        title: '迟到课程',
        targetType: 'event',
        anchorTime: occurrence,
        advanceMinutes: const [10],
      );

      final shown = await SystemNotificationService.runPortableRuntimeFallback(
        rules: [rule],
        allRules: [rule],
        todos: const [],
        events: const [],
        now: occurrence.add(const Duration(minutes: 5)),
      );

      expect(shown, 1);
      expect(fake.shownBodies, ['原定开始：9月18日 10:00']);
    } finally {
      SystemNotificationService.debugSetPortableWindows(false);
    }
  });

  test(
    'packaged reconcile cancels a snooze after its todo is completed',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fake = _FakeNotificationAdapter();
      SystemNotificationService.debugUseSchedulingAdapter(fake);
      final before = DateTime.now();
      final anchor = DateTime(2099, 9, 18, 10);
      final todo = TodoTask(
        id: 'package-completed-snooze',
        title: '已完成任务',
        createdAt: DateTime(2099, 9, 1),
        scheduledAt: anchor,
        isCompleted: false,
      );
      final rule = _snoozeRule(id: 'package-completed-rule', todoId: todo.id);
      final payload = SystemNotificationService.occurrencePayload(
        rule.id,
        anchor,
      );

      await SystemNotificationService.snooze(
        title: todo.title,
        payload: payload,
      );
      expect(fake.scheduled, hasLength(1));

      todo.isCompleted = true;
      await SystemNotificationService.reconcile(
        rules: [rule],
        todos: [todo],
        now: before.add(const Duration(minutes: 16)),
      );

      expect(fake.cancelled, contains(fake.scheduled.single));
    },
  );
}
