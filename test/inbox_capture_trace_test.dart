import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/services/inbox_capture_trace_service.dart';

void main() {
  for (final outcome in [DiaryAddOutcome.aiFailed, DiaryAddOutcome.aiUpdated]) {
    test('draft capture reports actual state for $outcome', () {
      final entry = DiaryEntry(
        id: 'draft',
        content: '待办：回donor邮件',
        timestamp: DateTime(2026),
      );
      final trace = InboxCaptureTraceService.build(
        sourceText: entry.content,
        result: DiaryAddResult(
          outcome,
          entryId: entry.id,
          failureReason: '模型回复超时',
        ),
        entries: [entry],
        todos: [],
        notes: [],
        rules: [],
      );
      expect(trace.reply, contains('原文'));
      expect(trace.reply, isNot(contains('已记下')));
      expect(trace.items.single['type'], 'draft');
      if (outcome == DiaryAddOutcome.aiFailed) {
        expect(trace.reply, contains('模型回复超时'));
        expect(trace.activate, true);
      }
    });
  }
  final day = DateTime(2026, 9, 10, 11);
  DiaryEntry event(String id, DateTime time) => DiaryEntry(
    id: id,
    content: id,
    category: 'event',
    timestamp: day,
    eventTime: time,
    durationMinutes: 60,
  );
  test('a new event only warns about overlaps involving itself', () {
    final entry = event('new', day);
    final trace = InboxCaptureTraceService.build(
      sourceText: '新的安排',
      result: const DiaryAddResult(DiaryAddOutcome.aiUpdated, entryId: 'new'),
      entries: [
        entry,
        event('old-a', day.add(const Duration(hours: 3))),
        event('old-b', day.add(const Duration(hours: 3))),
      ],
      todos: [],
      notes: [],
      rules: [],
    );
    expect(trace.overlaps, isEmpty);
    expect(trace.activate, false);
    expect(trace.items.single['id'], 'new');
  });
  test(
    'a recurring course on capture day participates in the one-time warning',
    () {
      final source = event('course', day.subtract(const Duration(days: 7)));
      final trace = InboxCaptureTraceService.build(
        sourceText: '新的安排',
        result: const DiaryAddResult(DiaryAddOutcome.aiUpdated, entryId: 'new'),
        entries: [event('new', day), source],
        todos: [],
        notes: [],
        rules: [
          ReminderRule(
            id: 'weekly',
            title: '课程',
            targetType: 'event',
            targetId: source.id,
            anchorTime: source.eventTime,
            scheduleType: 'weekly',
            byDay: [day.weekday],
          ),
        ],
      );
      expect(trace.overlaps, hasLength(1));
      expect(trace.activate, true);
    },
  );
}
