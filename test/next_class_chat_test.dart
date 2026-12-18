import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/models/ai_settings.dart';
import 'package:zendiary/models/chat_session.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/recurrence_override.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/chat_provider.dart';
import 'package:zendiary/services/workspace_action_service.dart';
import 'package:zendiary/services/ai_chat_service.dart';

Map<String, dynamic> reply({String? target, String schedule = 'once'}) => {
  'choices': [
    {
      'message': {
        'role': 'assistant',
        'content': target == null ? '已核对下节课。' : '',
        if (target != null)
          'tool_calls': [
            {
              'id': 'call-$target-$schedule',
              'type': 'function',
              'function': {
                'name': 'create_reminder',
                'arguments': jsonEncode({
                  'title': '上课',
                  'targetType': 'event',
                  'targetId': target,
                  'anchorTime': '2026-09-22T14:00:00',
                  'advanceMinutes': [20],
                  'scheduleType': schedule,
                }),
              },
            },
          ],
      },
    },
  ],
};

class Transport implements AIChatTransport {
  final List<Map<String, dynamic>> replies;
  final bodies = <Map<String, dynamic>>[];
  Transport(this.replies);
  @override
  Future<Map<String, dynamic>> complete({
    required AISettings settings,
    required Map<String, dynamic> body,
    ChatCancellationToken? cancellation,
  }) async {
    bodies.add(body);
    return replies.removeAt(0);
  }
}

class Executor implements AIChatToolExecutor {
  List<String> candidates;
  List<String>? changedCandidates;
  final writes = <Map<String, dynamic>>[];
  int reads = 0;
  Executor(this.candidates, {this.changedCandidates});
  @override
  List<Map<String, dynamic>> get toolDefinitions => [
    for (final name in ['query_next_class', 'create_reminder'])
      {
        'type': 'function',
        'function': {
          'name': name,
          'parameters': {'type': 'object'},
        },
      },
  ];
  @override
  Future<Map<String, dynamic>> execute(
    String name,
    Map<String, dynamic> args,
  ) async {
    if (name == 'query_next_class') {
      reads++;
      final ids = reads > 1 ? changedCandidates ?? candidates : candidates;
      return {
        'ok': true,
        'data': {
          'ambiguous': ids.length > 1,
          'items': [
            for (final id in ids)
              {
                'sourceType': 'event',
                'sourceId': id,
                'title': '$id Tutorial',
                'occurrenceTime': '2026-09-22T14:00:00',
                'status': 'active',
              },
          ],
        },
      };
    }
    writes.add(args);
    return {
      'ok': true,
      'data': {'type': 'reminder', 'id': 'saved'},
    };
  }

  @override
  Future<Map<String, dynamic>> undo(String id) async => {'ok': true};
}

class FixedClock extends CurrentTimeNotifier {
  @override
  DateTime build() => DateTime(2026, 9, 22, 12);
}

