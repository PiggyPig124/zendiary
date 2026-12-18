import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/models/ai_settings.dart';
import 'package:zendiary/models/chat_session.dart';
import 'package:zendiary/providers/chat_provider.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/services/ai_chat_service.dart';
import 'package:zendiary/services/workspace_action_service.dart';

const _settings = AISettings(
  enabled: true,
  baseUrl: 'https://provider.example/v1',
  apiKey: 'synthetic-test-key',
  modelName: 'strong-test-model',
);

Map<String, dynamic> _assistantCall(
  String id,
  String name,
  Map<String, dynamic> arguments,
) => {
  'choices': [
    {
      'message': {
        'role': 'assistant',
        'content': null,
        'tool_calls': [
          {
            'id': id,
            'type': 'function',
            'function': {'name': name, 'arguments': jsonEncode(arguments)},
          },
        ],
      },
    },
  ],
};

Map<String, dynamic> _assistantText(String content) => {
  'choices': [
    {
      'message': {'role': 'assistant', 'content': content},
    },
  ],
};

String? _createdItemId(Map<String, dynamic> body, {String type = 'todo'}) {
  final messages = body['messages'];
  if (messages is! List) return null;
  for (final value in messages.reversed) {
    if (value is! Map || value['role'] != 'tool') continue;
    try {
      final content = jsonDecode(value['content']?.toString() ?? '{}');
      if (content is Map && content['data'] is Map) {
        final data = content['data'] as Map;
        if (data['type'] == type) return data['id']?.toString();
      }
    } on FormatException {
      return null;
    }
  }
  return null;
}

class _ScenarioTransport implements AIChatTransport {
  final List<Map<String, dynamic> Function(Map<String, dynamic> body)> steps;
  final requests = <Map<String, dynamic>>[];

  _ScenarioTransport(this.steps);

  @override
  Future<Map<String, dynamic>> complete({
    required AISettings settings,
    required Map<String, dynamic> body,
    ChatCancellationToken? cancellation,
  }) async {
    requests.add(body);
    if (steps.isEmpty) throw const ChatRequestException('scenario exhausted');
    return steps.removeAt(0)(body);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('zendiary-chat-actions-');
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

  test(
    'a mistaken standalone trip reminder is repaired into an event and linked reminder',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final workspace = container.read(workspaceActionServiceProvider);
      final tools = WorkspaceActionChatToolExecutor(workspace);
      final transport = _ScenarioTransport([
        (_) => _assistantCall('wrong-reminder', 'create_reminder', {
          'title': '去SIE',
          'targetType': 'standalone',
          'anchorTime': '2026-11-15T06:50:00',
        }),
        (body) {
          final messages = body['messages'] as List;
          final result =
              jsonDecode((messages.last as Map)['content'] as String) as Map;
          expect(result['ok'], isFalse);
          expect(result['eventTime'], '2026-11-14T18:50:00.000');
          return _assistantCall('wrong-todo', 'create_item', {
            'type': 'todo',
            'title': '去SIE',
          });
        },
        (_) => _assistantCall('trip-event', 'create_item', {
          'type': 'event',
          'title': '去SIE',
          'eventTime': '2026-11-15T06:50:00',
          'durationMinutes': 30,
        }),
        (body) {
          final eventId = _createdItemId(body, type: 'event');
          expect(eventId, isNotNull);
          return _assistantCall('trip-reminder', 'create_reminder', {
            'title': '去SIE',
            'targetType': 'event',
            'targetId': eventId,
            'anchorTime': '2026-11-15T06:50:00',
          });
        },
        (body) => _assistantCall('verify-reminders', 'list_reminders', {
          'targetType': 'event',
          'targetId': _createdItemId(body, type: 'event'),
        }),
        (_) => _assistantText('已创建今天下午6:50去SIE的事件，并设置提醒。'),
      ]);
      final result =
          await AIChatService(
            transport: transport,
            clock: () => DateTime(2026, 11, 14, 14),
          ).send(
            session: ChatSession(id: 'trip', title: '新对话'),
            userText: '6：50提醒我去SIE',
            settings: _settings,
            tools: tools,
          );
      expect(result.error, isNull);
      expect(
        result.executions
            .take(2)
            .every((execution) => execution.result['ok'] == false),
        isTrue,
      );
      expect(Hive.box(DBService.todoBoxName).isEmpty, isTrue);
      expect(Hive.box(DBService.diaryBoxName).length, 1);
      final event = result.executions[2].result['data'] as Map;
      expect(
        DateTime.parse(event['eventTime'] as String),
        DateTime(2026, 11, 14, 18, 50),
      );
      expect(event['durationMinutes'], isNull);
      final rules = container.read(reminderRuleProvider);
      expect(rules, hasLength(1));
      expect(rules.single.targetType, 'event');
      expect(rules.single.targetId, event['id']);
      expect(rules.single.anchorTime, DateTime(2026, 11, 14, 18, 50));
      expect(rules.single.advanceMinutes, [0]);
      expect(
        transport.requests.first['messages'].toString(),
        contains('2026-11-14T18:50:00.000'),
      );
      expect((await tools.undo(result.executions[3].changeId!))['ok'], isTrue);
      expect((await tools.undo(result.executions[2].changeId!))['ok'], isTrue);
      final undoneEvent = await workspace.execute('get_item', {
        'type': 'event',
        'id': event['id'],
      });
      expect((undoneEvent['data'] as Map)['isArchived'], isTrue);
      expect(
        container
            .read(reminderRuleProvider)
            .every((rule) => rule.status == 'archived'),
        isTrue,
      );
    },
  );

