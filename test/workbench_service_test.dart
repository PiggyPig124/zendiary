import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/services/workbench_service.dart';

void main() {
  final now = DateTime(2026, 11, 14, 21);
  test(
    'ongoing projects stay visible independently from a today or tomorrow deadline',
    () {
      final project = TodoTask(
        id: 'project',
        title: '[CS2115] Final Project',
        createdAt: now,
        taskKind: TaskKind.preparation,
        attentionDate: DateTime(2026, 11, 2),
        deadline: DateTime(2026, 12, 1),
      );
      final personal = TodoTask(id: 'personal', title: '申请实验室', createdAt: now);
      final serialized = jsonEncode([project.toJson(), personal.toJson()]);
      final model = WorkbenchService.build(
        tasks: [project, personal],
        events: [],
        rules: [],
        now: now,
      );
      expect(model.groups.map((group) => group.label), ['CS2115', '生活与其他']);
      expect(model.groups.first.tasks.single.id, 'project');
      expect(jsonEncode([project.toJson(), personal.toJson()]), serialized);
    },
  );

  test(
    'completed work leaves ongoing groups and milestones but keeps its completion record',
    () {
      final done = TodoTask(
        id: 'done',
        title: '[GE2262] Assignment 2',
        createdAt: now,
        deadline: now.add(const Duration(hours: 1)),
        isCompleted: true,
        completedAt: now,
      );
      final model = WorkbenchService.build(
        tasks: [done],
        events: [],
        rules: [],
        now: now,
      );
      expect(model.groups, isEmpty);
      expect(model.milestones, isEmpty);
      expect(model.list.completedOn(now).single.id, 'done');
      expect(done.completedAt, now);
    },
  );

  test(
    'not-yet-open and later tasks retain separate access and known time points',
    () {
      final locked = TodoTask(
        id: 'locked',
        title: '[GE2262] Quiz 4',
        createdAt: now,
        taskKind: TaskKind.timed,
        opensAt: now.add(const Duration(days: 6)),
        deadline: now.add(const Duration(days: 8)),
      );
      final later = TodoTask(
        id: 'later',
        title: '准备证件',
        createdAt: now,
        attentionDate: now.add(const Duration(days: 10)),
        deadline: now.add(const Duration(days: 11)),
      );
      final model = WorkbenchService.build(
        tasks: [locked, later],
        events: [],
        rules: [],
        now: now,
      );
      expect(model.groups, isEmpty);
      expect(model.list.upcoming.single.id, 'locked');
      expect(model.list.later.single.id, 'later');
      expect(model.milestones.map((point) => point.task.id), [
        'locked',
        'locked',
        'later',
      ]);
    },
  );

  test(
    'a passed event with no duration is not described as the current arrangement',
    () {
      final event = DiaryEntry(
        id: 'old',
        content: '去 SIE',
        category: 'event',
        timestamp: now,
        eventTime: now.subtract(const Duration(hours: 3)),
      );
      final model = WorkbenchService.build(
        tasks: [],
        events: [event],
        rules: [],
        now: now,
      );
      expect(model.schedule.current, isEmpty);
      expect(model.schedule.next, isEmpty);
    },
  );
}