Future<ChatRunResult> send(Transport transport, Executor executor) =>
    AIChatService(transport: transport).send(
      session: ChatSession(id: 'test', title: 'test'),
      userText: '下节课开始前20分钟提醒我去上课',
      settings: const AISettings(
        enabled: true,
        baseUrl: 'https://example.invalid/v1',
        apiKey: 'test',
        modelName: 'mock',
      ),
      tools: executor,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'real workspace honors completed lecture occurrence and saves only tutorial reminder',
    () async {
      final dir = await Directory.systemTemp.createTemp('zen-next-class-');
      Hive.init(dir.path);
      for (final box in [
        DBService.settingsBoxName,
        DBService.diaryBoxName,
        DBService.todoBoxName,
        DBService.noteBoxName,
        DBService.reminderRuleBoxName,
      ]) {
        await Hive.openBox(box);
      }
      final container = ProviderContainer(
        overrides: [currentTimeProvider.overrideWith(FixedClock.new)],
      );
      addTearDown(() async {
        container.dispose();
        await Hive.close();
        await dir.delete(recursive: true);
      });
      final lecture = DiaryEntry(
        id: 'lecture',
        content: '[GE2262] Business Statistics Lecture',
        timestamp: DateTime(2026, 9, 8),
        category: 'event',
        eventTime: DateTime(2026, 9, 8, 12, 30),
      );
      final tutorial = DiaryEntry(
        id: 'tutorial',
        content: '[CS2115] Computer Organization Tutorial',
        timestamp: DateTime(2026, 9, 22),
        category: 'event',
        eventTime: DateTime(2026, 9, 22, 14),
      );
      final rule = ReminderRule(
        id: 'lecture-rule',
        title: lecture.content,
        targetType: 'event',
        targetId: lecture.id,
        anchorTime: lecture.eventTime,
        scheduleType: 'weekly',
        byDay: [2],
        overrides: [
          RecurrenceOverride(
            originalDate: DateTime(2026, 9, 22),
            isCompleted: true,
          ),
        ],
      );
      for (final event in [lecture, tutorial]) {
        await Hive.box(DBService.diaryBoxName).put(event.id, event.toJson());
      }
      await Hive.box(DBService.reminderRuleBoxName).put(rule.id, rule.toJson());
      final tools = WorkspaceActionChatToolExecutor(
        container.read(workspaceActionServiceProvider),
      );
      final result =
          await AIChatService(
            transport: Transport([
              reply(target: 'lecture'),
              reply(target: 'tutorial'),
              reply(),
            ]),
          ).send(
            session: ChatSession(id: 'real', title: 'test'),
            userText: '下节课开始前20分钟提醒我去上课',
            settings: const AISettings(
              enabled: true,
              baseUrl: 'https://example.invalid/v1',
              apiKey: 'test',
              modelName: 'mock',
            ),
            tools: tools,
          );
      expect(result.error, isNull);
      expect(result.executions.first.result['ok'], false);
      expect(result.executions.last.result['ok'], true);
      final rules = Hive.box(
        DBService.reminderRuleBoxName,
      ).values.map((raw) => ReminderRule.fromJson(raw as Map)).toList();
      expect(rules, hasLength(2));
      final added = rules.singleWhere((value) => value.id != rule.id);
      expect(added.targetId, tutorial.id);
      expect(added.scheduleType, 'once');
      expect(added.anchorTime, tutorial.eventTime);
      expect(added.advanceMinutes, [20]);
      expect(
        Hive.box(DBService.reminderRuleBoxName).get(rule.id),
        rule.toJson(),
      );
    },
  );
  test(
    'live next class is supplied before model reply and wrong lecture cannot be written',
    () async {
      final transport = Transport([
        reply(target: 'lecture'),
        reply(target: 'tutorial'),
        reply(),
      ]);
      final executor = Executor(['tutorial']);
      final result = await send(transport, executor);
      expect(result.error, isNull);
      expect(executor.writes, hasLength(1));
      expect(executor.writes.single['targetId'], 'tutorial');
      expect(executor.writes.single['advanceMinutes'], [20]);
      expect(result.executions.first.result['ok'], false);
      expect(
        jsonEncode(transport.bodies.first['messages']),
        contains('tutorial Tutorial'),
      );
    },
  );
  test(
    'no class or simultaneous classes cannot cause guessed reminder writes',
    () async {
      for (final ids in [
        <String>[],
        ['tutorial', 'other-tutorial'],
      ]) {
        final executor = Executor(ids);
        await send(Transport([reply(target: 'tutorial'), reply()]), executor);
        expect(executor.writes, isEmpty);
      }
    },
  );
  test(
    'completion changing during generation is checked before writing',
    () async {
      final executor = Executor(
        ['tutorial'],
        changedCandidates: ['later-tutorial'],
      );
      await send(Transport([reply(target: 'tutorial'), reply()]), executor);
      expect(executor.reads, 2);
      expect(executor.writes, isEmpty);
    },
  );
  test('next class request cannot create a recurring reminder', () async {
    final executor = Executor(['tutorial']);
    await send(
      Transport([reply(target: 'tutorial', schedule: 'weekly'), reply()]),
      executor,
    );
    expect(executor.writes, isEmpty);
  });
}
