import 'dart:io';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/services/local_data_service.dart';
import 'package:zendiary/services/today_list_service.dart';
import 'package:zendiary/services/pending_confirmation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ProviderContainer container;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('zen-student-handoff-');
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
    'offline capture survives restart and preserves attention dates',
    () async {
      final capturedAt = DateTime.now();
      final diary = container.read(allEntriesProvider.notifier);
      await diary.addEntry('整理课堂笔记');
      await diary.addEntry('明天复习线性代数');

      container.dispose();
      await Hive.close();
      for (final name in LocalDataService.boxNames) {
        await Hive.openBox(name);
      }
      container = ProviderContainer();

      final todos = container.read(todoListProvider);
      expect(todos, hasLength(2));
      expect(
        container.read(allEntriesProvider).map((entry) => entry.content),
        containsAll(['整理课堂笔记', '明天复习线性代数']),
      );
      final today = TodayListService.build(now: capturedAt, todos: todos);
      expect(today.actionable.single.title, contains('整理课堂笔记'));
      expect(today.later.single.title, contains('复习线性代数'));
      expect(Hive.box(DBService.todoBoxName).length, 2);
    },
  );

  test(
    'a reminder without a clock remains recoverable after restart',
    () async {
      await container.read(allEntriesProvider.notifier).addEntry('提醒我归还图书');
      expect(PendingConfirmationService.loadAll(), hasLength(1));
      container.dispose();
      await Hive.close();
      for (final name in LocalDataService.boxNames) {
        await Hive.openBox(name);
      }
      container = ProviderContainer();
      final pending = PendingConfirmationService.loadAll().single;
      expect(pending.entry.content, '提醒我归还图书');
      expect(pending.intent.reminder.requiresConfirmation, isTrue);
      expect(pending.intent.scheduledAt, isNull);
      expect(Hive.box(DBService.reminderRuleBoxName).isEmpty, isTrue);
    },
  );

  test('completion day survives edits and reopening the local store', () async {
    final notifier = container.read(todoListProvider.notifier);
    final todo = notifier.addTodo('整理实验记录');
    notifier.completeTodos([todo.id], completed: true);
    final completedAt = container.read(todoListProvider).single.completedAt;
    expect(completedAt, isNotNull);
    notifier.editTitle(todo.id, '整理好的实验记录');
    await Hive.box(DBService.todoBoxName).flush();
    container.dispose();
    await Hive.close();
    for (final name in LocalDataService.boxNames) {
      await Hive.openBox(name);
    }
    container = ProviderContainer();
    final restored = container.read(todoListProvider).single;
    expect(restored.completedAt, completedAt);
    expect(
      TodayListService.build(
        todos: [restored],
        now: completedAt!,
      ).completedOn(completedAt).single.id,
      todo.id,
    );
    container.read(todoListProvider.notifier).toggleTodo(todo.id);
    expect(container.read(todoListProvider).single.completedAt, isNull);
  });

  test(
    'malformed later backup section does not overwrite earlier local edits',
    () async {
      final diary = Hive.box(DBService.diaryBoxName);
      await diary.put('edited', {'content': '我刚刚调整的内容'});
      final file = File('${directory.path}/broken-backup.json');
      await file.writeAsString(
        jsonEncode({
          'app': 'ZenDiary',
          'boxes': {
            DBService.diaryBoxName: {
              'edited': {'content': '旧内容'},
            },
            DBService.reminderRuleBoxName: ['invalid section'],
          },
        }),
      );
      await expectLater(
        LocalDataService.importBackupFile(file.path),
        throwsFormatException,
      );
      expect(diary.get('edited')['content'], '我刚刚调整的内容');
    },
  );

  test(
    'backup file restores edited completion after closing and reopening storage',
    () async {
      final notifier = container.read(todoListProvider.notifier);
      final task = notifier.addTodo('原来的标题');
      notifier.completeTodos([task.id], completed: true);
      notifier.editTitle(task.id, '我调整后的标题');
      final expected = container.read(todoListProvider).single.toJson();
      final backup = await LocalDataService.exportBackup(
        backupDirectory: Directory('${directory.path}/exports'),
      );
      container.dispose();
      for (final name in LocalDataService.boxNames) {
        await Hive.box(name).clear();
      }
      await LocalDataService.importBackupFile(backup.path);
      await Hive.close();
      for (final name in LocalDataService.boxNames) {
        await Hive.openBox(name);
      }
      container = ProviderContainer();
      expect(container.read(todoListProvider).single.toJson(), expected);
    },
  );

  test(
    'explicit null backup section is rejected before importing any records',
    () async {
      final file = File('${directory.path}/null-section.json');
      await file.writeAsString(
        jsonEncode({
          'app': 'ZenDiary',
          'boxes': {
            DBService.diaryBoxName: {
              'new': {'content': '不应导入'},
            },
            DBService.todoBoxName: null,
          },
        }),
      );
      await expectLater(
        LocalDataService.importBackupFile(file.path),
        throwsFormatException,
      );
      expect(Hive.box(DBService.diaryBoxName).isEmpty, isTrue);
    },
  );
}
