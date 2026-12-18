import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/ai_parsed_intent.dart';
import 'package:zendiary/models/ai_settings.dart';
import 'package:zendiary/models/chat_session.dart';
import 'package:zendiary/services/ai_chat_service.dart';
import 'package:zendiary/services/ai_service.dart';

const _settings = AISettings(
  enabled: true,
  baseUrl: 'https://provider.example/v1',
  apiKey: 'test-key',
  modelName: 'test-model',
);

Map<String, dynamic> _answer(
  String content, {
  String? id,
  String? name,
  Map<String, dynamic>? arguments,
}) {
  final calls = id == null || name == null
      ? const <dynamic>[]
      : [
          {
            'id': id,
            'type': 'function',
            'function': {
              'name': name,
              'arguments': jsonEncode(arguments ?? const {}),
            },
          },
        ];
  return {
    'choices': [
      {
        'message': {
          'role': 'assistant',
          'content': content,
          if (calls.isNotEmpty) 'tool_calls': calls,
        },
      },
    ],
  };
}

class _Transport implements AIChatTransport {
  final List<Map<String, dynamic>> responses;
  _Transport(this.responses);

  @override
  Future<Map<String, dynamic>> complete({
    required AISettings settings,
    required Map<String, dynamic> body,
    ChatCancellationToken? cancellation,
  }) async => responses.removeAt(0);
}

class _Executor implements AIChatToolExecutor {
  final calls = <String>[];
  final arguments = <Map<String, dynamic>>[];

  @override
  List<Map<String, dynamic>> get toolDefinitions => const [
    {
      'type': 'function',
      'function': {
        'name': 'create_item',
        'parameters': {'type': 'object'},
      },
    },
  ];

  @override
  Future<Map<String, dynamic>> execute(
    String name,
    Map<String, dynamic> arguments,
  ) async {
    calls.add(name);
    this.arguments.add(Map<String, dynamic>.from(arguments));
    return {
      'ok': true,
      'summary': '已完成',
      'changeId': 'change-${calls.length}',
      'data': {'id': 'todo-1', 'type': 'todo'},
    };
  }

  @override
  Future<Map<String, dynamic>> undo(String changeId) async => {
    'ok': true,
    'changeId': changeId,
  };
}

