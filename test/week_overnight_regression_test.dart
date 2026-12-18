import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/recurrence_override.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/views/timeline/timeline_data.dart';

DateTime _localToday() {
  final local = DateTime.now().toLocal();
  return DateTime(local.year, local.month, local.day);
}

DateTime _localWeekStart() {
  final today = _localToday();
  return DateTime(today.year, today.month, today.day - (today.weekday - 1));
}

DateTime _at(DateTime day, int dayOffset, int hour, int minute) {
  return DateTime(day.year, day.month, day.day + dayOffset, hour, minute);
}

DiaryEntry _event(
  String id,
  DateTime start, {
  required int durationMinutes,
  bool isArchived = false,
}) {
  return DiaryEntry(
    id: id,
    content: id,
    timestamp: start,
    category: 'event',
    eventTime: start,
    durationMinutes: durationMinutes,
    isArchived: isArchived,
  );
}

void main() {
  test('weekly summary carries an overnight event into the next day', () {
    final weekStart = _localWeekStart();
    final start = _at(weekStart, 1, 23, 30);
    final overnight = _event('overnight', start, durationMinutes: 60);
    final rule = ReminderRule(
      id: 'overnight-rule',
      title: overnight.content,
      targetType: 'event',
      targetId: overnight.id,
      scheduleType: 'weekly',
      byDay: const [DateTime.monday],
      anchorTime: start,
    );

    final summary = buildWeekTimelineSummary(
      weekStart: weekStart,
      events: [overnight],
      todos: const [],
      rules: [rule],
    );

    expect(summary.days[1].events.map((event) => event.id), ['overnight']);
    expect(summary.days[2].events.map((event) => event.id), ['overnight']);
    expect(
      summary.days[2].items.single.endTime,
      start.add(const Duration(hours: 1)),
    );
  });

  test('an event ending exactly at midnight stays on its start day', () {
    final weekStart = _localWeekStart();
    final start = _at(weekStart, 1, 23, 30);
    final endsAtMidnight = _event(
      'ends-at-midnight',
      start,
      durationMinutes: 30,
    );

    final summary = buildWeekTimelineSummary(
      weekStart: weekStart,
      events: [endsAtMidnight],
      todos: const [],
      rules: const [],
    );

    expect(summary.days[1].events.map((event) => event.id), [
      'ends-at-midnight',
    ]);
    expect(summary.days[2].events, isEmpty);
  });

  test('archived and cleared events are not revived on the next day', () {
    final weekStart = _localWeekStart();
    final start = _at(weekStart, 1, 23, 30);
    final archived = _event(
      'archived-overnight',
      start,
      durationMinutes: 60,
      isArchived: true,
    );
    final cleared = DiaryEntry(
      id: 'cleared-overnight',
      content: 'cleared-overnight',
      timestamp: start,
      category: 'event',
      durationMinutes: 60,
    );

    final summary = buildWeekTimelineSummary(
      weekStart: weekStart,
      events: [archived, cleared],
      todos: const [],
      rules: const [],
    );

    expect(summary.days[2].events, isEmpty);
  });

  test('a skipped recurring source is not copied into the next day', () {
    final weekStart = _localWeekStart();
    final sourceDay = _at(weekStart, 1, 23, 30);
    final source = _event('skipped-overnight', sourceDay, durationMinutes: 60);
    final rule = ReminderRule(
      id: 'skipped-overnight-rule',
      title: source.content,
      targetType: 'event',
      targetId: source.id,
      scheduleType: 'daily',
      anchorTime: sourceDay,
      skipDates: [sourceDay],
    );

    final summary = buildWeekTimelineSummary(
      weekStart: weekStart,
      events: [source],
      todos: const [],
      rules: [rule],
    );

    expect(
      summary.days[2].events.where((event) => event.sortTime == sourceDay),
      isEmpty,
    );
  });

  test(
    'moved recurring occurrences do not duplicate the native projection',
    () {
      final weekStart = _localWeekStart();
      final sourceDay = _at(weekStart, 1, 23, 30);
      final movedTime = _at(weekStart, 2, 23, 30);
      final source = _event('moved-overnight', sourceDay, durationMinutes: 60);
      final rule = ReminderRule(
        id: 'moved-overnight-rule',
        title: source.content,
        targetType: 'event',
        targetId: source.id,
        scheduleType: 'daily',
        anchorTime: sourceDay,
        overrides: [
          RecurrenceOverride(originalDate: sourceDay, newTime: movedTime),
        ],
      );

      final summary = buildWeekTimelineSummary(
        weekStart: weekStart,
        events: [source],
        todos: const [],
        rules: [rule],
      );

      expect(summary.days[1].events, isEmpty);
      expect(summary.days[2].events, hasLength(1));
      expect(summary.days[2].events.single.sortTime, movedTime);
    },
  );

  test('weekly projection carries the previous Sunday into Monday', () {
    final weekStart = _localWeekStart();
    final sourceDay = _at(weekStart, -1, 23, 30);
    final source = _event('sunday-overnight', sourceDay, durationMinutes: 60);
    final rule = ReminderRule(
      id: 'sunday-overnight-rule',
      title: source.content,
      targetType: 'event',
      targetId: source.id,
      scheduleType: 'weekly',
      byDay: const [DateTime.sunday],
      anchorTime: sourceDay,
    );

    final summary = buildWeekTimelineSummary(
      weekStart: weekStart,
      events: [source],
      todos: const [],
      rules: [rule],
    );

    expect(summary.days.first.events, hasLength(1));
    expect(summary.days.first.events.single.sortTime, sourceDay);
  });
}
