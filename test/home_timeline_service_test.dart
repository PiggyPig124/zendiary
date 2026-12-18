import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/services/home_timeline_service.dart';

void main() {
  // Monday 2026-05-04 10:00
  final now = DateTime(2026, 5, 4, 10, 0);

  test('buckets overdue, today, tomorrow, thisWeek, nextWeek, unscheduled, and completedToday', () {
    final events = [
      DiaryEntry(
        id: 'ev-past',
        content: '早间晨跑',
        timestamp: now,
        category: 'event',
        eventTime: DateTime(2026, 5, 4, 7, 0),
        durationMinutes: 45,
      ),
      DiaryEntry(
        id: 'ev-in-progress',
        content: '高等数学课',
        timestamp: now,
        category: 'event',
        eventTime: DateTime(2026, 5, 4, 9, 30),
        durationMinutes: 90,
        location: 'A201',
      ),
      DiaryEntry(
        id: 'ev-later-today',
        content: '项目讨论',
        timestamp: now,
        category: 'event',
        eventTime: DateTime(2026, 5, 4, 15, 0),
        durationMinutes: 60,
      ),
      DiaryEntry(
        id: 'ev-tomorrow',
        content: '体育课',
        timestamp: now,
        category: 'event',
        eventTime: DateTime(2026, 5, 5, 10, 0),
      ),
    ];

    final tasks = [
      TodoTask(
        id: 'todo-overdue',
        title: '过期作业',
        createdAt: now.subtract(const Duration(days: 5)),
        deadline: DateTime(2026, 5, 2, 23, 59),
      ),
      TodoTask(
        id: 'todo-today-sched',
        title: '完成实验报告草稿',
        createdAt: now,
        scheduledAt: DateTime(2026, 5, 4, 13, 30),
        estimatedMinutes: 60,
      ),
      TodoTask(
        id: 'todo-tomorrow-window',
        title: 'CS1010 在线测验',
        createdAt: now,
        taskKind: TaskKind.timed,
        opensAt: DateTime(2026, 5, 5, 8, 0),
        deadline: DateTime(2026, 5, 5, 22, 0),
      ),
      TodoTask(
        id: 'todo-this-week',
        title: '提交本周周报',
        createdAt: now,
        deadline: DateTime(2026, 5, 7, 18, 0),
      ),
      TodoTask(
        id: 'todo-next-week',
        title: '下周组会展示',
        createdAt: now,
        deadline: DateTime(2026, 5, 12, 14, 0),
      ),
      TodoTask(
        id: 'todo-unscheduled',
        title: '整理书桌',
        createdAt: now,
      ),
      TodoTask(
        id: 'todo-done-today',
        title: '已提交的签字表',
        createdAt: now.subtract(const Duration(days: 1)),
        isCompleted: true,
        completedAt: DateTime(2026, 5, 4, 9, 15),
      ),
    ];

    final timeline = HomeTimelineService.build(
      tasks: tasks,
      events: events,
      rules: const <ReminderRule>[],
      now: now,
    );

    expect(timeline.overdue.map((t) => t.id), ['todo-overdue']);

    expect(timeline.today.map((e) => e.title).toList(), [
      '高等数学课',
      '完成实验报告草稿',
      '项目讨论',
    ]);
    expect(timeline.today.first.isInProgressAt(now), isTrue);
    expect(timeline.today.first.location, 'A201');
    expect(timeline.today[1].kind, HomeTimelineKind.scheduledTodo);

    expect(
      timeline.tomorrow.map((e) => (e.kind, e.title)).toList(),
      [
        (HomeTimelineKind.opening, 'CS1010 在线测验'),
        (HomeTimelineKind.event, '体育课'),
        (HomeTimelineKind.deadline, 'CS1010 在线测验'),
      ],
    );

    expect(timeline.thisWeek.map((e) => e.targetId), ['todo-this-week']);
    expect(timeline.nextWeek.map((e) => e.targetId), ['todo-next-week']);

    // Tasks scheduled on the timeline must not duplicate in unscheduled.
    expect(timeline.unscheduled.map((t) => t.id), ['todo-unscheduled']);
    expect(timeline.completedToday.map((t) => t.id), ['todo-done-today']);
  });

  test('sorts entries chronologically across kinds at the same timestamp', () {
    final sameTime = DateTime(2026, 5, 4, 14, 0);
    final timeline = HomeTimelineService.build(
      tasks: [
        TodoTask(
          id: 't-deadline',
          title: '截止事项',
          createdAt: now,
          deadline: sameTime,
        ),
        TodoTask(
          id: 't-sched',
          title: '计划事项',
          createdAt: now,
          scheduledAt: sameTime,
        ),
        TodoTask(
          id: 't-open',
          title: '开放事项',
          createdAt: now,
          opensAt: sameTime,
        ),
      ],
      events: [
        DiaryEntry(
          id: 'ev-same',
          content: '同步日程',
          timestamp: now,
          category: 'event',
          eventTime: sameTime,
        ),
      ],
      rules: const [],
      now: now,
    );

    expect(timeline.today.map((e) => e.kind).toList(), [
      HomeTimelineKind.event,
      HomeTimelineKind.scheduledTodo,
      HomeTimelineKind.opening,
      HomeTimelineKind.deadline,
    ]);
  });
}
