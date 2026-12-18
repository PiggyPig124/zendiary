import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/models/notebook_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/notebook_provider.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/services/workspace_action_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'zendiary-workspace-actions-',
    );
    Hive.init(directory.path);
    await Hive.openBox(DBService.settingsBoxName);
    await Hive.openBox(DBService.diaryBoxName);
    await Hive.openBox(DBService.todoBoxName);
    await Hive.openBox(DBService.noteBoxName);
    await Hive.openBox(DBService.reminderRuleBoxName);
  });

  tearDown(() async {
    await Hive.close();
    if (directory.existsSync()) await directory.delete(recursive: true);
  });

  test('CRUD survives a restart and returns the real id', () async {
    final container = ProviderContainer();
    final service = container.read(workspaceActionServiceProvider);
    final created = await service.execute('create_item', {
      'type': 'todo',
      'title': '准备演示',
      'scheduledAt': '2026-09-09T19:00:00+08:00',
      'tags': ['学校'],
    });
    expect(created['ok'], isTrue);
    final id = (created['data'] as Map)['id'] as String;

    final updated = await service.execute('update_item', {
      'type': 'todo',
      'id': id,
      'deadline': '2026-09-12T23:59:00+08:00',
    });
    expect(updated['ok'], isTrue);
    container.dispose();
    await Hive.close();
    await Hive.openBox(DBService.settingsBoxName);
    await Hive.openBox(DBService.diaryBoxName);
    await Hive.openBox(DBService.todoBoxName);
    await Hive.openBox(DBService.noteBoxName);
    await Hive.openBox(DBService.reminderRuleBoxName);

    final restored = ProviderContainer();
    addTearDown(restored.dispose);
    final read = await restored.read(workspaceActionServiceProvider).execute(
      'get_item',
      {'type': 'todo', 'id': id},
    );
    expect(read['ok'], isTrue);
    expect((read['data'] as Map)['deadline'], contains('2026-09-12'));
    expect((read['data'] as Map)['tags'], ['学校']);
  });

  test(
    'explicit null clears optional fields and unknown input is rejected',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(workspaceActionServiceProvider);
      final created = await service.execute('create_item', {
        'type': 'todo',
        'title': '清理字段',
        'scheduledAt': '2026-09-09T19:00:00+08:00',
        'deadline': '2026-09-10T23:00:00+08:00',
      });
      final id = (created['data'] as Map)['id'] as String;
      final cleared = await service.execute('update_item', {
        'type': 'todo',
        'id': id,
        'scheduledAt': null,
        'deadline': null,
      });
      expect(cleared['ok'], isTrue);
      expect((cleared['data'] as Map)['scheduledAt'], isNull);
      expect((cleared['data'] as Map)['deadline'], isNull);

      final badField = await service.execute('update_item', {
        'type': 'todo',
        'id': id,
        'secretField': 'should fail',
      });
      expect(badField['ok'], isFalse);
      final badId = await service.execute('get_item', {
        'type': 'todo',
        'id': 'missing-id',
      });
      expect(badId['ok'], isFalse);
      expect(badId['error'], contains('找不到'));
    },
  );

  test(
    'invalid create arguments are rejected before any record is written',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(workspaceActionServiceProvider);
      final badTodo = await service.execute('create_item', {
        'type': 'todo',
        'title': '不应写入',
        'estimatedMinutes': 4,
        'tags': ['应当失败'],
      });
      expect(badTodo['ok'], isFalse);
      final todos = await service.execute('list_items', {'type': 'todo'});
      expect((todos['data'] as Map)['total'], 0);

      final badEvent = await service.execute('create_item', {
        'type': 'event',
        'title': '不应写入的事件',
        'eventTime': 'not-a-date',
        'durationMinutes': 30,
      });
      expect(badEvent['ok'], isFalse);
      final events = await service.execute('list_items', {'type': 'event'});
      expect((events['data'] as Map)['total'], 0);
    },
  );

  test(
    'fields without a manual editor are rejected and existing values stay intact',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(workspaceActionServiceProvider);
      final seededTodo = container
          .read(todoListProvider.notifier)
          .addTodo(
            '保留内部状态',
            estimatedMinutes: 90,
            attentionConfirmed: false,
            monthVisibility: false,
          );
      final seededNote = NotebookEntry(
        title: '保留文件夹',
        content: '内容',
        folder: '私人',
      );
      container.read(notebookListProvider.notifier).addNote(seededNote);

      final todoUpdate = await service.execute('update_item', {
        'type': 'todo',
        'id': seededTodo.id,
        'title': '更新标题',
      });
      expect(todoUpdate['ok'], isTrue);
      final storedTodo = container
          .read(todoListProvider)
          .singleWhere((todo) => todo.id == seededTodo.id);
      expect(storedTodo.estimatedMinutes, 90);
      expect(storedTodo.monthVisibility, isFalse);
      expect(storedTodo.attentionConfirmed, isFalse);

      final noteUpdate = await service.execute('update_item', {
        'type': 'note',
        'id': seededNote.id,
        'title': '更新标题',
      });
      expect(noteUpdate['ok'], isTrue);
      final storedNote = container
          .read(notebookListProvider)
          .singleWhere((note) => note.id == seededNote.id);
      expect(storedNote.folder, '私人');

      for (final arguments in <Map<String, dynamic>>[
        {'type': 'todo', 'id': seededTodo.id, 'estimatedMinutes': 30},
        {'type': 'todo', 'id': seededTodo.id, 'monthVisibility': true},
        {'type': 'todo', 'id': seededTodo.id, 'attentionConfirmed': true},
        {'type': 'note', 'id': seededNote.id, 'folder': '工作'},
      ]) {
        final rejected = await service.execute('update_item', arguments);
        expect(
          rejected['ok'],
          isFalse,
          reason: '$arguments should be rejected',
        );
      }
    },
  );

  test(
    'task kind and attention date updates follow the manual confirmation flow',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(workspaceActionServiceProvider);
      final created = await service.execute('create_item', {
        'type': 'todo',
        'title': '准备考试',
        'attentionDate': '2026-09-09T00:00:00+08:00',
      });
      final id = (created['data'] as Map)['id'] as String;

      final preparation = await service.execute('update_item', {
        'type': 'todo',
        'id': id,
        'taskKind': 'preparation',
        'attentionDate': '2026-09-10T00:00:00+08:00',
      });
      expect(preparation['ok'], isTrue);
      var todo = container
          .read(todoListProvider)
          .singleWhere((value) => value.id == id);
      expect(todo.taskKind.name, 'preparation');
      expect(todo.attentionDate, DateTime(2026, 9, 10));
      expect(todo.attentionConfirmed, isTrue);

      final ordinary = await service.execute('update_item', {
        'type': 'todo',
        'id': id,
        'taskKind': 'ordinary',
      });
      expect(ordinary['ok'], isTrue);
      todo = container
          .read(todoListProvider)
          .singleWhere((value) => value.id == id);
      expect(todo.attentionDate, isNull);
      expect(todo.attentionConfirmed, isTrue);
    },
  );

  test('two manually requested reminders coexist for one todo', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final service = container.read(workspaceActionServiceProvider);
    final created = await service.execute('create_item', {
      'type': 'todo',
      'title': '复习离散数学',
      'deadline': '2026-09-10T21:00:00+08:00',
    });
    final todoId = (created['data'] as Map)['id'] as String;
    final createdReminders = ((created['data'] as Map)['reminders'] as List)
        .cast<Map>();
    expect(createdReminders, hasLength(1));
    expect(createdReminders.single['isCustomReminder'], isFalse);
    expect(createdReminders.single['note'], isNull);
    expect(created['summary'], contains('截止'));
    final first = await service.execute('create_reminder', {
      'title': '开始复习',
      'targetType': 'todo',
      'targetId': todoId,
      'anchorTime': '2026-09-09T19:00:00+08:00',
      'advanceMinutes': [30],
    });
    final second = await service.execute('create_reminder', {
      'title': '再提醒一次',
      'targetType': 'todo',
      'targetId': todoId,
      'anchorTime': '2026-09-09T20:00:00+08:00',
      'advanceMinutes': [5],
    });
    expect(first['ok'], isTrue);
    expect(second['ok'], isTrue);
    final reminders = await service.execute('list_reminders', {
      'targetType': 'todo',
      'targetId': todoId,
    });
    expect(reminders['ok'], isTrue);
    final values = ((reminders['data'] as Map)['items'] as List)
        .where((item) => (item as Map)['isCustomReminder'] == true)
        .toList();
    expect(values, hasLength(2));
    expect((reminders['data'] as Map)['total'], 3);
    expect(
      container
          .read(reminderRuleProvider)
          .where((rule) => rule.targetId == todoId),
      hasLength(3),
    );
  });

  test('manual time based editors cannot clear required anchors', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final service = container.read(workspaceActionServiceProvider);
    final event = await service.execute('create_item', {
      'type': 'event',
      'title': '必须有时间的事件',
      'eventTime': '2026-09-09T10:00:00+08:00',
    });
    final eventId = (event['data'] as Map)['id'] as String;
    final eventCleared = await service.execute('update_item', {
      'type': 'event',
      'id': eventId,
      'eventTime': null,
    });
    expect(eventCleared['ok'], isFalse);
    expect(eventCleared['error'], contains('eventTime'));

    final reminder = await service.execute('create_reminder', {
      'title': '必须有时间的提醒',
      'targetType': 'event',
      'targetId': eventId,
      'anchorTime': '2026-09-09T09:30:00+08:00',
    });
    final reminderId = (reminder['data'] as Map)['id'] as String;
    final reminderCleared = await service.execute('update_reminder', {
      'id': reminderId,
      'anchorTime': null,
    });
    expect(reminderCleared['ok'], isFalse);
    expect(reminderCleared['error'], contains('anchorTime'));
  });

  test(
    'editing an automatic one-off reminder anchor makes it independent',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(workspaceActionServiceProvider);
      final created = await service.execute('create_item', {
        'type': 'event',
        'title': '实验课',
        'eventTime': '2026-09-09T10:00:00+08:00',
      });
      final eventId = (created['data'] as Map)['id'] as String;
      final ruleNotifier = container.read(reminderRuleProvider.notifier);
      ruleNotifier.addRule(
        ReminderRule(
          id: 'automatic-event-rule',
          title: '实验课',
          targetType: 'event',
          targetId: eventId,
          anchorTime: DateTime(2026, 9, 9, 10),
          note: '事项提醒',
        ),
      );
      final updated = await service.execute('update_reminder', {
        'id': 'automatic-event-rule',
        'anchorTime': '2026-09-09T09:30:00+08:00',
      });
      expect(updated['ok'], isTrue);
      expect((updated['data'] as Map)['isCustomReminder'], isTrue);
      expect(container.read(reminderRuleProvider).single.note, '自定义提醒');
    },
  );

  test(
    'changing an event time follows automatic rules but preserves custom ones',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(workspaceActionServiceProvider);
      final created = await service.execute('create_item', {
        'type': 'event',
        'title': '课外讲座',
        'eventTime': '2026-09-09T10:00:00+08:00',
      });
      final eventId = (created['data'] as Map)['id'] as String;
      final rules = container.read(reminderRuleProvider.notifier);
      rules.addRule(
        ReminderRule(
          id: 'automatic-source-time',
          title: '课外讲座',
          targetType: 'event',
          targetId: eventId,
          anchorTime: DateTime(2026, 9, 9, 10),
          note: '事项提醒',
        ),
      );
      final custom = await service.execute('create_reminder', {
        'title': '提前准备',
        'targetType': 'event',
        'targetId': eventId,
        'anchorTime': '2026-09-09T08:00:00+08:00',
      });
      final customId = (custom['data'] as Map)['id'] as String;
      final changed = await service.execute('update_item', {
        'type': 'event',
        'id': eventId,
        'eventTime': '2026-09-09T11:00:00+08:00',
      });
      expect(changed['ok'], isTrue);
      expect(changed['summary'], contains('事件时间'));
      final state = container.read(reminderRuleProvider);
      final changedReminders = ((changed['data'] as Map)['reminders'] as List)
          .cast<Map>();
      expect(changedReminders, hasLength(2));
      expect(
        changedReminders.every((rule) => !rule.containsKey('note')),
        isTrue,
      );
      expect(
        state
            .firstWhere((rule) => rule.id == 'automatic-source-time')
            .anchorTime,
        DateTime(2026, 9, 9, 11),
      );
      expect(
        state.firstWhere((rule) => rule.id == customId).anchorTime,
        DateTime(2026, 9, 9, 8),
      );
    },
  );

  test('undo refuses to overwrite a later manual edit', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final service = container.read(workspaceActionServiceProvider);
    final created = await service.execute('create_item', {
      'type': 'todo',
      'title': '原始标题',
    });
    final id = (created['data'] as Map)['id'] as String;
    final update = await service.execute('update_item', {
      'type': 'todo',
      'id': id,
      'title': '模型修改',
    });
    final changeId = update['changeId'] as String;
    container.read(todoListProvider.notifier).editTitle(id, '手动修改');

    final undone = await service.undo(changeId);
    expect(undone['ok'], isFalse);
    final current = await service.execute('get_item', {
      'type': 'todo',
      'id': id,
    });
    expect((current['data'] as Map)['title'], '手动修改');
  });

  test(
    'undo create archives the created record and is itself persistent',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(workspaceActionServiceProvider);
      final created = await service.execute('create_item', {
        'type': 'note',
        'title': '暂存想法',
        'content': '稍后再整理',
      });
      final id = (created['data'] as Map)['id'] as String;
      final changeId = created['changeId'] as String;
      final undone = await service.undo(changeId);
      expect(undone['ok'], isTrue);
      final visible = await service.execute('list_items', {'type': 'note'});
      expect(
        ((visible['data'] as Map)['items'] as List).any(
          (item) => (item as Map)['id'] == id,
        ),
        isFalse,
      );
      final archived = await service.execute('get_item', {
        'type': 'note',
        'id': id,
      });
      expect((archived['data'] as Map)['isArchived'], isTrue);
    },
  );

  test(
    'marks recurring event sources as templates and asks for occurrence query',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(workspaceActionServiceProvider);
      final created = await service.execute('create_item', {
        'type': 'event',
        'title': '每周课程',
        'eventTime': '2026-09-10T10:00:00+08:00',
      });
      final id = (created['data'] as Map)['id'] as String;
      container
          .read(reminderRuleProvider.notifier)
          .addRule(
            ReminderRule(
              id: 'weekly-event-rule',
              title: '每周课程',
              targetType: 'event',
              targetId: id,
              anchorTime: DateTime(2026, 9, 10, 10),
              scheduleType: 'weekly',
              byDay: const [4],
            ),
          );

      final listed = await service.execute('list_items', {
        'type': 'event',
        'query': '每周课程',
      });
      final item = ((listed['data'] as Map)['items'] as List).single as Map;
      expect(item['isCompleted'], isNull);
      expect(item['completedAt'], isNull);
      expect(item['completionScope'], 'template');
      expect(item['requiresOccurrenceQuery'], isTrue);

      final fetched = await service.execute('get_item', {
        'type': 'event',
        'id': id,
      });
      expect((fetched['data'] as Map)['completionScope'], 'template');
      expect((fetched['data'] as Map)['requiresOccurrenceQuery'], isTrue);
      expect((fetched['data'] as Map)['completedAt'], isNull);
    },
  );

  test('summaryOnly keeps completion metadata and effective dates', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final service = container.read(workspaceActionServiceProvider);
    await service.execute('create_item', {
      'type': 'todo',
      'title': '摘要状态',
      'deadline': '2026-09-17T20:00:00+08:00',
    });

    final listed = await service.execute('list_items', {
      'type': 'todo',
      'summaryOnly': true,
    });
    final item = ((listed['data'] as Map)['items'] as List).single as Map;
    expect(item['id'], isNotEmpty);
    expect(item['title'], '摘要状态');
    expect(item['isCompleted'], isFalse);
    expect(item['completedAt'], isNull);
    expect(item['completionScope'], 'item');
    expect(item['deadline'], contains('2026-09-17'));
    expect(item.containsKey('createdAt'), isFalse);
    expect(item.containsKey('subNotes'), isFalse);
  });
}