void main() {
  test('unqualified reminder clocks choose the nearest future half-day', () {
    final cases = <(String, DateTime, DateTime)>[
      (
        '6：50提醒我去SIE',
        DateTime(2026, 11, 14, 14),
        DateTime(2026, 11, 14, 18, 50),
      ),
      (
        '6: 50提醒我去SIE',
        DateTime(2026, 11, 14, 6),
        DateTime(2026, 11, 14, 6, 50),
      ),
      (
        '六点五十提醒我去SIE',
        DateTime(2026, 11, 14, 19),
        DateTime(2026, 11, 15, 6, 50),
      ),
      (
        '下午6:50提醒我去SIE',
        DateTime(2026, 11, 14, 19),
        DateTime(2026, 11, 15, 18, 50),
      ),
      (
        '早上6:50提醒我去SIE',
        DateTime(2026, 11, 14, 14),
        DateTime(2026, 11, 15, 6, 50),
      ),
      (
        '明天6:50提醒我去SIE',
        DateTime(2026, 11, 14, 14),
        DateTime(2026, 11, 15, 6, 50),
      ),
      (
        '18:50提醒我去SIE',
        DateTime(2026, 11, 14, 14),
        DateTime(2026, 11, 14, 18, 50),
      ),
      (
        '06:50提醒我去SIE',
        DateTime(2026, 11, 14, 14),
        DateTime(2026, 11, 15, 6, 50),
      ),
    ];
    for (final (text, now, expected) in cases) {
      expect(
        AIService.reminderOnlyTime(text, now: now),
        expected,
        reason: text,
      );
    }
  });

  test('timed trip capture recovers an event without an invented duration', () {
    final now = DateTime(2026, 11, 14, 14);
    final local = AIService.parseLocalIntent('6：50提醒我去SIE', now)!;
    final model = AIService.normalizeStudentIntent(
      AiParsedIntent(
        category: 'todo',
        todos: const ['去SIE'],
        scheduledAt: DateTime(2026, 11, 15, 6, 50),
        durationMinutes: 30,
        eventEndTime: DateTime(2026, 11, 15, 7, 20),
      ),
      sourceText: '6：50提醒我去SIE',
      now: now,
    );
    for (final intent in [local, model]) {
      expect(intent.category, 'event');
      expect(intent.eventTime, DateTime(2026, 11, 14, 18, 50));
      expect(intent.aiSummary, '去SIE');
      expect(intent.durationMinutes, isNull);
      expect(intent.eventEndTime, isNull);
      expect(intent.scheduledAt, isNull);
      expect(intent.reminder.enabled, isTrue);
    }
  });

  test(
    'separate notification times and explicit reminder-only wording survive',
    () {
      final now = DateTime(2026, 11, 14, 14);
      for (final text in [
        '6:50提醒我吃饭',
        '只要6:50提醒我去SIE',
        '6:50提醒我去参加8:00的会议',
        '提前20分钟提醒我去SIE',
        '每天6:50提醒我去SIE',
        '修改6:50提醒我去SIE',
      ]) {
        expect(
          AIService.timedActivityReminderIntent(text, now: now),
          isNull,
          reason: text,
        );
      }
      for (final text in ['6:50提醒我去参加8:00的会议', '8点提前20分钟提醒我去SIE']) {
        final args = {
          'anchorTime': '2026-11-14T17:00:00',
          'advanceMinutes': [20],
        };
        expect(
          AIService.normalizeClockReminderToolArguments(
            'create_reminder',
            args,
            sourceText: text,
            requestAt: now,
          ),
          args,
        );
      }
    },
  );

  test('minute-only reminder means the next minute mark on the clock', () {
    final now = DateTime(2026, 9, 24, 9, 14);
    expect(
      AIService.reminderOnlyTime('25分提醒我看集合竞价价格', now: now),
      DateTime(2026, 9, 24, 9, 25),
    );
    expect(
      AIService.minuteOnlyReminderTime(
        '25分提醒我看集合竞价价格',
        now: DateTime(2026, 9, 24, 9, 34),
      ),
      DateTime(2026, 9, 24, 10, 25),
    );
    expect(AIService.minuteOnlyReminderTime('25分钟后提醒我', now: now), isNull);
    expect(AIService.minuteOnlyReminderTime('提前25分提醒我', now: now), isNull);
    expect(AIService.minuteOnlyReminderTime('9点25分提醒我', now: now), isNull);

    final corrected = AIService.normalizeMinuteOnlyReminderToolArguments(
      'create_reminder',
      {
        'title': '看集合竞价价格',
        'targetType': 'standalone',
        'anchorTime': '2026-09-24T09:39:00',
        'advanceMinutes': [25],
      },
      sourceText: '25分提醒我看集合竞价价格',
      requestAt: now,
    );
    expect(corrected['anchorTime'], '2026-09-24T09:25:00.000');
    expect(corrected['advanceMinutes'], [0]);
  });

  test('reminder-only capture separates the trigger from the work plan', () {
    final normalized = AIService.normalizeStudentIntent(
      AiParsedIntent(
        category: 'todo',
        todos: const ['吃饭'],
        scheduledAt: DateTime(2026, 9, 21, 11),
        reminder: const AiReminderCandidate(enabled: true),
      ),
      sourceText: '11：00提醒我吃饭',
      now: DateTime(2026, 9, 21, 9),
    );

    expect(normalized.category, 'todo');
    expect(normalized.scheduledAt, isNull);
    expect(normalized.reminderAt, DateTime(2026, 9, 21, 11));
    expect(normalized.requiresReminderConfirmation, isFalse);
    expect(
      AiParsedIntent.fromJson(normalized.toJson()).reminderAt,
      DateTime(2026, 9, 21, 11),
    );
  });

  test('explicit planning wording keeps the requested schedule', () {
    final scheduled = DateTime(2026, 9, 21, 11);
    final normalized = AIService.normalizeStudentIntent(
      AiParsedIntent(
        category: 'todo',
        todos: const ['吃饭'],
        scheduledAt: scheduled,
        reminder: const AiReminderCandidate(enabled: true),
      ),
      sourceText: '11：00安排我吃饭',
      now: DateTime(2026, 9, 21, 9),
    );

    expect(normalized.scheduledAt, scheduled);
    expect(normalized.reminderAt, isNull);
  });

  test('chat tool boundary removes only invented todo scheduling', () async {
    final executor = _Executor();
    final service = AIChatService(
      clock: () => DateTime(2026, 9, 21, 9),
      transport: _Transport([
        _answer(
          '',
          id: 'create-1',
          name: 'create_item',
          arguments: {
            'type': 'todo',
            'title': '吃饭',
            'scheduledAt': '2026-09-21T11:00:00',
            'estimatedMinutes': null,
          },
        ),
        _answer(
          '',
          id: 'reminder-1',
          name: 'create_reminder',
          arguments: {
            'title': '吃饭',
            'targetType': 'todo',
            'targetId': 'todo-1',
            'anchorTime': '2026-09-21T11:00:00',
          },
        ),
        _answer('已创建 11 点提醒。'),
      ]),
    );

    final result = await service.send(
      session: ChatSession(id: 'reminder-only', title: '新对话'),
      userText: '11：00提醒我吃饭',
      settings: _settings,
      tools: executor,
    );

    expect(result.error, isNull);
    expect(executor.calls, ['create_item', 'create_reminder']);
    expect(executor.arguments.first, {'type': 'todo', 'title': '吃饭'});
    expect(executor.arguments[1]['anchorTime'], '2026-09-21T11:00:00.000');
  });

  test('chat boundary leaves explicit schedule changes untouched', () {
    final args = AIService.normalizeReminderOnlyToolArguments('create_item', {
      'type': 'todo',
      'title': '吃饭',
      'scheduledAt': '2026-09-21T11:00:00',
      'estimatedMinutes': 30,
    }, sourceText: '11：00计划安排我吃饭');

    expect(args['scheduledAt'], '2026-09-21T11:00:00');
    expect(args['estimatedMinutes'], 30);
  });
}
