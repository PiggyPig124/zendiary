import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/recurrence_override.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/services/agenda_query_service.dart';

void main() {
  DateTime at(int day, [int hour = 9, int minute = 0]) =>
      DateTime(2026, 9, day, hour, minute);

  DiaryEntry event(String id, String title, DateTime time) => DiaryEntry(
    id: id,
    content: title,
    timestamp: time,
    category: 'event',
    eventTime: time,
    durationMinutes: 50,
    location: 'YEUNG B5-211',
  );

  ReminderRule weekly(
    String id,
    String eventId,
    DateTime anchor, {
    List<RecurrenceOverride> overrides = const [],
    List<DateTime> skipDates = const [],
  }) => ReminderRule(
    id: id,
    title: eventId,
    targetType: 'event',
    targetId: eventId,
    anchorTime: anchor,
    scheduleType: 'weekly',
    byDay: [anchor.weekday],
    overrides: overrides,
    skipDates: skipDates,
  );

  test(
    'skips a completed lecture and returns the next tutorial occurrence',
    () {
      final lecture = event(
        'lecture',
        '[GE2262-C01] Business Statistics · Lecture',
        at(7, 9),
      );
      final tutorial = event(
        'tutorial',
        '[GE2262-T01] Business Statistics · Tutorial',
        at(7, 10),
      );
      final result = AgendaQueryService.queryNextClass(
        now: at(14, 8),
        events: [lecture, tutorial],
        rules: [
          weekly(
            'lecture-rule',
            lecture.id,
            lecture.eventTime!,
            overrides: [
              RecurrenceOverride(originalDate: at(14), isCompleted: true),
            ],
          ),
          weekly('tutorial-rule', tutorial.id, tutorial.eventTime!),
        ],
      );

      expect(result['status'], 'found');
      expect(result['ambiguous'], isFalse);
      final item = ((result['items'] as List).single as Map);
      expect(item['sourceId'], tutorial.id);
      expect(item['occurrenceTime'], at(14, 10).toIso8601String());
      expect(item['sourceType'], 'event');

      final nextWeek = AgendaQueryService.queryNextClass(
        now: at(21, 8),
        events: [lecture, tutorial],
        rules: [
          weekly(
            'lecture-rule',
            lecture.id,
            lecture.eventTime!,
            overrides: [
              RecurrenceOverride(originalDate: at(14), isCompleted: true),
            ],
          ),
          weekly('tutorial-rule', tutorial.id, tutorial.eventTime!),
        ],
      );
      expect((nextWeek['items'] as List).single['sourceId'], lecture.id);
    },
  );

  test(
    'returns same-time classes as ambiguous and ignores reminder-only rows',
    () {
      final first = event(
        'first',
        '[CS2115-C01] Computer Organization · Lecture',
        at(14, 11),
      );
      final second = event(
        'second',
        '[CS2310-L01] Computer Programming · Lab',
        at(14, 11),
      );
      final unrelated = event('unrelated', '医生预约', at(14, 12));
      final result = AgendaQueryService.queryNextClass(
        now: at(14, 8),
        events: [first, second, unrelated],
        rules: [
          ReminderRule(
            id: 'first-rule',
            title: first.content,
            targetType: 'event',
            targetId: first.id,
            anchorTime: first.eventTime,
          ),
          ReminderRule(
            id: 'second-rule',
            title: second.content,
            targetType: 'event',
            targetId: second.id,
            anchorTime: second.eventTime,
          ),
          ReminderRule(
            id: 'reminder-only',
            title: '提醒我参加 Lecture',
            targetType: 'standalone',
            anchorTime: at(14, 9),
          ),
        ],
      );

      expect(result['status'], 'ambiguous');
      expect(result['ambiguous'], isTrue);
      final items = (result['items'] as List).cast<Map>();
      expect(items.map((item) => item['sourceId']).toSet(), {
        first.id,
        second.id,
      });
    },
  );

  test(
    'reschedules and skips occurrences, while no class today stays empty',
    () {
      final course = event(
        'course',
        '[GE2262-T01] Business Statistics · Tutorial',
        at(7, 10),
      );
      final moved = AgendaQueryService.queryNextClass(
        now: at(14, 8),
        events: [course],
        rules: [
          weekly(
            'course-rule',
            course.id,
            course.eventTime!,
            overrides: [
              RecurrenceOverride(originalDate: at(14), newTime: at(14, 13)),
            ],
          ),
        ],
      );
      expect(
        (moved['items'] as List).single['occurrenceTime'],
        at(14, 13).toIso8601String(),
      );

      final empty = AgendaQueryService.queryNextClass(
        now: at(15, 8),
        events: [course],
        rules: [
          weekly(
            'course-rule',
            course.id,
            course.eventTime!,
            skipDates: [at(15)],
          ),
        ],
      );
      expect(empty['status'], 'empty');
      expect(empty['items'], isEmpty);
    },
  );
}
