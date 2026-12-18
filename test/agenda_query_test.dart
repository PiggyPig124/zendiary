import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/recurrence_override.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/services/agenda_query_service.dart';

void main() {
  DateTime at(int day, [int hour = 9, int minute = 0]) =>
      DateTime(2026, 9, day, hour, minute);

  test('returns all todo date fields, excludes end boundary, and pages', () {
    final dated = TodoTask(
      id: 'todo-dated',
      title: '四个日期字段',
      createdAt: at(1),
      deadline: at(10, 18),
      opensAt: at(11, 8),
      scheduledAt: at(12, 14),
      attentionDate: at(13),
    );
    final endBoundary = TodoTask(
      id: 'todo-boundary',
      title: '终点不包含',
      createdAt: at(1),
      deadline: at(14),
    );
    final undated = TodoTask(
      id: 'todo-undated',
      title: '以后再安排',
      createdAt: at(1),
    );

    final first = AgendaQueryService.query(
      startDate: at(10),
      endDate: at(14),
      todos: [dated, endBoundary, undated],
      events: const [],
      rules: const [],
      limit: 2,
    );
    expect(first['total'], 4);
    expect(first['hasMore'], isTrue);
    expect(first['nextOffset'], 2);
    expect(first['undatedTodoCount'], 1);
    final firstItems = (first['items'] as List).cast<Map>();
    expect(firstItems, hasLength(2));
    expect(firstItems.every((item) => item['sourceType'] == 'todo'), isTrue);
    expect(
      firstItems.every(
        (item) =>
            item['matchedField'] != 'deadline' ||
            item['sourceId'] != 'todo-boundary',
      ),
      isTrue,
    );

    final second = AgendaQueryService.query(
      startDate: at(10),
      endDate: at(14),
      todos: [dated, endBoundary, undated],
      events: const [],
      rules: const [],
      offset: 2,
      limit: 30,
    );
    final fields = (second['items'] as List)
        .cast<Map>()
        .map((item) => item['matchedField'])
        .toSet();
    expect(fields, {'scheduledAt', 'attentionDate'});
  });

  test('projects recurring event occurrences with skip and overrides', () {
    final event = DiaryEntry(
      id: 'event-course',
      content: 'CB2100 Midterm',
      timestamp: at(1),
      category: 'event',
      eventTime: at(1, 10),
      durationMinutes: 60,
      location: 'CB2100',
      aiSummary: '课程大纲确定：2026-10-11 10:00–12:00',
    );
    final rule = ReminderRule(
      id: 'course-rule',
      title: event.content,
      targetType: 'event',
      targetId: event.id,
      anchorTime: at(1, 10),
      scheduleType: 'weekly',
      byDay: const [1],
      skipDates: [at(7)],
      overrides: [
        RecurrenceOverride(
          originalDate: at(14),
          newTime: at(15, 11),
          newDurationMinutes: 90,
          newContent: 'CB2100 Midterm (调课)',
          newLocation: '新教室',
          isCompleted: true,
        ),
      ],
    );

    final result = AgendaQueryService.query(
      startDate: at(13),
      endDate: at(20),
      events: [event],
      todos: const [],
      rules: [rule],
    );
    final items = (result['items'] as List).cast<Map>();
    expect(items, hasLength(1));
    expect(items.single['sourceId'], event.id);
    expect(items.single['occurrenceTime'], at(15, 11).toIso8601String());
    expect(items.single['title'], 'CB2100 Midterm (调课)');
    expect(items.single['location'], '新教室');
    expect(items.single['status'], 'completed');
    expect(items.single['endTime'], at(15, 12, 30).toIso8601String());
    expect(items.single['summary'], contains('课程大纲确定'));
  });

  test('does not revive a recurring source anchor that is skipped', () {
    final event = DiaryEntry(
      id: 'event-skipped-anchor',
      content: '停课课程',
      timestamp: at(1),
      category: 'event',
      eventTime: at(7, 10),
      durationMinutes: 60,
    );
    final rule = ReminderRule(
      id: 'skipped-anchor-rule',
      title: event.content,
      targetType: 'event',
      targetId: event.id,
      anchorTime: at(7, 10),
      scheduleType: 'weekly',
      byDay: const [1],
      skipDates: [at(7)],
    );

    final result = AgendaQueryService.query(
      startDate: at(7),
      endDate: at(8),
      events: [event],
      todos: const [],
      rules: [rule],
    );
    expect(result['items'], isEmpty);
  });

  test(
    'returns completion metadata without carrying a recurring todo into its next date',
    () {
      final todo = TodoTask(
        id: 'recurring-todo',
        title: '复习例行任务',
        createdAt: at(1),
        isCompleted: true,
        completedAt: at(10, 20),
        deadline: at(17, 20),
      );
      final rule = ReminderRule(
        id: 'recurring-todo-rule',
        title: todo.title,
        targetType: 'todo',
        targetId: todo.id,
        anchorTime: at(3, 20),
        scheduleType: 'weekly',
        byDay: const [4],
      );

      final result = AgendaQueryService.query(
        startDate: at(17),
        endDate: at(18),
        todos: [todo],
        events: const [],
        rules: [rule],
      );
      final item = (result['items'] as List).single as Map;
      expect(item['completionScope'], 'occurrence');
      expect(item['scopeDate'], '2026-09-17');
      expect(item['isCompleted'], isFalse);
      expect(item['completedAt'], isNull);
    },
  );

  test(
    'keeps source event completion separate from recurring occurrence completion',
    () {
      final event = DiaryEntry(
        id: 'recurring-event',
        content: '每周课程',
        timestamp: at(3, 10),
        category: 'event',
        eventTime: at(3, 10),
        isCompleted: true,
      );
      final rule = ReminderRule(
        id: 'recurring-event-rule',
        title: event.content,
        targetType: 'event',
        targetId: event.id,
        anchorTime: at(3, 10),
        scheduleType: 'weekly',
        byDay: const [4],
        overrides: [
          RecurrenceOverride(
            originalDate: at(10),
            isCompleted: true,
            completedAt: at(10, 11),
          ),
        ],
      );

      final result = AgendaQueryService.query(
        startDate: at(10),
        endDate: at(25),
        todos: const [],
        events: [event],
        rules: [rule],
      );
      final items = (result['items'] as List).cast<Map>();
      final completed = items.singleWhere(
        (item) =>
            item['sourceType'] == 'event' && item['scopeDate'] == '2026-09-10',
      );
      final next = items.singleWhere(
        (item) =>
            item['sourceType'] == 'event' && item['scopeDate'] == '2026-09-17',
      );
      expect(completed['completionScope'], 'occurrence');
      expect(completed['isCompleted'], isTrue);
      expect(completed['completedAt'], at(10, 11).toIso8601String());
      expect(next['completionScope'], 'occurrence');
      expect(next['isCompleted'], isFalse);
      expect(next['completedAt'], isNull);
    },
  );

  test('does not invent a date for a legacy recurring todo completion', () {
    final todo = TodoTask(
      id: 'legacy-recurring-todo',
      title: '旧例行任务',
      createdAt: at(1),
      isCompleted: true,
      deadline: at(17, 20),
    );
    final rule = ReminderRule(
      id: 'legacy-recurring-rule',
      title: todo.title,
      targetType: 'todo',
      targetId: todo.id,
      anchorTime: at(3, 20),
      scheduleType: 'weekly',
      byDay: const [4],
    );

    final result = AgendaQueryService.query(
      startDate: at(17),
      endDate: at(18),
      todos: [todo],
      events: const [],
      rules: [rule],
    );
    final item = (result['items'] as List).single as Map;
    expect(item['completionScope'], 'occurrence');
    expect(item['scopeDate'], '2026-09-17');
    expect(item['isCompleted'], isNull);
    expect(item['completedAt'], isNull);
    final undone = AgendaQueryService.query(
      startDate: at(17),
      endDate: at(18),
      todos: [todo.copyWith(isCompleted: false)],
      events: const [],
      rules: [rule],
    );
    final undoneItem = (undone['items'] as List).cast<Map>().singleWhere(
      (item) => item['matchedField'] == 'deadline',
    );
    expect(undoneItem['isCompleted'], false);
    expect(undoneItem['completedAt'], isNull);
  });

  test('includes an event that crosses the query start by duration', () {
    final event = DiaryEntry(
      id: 'event-overnight',
      content: '跨午夜活动',
      timestamp: at(1),
      category: 'event',
      eventTime: at(9, 23, 30),
      durationMinutes: 120,
    );

    final result = AgendaQueryService.query(
      startDate: DateTime(2026, 9, 10),
      endDate: DateTime(2026, 9, 11),
      events: [event],
      todos: const [],
      rules: const [],
    );
    final item = (result['items'] as List).single as Map;
    expect(item['sourceId'], event.id);
    expect(item['occurrenceTime'], at(9, 23, 30).toIso8601String());
    expect(item['endTime'], at(10, 1, 30).toIso8601String());
  });

  test(
    'reports actual reminder trigger time for standalone and linked rules',
    () {
      final event = DiaryEntry(
        id: 'event-linked',
        content: '复习课',
        timestamp: at(1),
        category: 'event',
        eventTime: at(1, 10),
        location: 'B5211',
      );
      final linkedRule = ReminderRule(
        id: 'linked-rule',
        title: '复习课',
        targetType: 'event',
        targetId: event.id,
        anchorTime: at(1, 10),
        scheduleType: 'weekly',
        byDay: const [1],
        advanceMinutes: const [60],
      );
      final standalone = ReminderRule(
        id: 'standalone-rule',
        title: '带资料',
        targetType: 'standalone',
        anchorTime: at(14, 10),
        advanceMinutes: const [60],
      );

      final result = AgendaQueryService.query(
        startDate: at(14),
        endDate: at(15),
        events: [event],
        todos: const [],
        rules: [linkedRule, standalone],
      );
      final items = (result['items'] as List).cast<Map>();
      final reminders = items.where((item) => item['sourceType'] == 'reminder');
      expect(reminders, hasLength(2));
      expect(
        reminders.every((item) => item['matchedField'] == 'triggerTime'),
        isTrue,
      );
      expect(
        reminders.every(
          (item) => item['occurrenceTime'] == at(14, 9).toIso8601String(),
        ),
        isTrue,
      );
      expect(reminders.map((item) => item['reminderOccurrenceTime']).toSet(), {
        at(14, 10).toIso8601String(),
      });
    },
  );

  test('rejects reversed and overlong ranges', () {
    expect(
      () => AgendaQueryService.query(
        startDate: at(10),
        endDate: at(9),
        events: const [],
        todos: const [],
        rules: const [],
      ),
      throwsArgumentError,
    );
    expect(
      () => AgendaQueryService.query(
        startDate: at(1),
        endDate: at(64),
        events: const [],
        todos: const [],
        rules: const [],
      ),
      throwsArgumentError,
    );
  });
}