  test(
    'chat tools use the shared workspace service for reminders, edits and undo',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final workspace = container.read(workspaceActionServiceProvider);
      final tools = WorkspaceActionChatToolExecutor(workspace);
      final transport = _ScenarioTransport([
        (_) => _assistantCall('create-item', 'create_item', {
          'type': 'todo',
          'title': '准备展示',
        }),
        (body) {
          final todoId = _createdItemId(body);
          expect(todoId, isNotNull);
          return _assistantCall('create-reminder-1', 'create_reminder', {
            'title': '开始准备',
            'targetType': 'todo',
            'targetId': todoId,
            'anchorTime': '2026-09-09T19:00:00+08:00',
            'advanceMinutes': [30],
          });
        },
        (body) {
          final todoId = _createdItemId(body);
          expect(todoId, isNotNull);
          return _assistantCall('create-reminder-2', 'create_reminder', {
            'title': '最后确认',
            'targetType': 'todo',
            'targetId': todoId,
            'anchorTime': '2026-09-09T20:00:00+08:00',
            'advanceMinutes': [5],
          });
        },
        (_) => _assistantText('待办和两轮提醒都已经记下来了。'),
      ]);

      final first = await AIChatService(transport: transport).send(
        session: ChatSession(id: 'integration', title: '新对话'),
        userText: '帮我加一个准备展示的待办，并提醒我两次',
        settings: _settings,
        tools: tools,
      );
      expect(first.error, isNull);
      expect(first.executions.map((item) => item.name), [
        'create_item',
        'create_reminder',
        'create_reminder',
      ]);

      final itemResult = first.executions.first.result['data'] as Map;
      final todoId = itemResult['id'] as String;
      final reminders = await workspace.execute('list_reminders', {
        'targetType': 'todo',
        'targetId': todoId,
      });
      final reminderItems = ((reminders['data'] as Map)['items'] as List)
          .where((item) => (item as Map)['isCustomReminder'] == true)
          .toList();
      expect(reminderItems, hasLength(2));

      // Simulate a manual edit from the Reminder UI's shared notifier layer.
      final editedRule = container
          .read(reminderRuleProvider)
          .firstWhere((rule) => rule.title == '最后确认')
          .copyWith(title: '手动改过的提醒');
      container.read(reminderRuleProvider.notifier).updateRule(editedRule);

      final secondTransport = _ScenarioTransport([
        (_) => _assistantCall('list-after-manual-edit', 'list_reminders', {
          'targetType': 'todo',
          'targetId': todoId,
        }),
        (_) => _assistantText('我看到了你手动改过的提醒。'),
      ]);
      final second = await AIChatService(transport: secondTransport).send(
        session: first.session,
        userText: '现在提醒是什么？',
        settings: _settings,
        tools: tools,
      );
      expect(second.error, isNull);
      expect(
        secondTransport.requests.last['messages'].toString(),
        contains('手动改过的提醒'),
      );

      final reminderChange = first.executions[1].changeId;
      expect(reminderChange, isNotNull);
      final undone = await tools.undo(reminderChange!);
      expect(undone['ok'], isTrue);
      final afterUndo = await workspace.execute('list_reminders', {
        'targetType': 'todo',
        'targetId': todoId,
      });
      final remaining = ((afterUndo['data'] as Map)['items'] as List)
          .where((item) => (item as Map)['isCustomReminder'] == true)
          .toList();
      expect(remaining, hasLength(1));
    },
  );
}
