import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/services/course_update_service.dart';
import 'package:zendiary/services/local_data_service.dart';
import 'package:zendiary/services/system_notification_service.dart';
import 'package:zendiary/services/workspace_action_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ProviderContainer container;
  final now = DateTime(2026, 11, 14, 18);
  TodoTask task({bool completed = false}) => TodoTask(
    id: 'course-task',
    title: '[GE2262] Assignment 2',
    createdAt: now,
    isCompleted: completed,
    completedAt: completed ? now : null,
    deadline: DateTime(2026, 11, 16, 21),
    scheduledAt: now,
    context: TaskContext(
      course: 'GE2262',
      progress: '做到第 3 题',
      nextStep: '检查第 3 题',
      resources: const ['https://example.com/lecture.pdf'],
      informationStatus: InformationStatus.confirmed,
      verifiedAt: now,
      sourceUrl: 'https://example.com/assignment',
    ),
  );
  String update(Map<String, dynamic> fields) => jsonEncode({
    'updates': [
      {'id': 'course-task', ...fields},
    ],
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('zen-context-');
    Hive.init(directory.path);
    for (final name in LocalDataService.boxNames) {
      await Hive.openBox(name);
    }
    container = ProviderContainer();
  });
  tearDown(() async {
    container.dispose();
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test(
    'old records expose course and source without inventing verification',
    () {
      final legacy = task().toJson()..remove('context');
      legacy['subNotes'] = [
        '2026-11-11 复核：后续仍待发布；来源：https://example.com/course',
      ];
      final restored = TodoTask.fromJson(legacy);
      expect(restored.courseCode, 'GE2262');
      expect(restored.context.sourceUrl, 'https://example.com/course');
      expect(restored.context.informationStatus, InformationStatus.unverified);
      expect(restored.context.verifiedAt, isNull);
      expect(restored.deadline, task().deadline);
    },
  );

  test(
    'reviewed dates preserve completion, progress and personal scheduling',
    () {
      final before = task(completed: true);
      final change = CourseUpdateService.preview(
        update({
          'deadline': '2026-11-18T21:00:00',
          'verifiedAt': '2026-11-14T18:30:00',
        }),
        [before],
      ).single;
      final after = change.merge(before, now);
      expect(after.deadline, DateTime(2026, 11, 18, 21));
      expect(after.isCompleted, isTrue);
      expect(after.completedAt, now);
      expect(after.scheduledAt, before.scheduledAt);
      expect(after.context.progress, before.context.progress);
      expect(after.context.resources, before.context.resources);
      expect(after.context.changes.single, contains('截止时间'));
    },
  );

  test('updates cannot write completion or guess unknown task IDs', () {
    expect(
      () =>
          CourseUpdateService.preview(update({'isCompleted': false}), [task()]),
      throwsFormatException,
    );
    expect(
      () => CourseUpdateService.preview(
        jsonEncode({
          'updates': [
            {'id': 'missing', 'title': 'something'},
          ],
        }),
        [task()],
      ),
      throwsFormatException,
    );
    expect(
      () => CourseUpdateService.preview(
        jsonEncode({
          'updates': [
            {'id': 'course-task', 'sourceNote': 'a'},
            {'id': 'course-task', 'sourceNote': 'b'},
          ],
        }),
        [task()],
      ),
      throwsFormatException,
    );
  });

  test('confirmed changed facts need fresh verification and a source', () {
    expect(
      () => CourseUpdateService.preview(
        update({'deadline': '2026-11-18T21:00:00'}),
        [task()],
      ),
      throwsFormatException,
    );
    expect(
      () => CourseUpdateService.preview(
        update({'sourceUrl': 'javascript:bad()'}),
        [task()],
      ),
      throwsFormatException,
    );
    expect(
      () => CourseUpdateService.preview(
        update({'informationStatus': 'invented'}),
        [task()],
      ),
      throwsFormatException,
    );
    expect(
      () => CourseUpdateService.preview(update({'deadline': 'not-a-date'}), [
        task(),
      ]),
      throwsFormatException,
    );
  });

  test(
    'preview detects fact conflicts and merges concurrent personal progress',
    () {
      final before = task();
      final change = CourseUpdateService.preview(
        update({
          'deadline': '2026-11-18T21:00:00',
          'informationStatus': 'tentative',
        }),
        [before],
      ).single;
      expect(
        change.conflictsWith(before.copyWith(deadline: DateTime(2026, 11, 19))),
        isTrue,
      );
      final latest = before.copyWith(
        context: before.context.copyWith(progress: '第 4 题完成'),
      );
      expect(change.conflictsWith(latest), isFalse);
      expect(change.merge(latest, now).context.progress, '第 4 题完成');
    },
  );

  test('date removal and invalid opening ranges are explicit', () {
    final before = task();
    final after = CourseUpdateService.preview(
      update({'deadline': null, 'informationStatus': 'awaiting'}),
      [before],
    ).single.merge(before, now);
    expect(after.deadline, isNull);
    expect(after.context.informationStatus, InformationStatus.awaiting);
    expect(
      () => CourseUpdateService.preview(
        update({
          'opensAt': '2026-12-01T21:00:00',
          'informationStatus': 'unverified',
        }),
        [before],
      ),
      throwsFormatException,
    );
  });

  test(
    'context survives title edits, timing edits and local-store restart',
    () async {
      await Hive.box(
        DBService.todoBoxName,
      ).put('course-task', task(completed: true).toJson());
      final notifier = container.read(todoListProvider.notifier);
      notifier.editTitle('course-task', '[GE2262] Assignment 2 revised');
      notifier.setDeadline('course-task', DateTime(2026, 11, 18, 21));
      notifier.setTags('course-task', ['课程']);
      notifier.setMonthVisibility('course-task', false);
      final edited = container.read(todoListProvider).single;
      expect(edited.context.informationStatus, InformationStatus.unverified);
      expect(edited.context.verifiedAt, isNull);
      expect(edited.context.progress, '做到第 3 题');
      expect(edited.completedAt, now);
      await Hive.box(DBService.todoBoxName).flush();
      container.dispose();
      await Hive.close();
      for (final name in LocalDataService.boxNames) {
        await Hive.openBox(name);
      }
      container = ProviderContainer();
      final restored = container.read(todoListProvider).single;
      expect(restored.context.resources, ['https://example.com/lecture.pdf']);
      expect(restored.completedAt, now);
    },
  );

  test(
    'JSON backup restores context and keeps completion timestamps',
    () async {
      await Hive.box(
        DBService.todoBoxName,
      ).put('course-task', task(completed: true).toJson());
      final file = await LocalDataService.exportBackup(
        backupDirectory: directory,
      );
      await Hive.box(DBService.todoBoxName).clear();
      await LocalDataService.importBackupFile(file.path);
      final restored = TodoTask.fromJson(
        Hive.box(DBService.todoBoxName).get('course-task') as Map,
      );
      expect(restored.context.nextStep, '检查第 3 题');
      expect(restored.context.verifiedAt, now);
      expect(restored.completedAt, now);
    },
  );

  test(
    'assistant progress edits use the same persisted context and undo',
    () async {
      await Hive.box(DBService.todoBoxName).put('course-task', task().toJson());
      final service = container.read(workspaceActionServiceProvider);
      final result = await service.execute('update_item', {
        'type': 'todo',
        'id': 'course-task',
        'progress': '完成第 4 题',
        'nextStep': '检查答案',
      });
      expect(result['ok'], isTrue, reason: result.toString());
      expect(
        container.read(todoListProvider).single.context.progress,
        '完成第 4 题',
      );
      expect(
        container.read(todoListProvider).single.context.sourceUrl,
        task().context.sourceUrl,
      );
      expect(
        container.read(todoListProvider).single.context.informationStatus,
        InformationStatus.confirmed,
      );
      final undone = await service.undo(result['changeId'] as String);
      expect(undone['ok'], isTrue);
      expect(
        container.read(todoListProvider).single.context.progress,
        '做到第 3 题',
      );
    },
  );

  test(
    'preview shows actual advance time and follows source deadline edits',
    () {
      final todo = task();
      final rule = ReminderRule(
        id: 'due',
        title: todo.title,
        targetType: 'todo',
        targetId: todo.id,
        anchorTime: DateTime(2026, 11, 15),
        advanceMinutes: [60],
        note: '作业截止前一小时提醒',
      );
      final preview = SystemNotificationService.preview(
        rules: [rule],
        todos: [todo],
        events: [],
        from: now,
        targetType: 'todo',
        targetId: todo.id,
      );
      expect(
        preview.single.triggerAt,
        todo.deadline!.subtract(const Duration(hours: 1)),
      );
      expect(
        SystemNotificationService.preview(
          rules: [rule],
          todos: [todo.copyWith(isCompleted: true)],
          events: [],
          from: now,
        ),
        isEmpty,
      );
      expect(
        SystemNotificationService.preview(
          rules: [rule.copyWith(status: 'paused')],
          todos: [todo],
          events: [],
          from: now,
        ),
        isEmpty,
      );
    },
  );
}
