import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/ai_settings.dart';
import 'package:zendiary/models/chat_message.dart';
import 'package:zendiary/models/chat_session.dart';
import 'package:zendiary/services/ai_chat_service.dart';

AISettings _settings() => const AISettings(
  baseUrl: 'https://provider.example/v1',
  apiKey: 'test-key',
  modelName: 'strong-test-model',
  enabled: true,
);

Map<String, dynamic> _answer(
  String content, {
  List<Map<String, dynamic>> calls = const [],
}) => {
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

Map<String, dynamic> _call(String id, String name, Map<String, dynamic> args) =>
    {
      'id': id,
      'type': 'function',
      'function': {'name': name, 'arguments': jsonEncode(args)},
    };

class _FakeTransport implements AIChatTransport {
  final List<Map<String, dynamic>> responses;
  final requests = <Map<String, dynamic>>[];
  int _index = 0;

  _FakeTransport(this.responses);

  @override
  Future<Map<String, dynamic>> complete({
    required AISettings settings,
    required Map<String, dynamic> body,
    ChatCancellationToken? cancellation,
  }) async {
    requests.add(body);
    if (_index >= responses.length) {
      throw const ChatRequestException('fake response exhausted');
    }
    return responses[_index++];
  }
}

class _FakeTools implements AIChatToolExecutor {
  final results = <Map<String, dynamic>>[];
  final calls = <String>[];
  void Function()? afterExecute;

  @override
  List<Map<String, dynamic>> get toolDefinitions => const [
    {
      'type': 'function',
      'function': {
        'name': 'create_item',
        'description': 'create',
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
    afterExecute?.call();
    final result = results.isEmpty
        ? {'ok': true, 'summary': '已创建', 'changeId': 'change-1'}
        : results.removeAt(0);
    return result;
  }

  @override
  Future<Map<String, dynamic>> undo(String changeId) async => {
    'ok': true,
    'summary': '已撤销',
    'changeId': changeId,
  };
}

void main() {
  test(
    'runs multiple tool calls and returns the final assistant answer',
    () async {
      final transport = _FakeTransport([
        _answer(
          '',
          calls: [
            _call('call-1', 'create_item', {'title': '交论文'}),
            _call('call-2', 'create_item', {'title': '复习'}),
          ],
        ),
        _answer('两件事都已经记下来了。'),
      ]);
      final tools = _FakeTools();
      final result = await AIChatService(transport: transport).send(
        session: ChatSession(id: 'session-1', title: '新对话'),
        userText: '帮我记下两件事',
        settings: _settings(),
        tools: tools,
      );

      expect(result.succeeded, isTrue);
      expect(tools.calls, ['create_item', 'create_item']);
      expect(result.executions, hasLength(2));
      expect(result.session.messages.map((item) => item.role), [
        'user',
        'assistant',
        'tool',
        'tool',
        'assistant',
      ]);
      expect(result.session.messages.last.content, '两件事都已经记下来了。');
      expect(
        transport.requests.last['messages'],
        contains(
          predicate<dynamic>(
            (message) => message is Map && message['role'] == 'tool',
          ),
        ),
      );
    },
  );

  test('returns tool errors to the model so it can correct itself', () async {
    final transport = _FakeTransport([
      _answer(
        '',
        calls: [
          _call('bad-call', 'create_item', {'title': '未知'}),
        ],
      ),
      _answer('我没有改动任何内容，因为工具报告了错误。'),
    ]);
    final tools = _FakeTools()..results.add({'ok': false, 'error': '缺少必要字段'});
    final result = await AIChatService(transport: transport).send(
      session: ChatSession(id: 'session-2', title: '新对话'),
      userText: '试一下',
      settings: _settings(),
      tools: tools,
    );

    expect(result.error, isNull);
    expect(result.executions.single.ok, isFalse);
    expect(result.session.messages.last.content, contains('没有改动'));
    expect(
      transport.requests[1]['messages'],
      contains(
        predicate<dynamic>(
          (message) =>
              message is Map &&
              message['role'] == 'tool' &&
              message['tool_call_id'] == 'bad-call',
        ),
      ),
    );
  });

  test('does not execute an old tool call again in a new user round', () async {
    final priorCall = ChatToolCall(
      id: 'already-done',
      name: 'create_item',
      arguments: const {'title': '已存在'},
      rawArguments: '{"title":"已存在"}',
    );
    final prior = ChatSession(
      id: 'session-3',
      title: '旧对话',
      messages: [
        ChatMessage.user(content: '记下已存在'),
        ChatMessage.assistant(toolCalls: [priorCall]),
        ChatMessage.tool(
          content: '{"ok":true,"changeId":"change-1"}',
          toolCallId: 'already-done',
          name: 'create_item',
          toolResult: const {'ok': true, 'changeId': 'change-1'},
        ),
      ],
    );
    final transport = _FakeTransport([
      _answer(
        '',
        calls: [
          _call('already-done', 'create_item', {'title': '已存在'}),
        ],
      ),
      _answer('这项操作之前已经做过了。'),
    ]);
    final tools = _FakeTools();
    final result = await AIChatService(transport: transport).send(
      session: prior,
      userText: '继续处理',
      settings: _settings(),
      tools: tools,
    );

    expect(tools.calls, isEmpty);
    expect(result.executions.single.ok, isFalse);
    expect(result.session.messages.where((item) => item.isTool), hasLength(2));
  });

  test('keeps a committed tool result when the user stops the loop', () async {
    final token = ChatCancellationToken();
    final transport = _FakeTransport([
      _answer(
        '',
        calls: [
          _call('call-stop', 'create_item', {'title': '保留'}),
        ],
      ),
    ]);
    final tools = _FakeTools()..afterExecute = token.cancel;
    final result = await AIChatService(transport: transport).send(
      session: ChatSession(id: 'session-4', title: '新对话'),
      userText: '创建保留',
      settings: _settings(),
      tools: tools,
      cancellation: token,
    );

    expect(result.cancelled, isTrue);
    expect(result.executions.single.ok, isTrue);
    expect(result.session.messages.last.isTool, isTrue);
  });

  test(
    'repairs an interrupted history before adding the next user message',
    () async {
      final interruptedCall = ChatToolCall(
        id: 'interrupted',
        name: 'create_item',
        arguments: const {'title': '不要重做'},
        rawArguments: '{"title":"不要重做"}',
      );
      final prior = ChatSession(
        id: 'session-repair',
        title: '中断的对话',
        messages: [
          ChatMessage.user(content: '创建一项'),
          ChatMessage.assistant(toolCalls: [interruptedCall]),
        ],
      );
      final transport = _FakeTransport([_answer('可以继续了。')]);
      final tools = _FakeTools();
      final result = await AIChatService(transport: transport).send(
        session: prior,
        userText: '继续',
        settings: _settings(),
        tools: tools,
      );

      final roles = result.session.messages
          .map((message) => message.role)
          .toList();
      expect(roles, ['user', 'assistant', 'tool', 'user', 'assistant']);
      expect(result.session.messages[2].toolResult?['skipped'], isTrue);
      final requestMessages = transport.requests.single['messages'] as List;
      expect(
        requestMessages.indexWhere((item) => item['role'] == 'tool'),
        lessThan(
          requestMessages.lastIndexWhere((item) => item['role'] == 'user'),
        ),
      );
      expect(tools.calls, isEmpty);
    },
  );

  test('does not include the API key in the request error', () async {
    final transport = _FakeTransport(const []);
    final result = await AIChatService(transport: transport).send(
      session: ChatSession(id: 'session-5', title: '新对话'),
      userText: '你好',
      settings: _settings(),
      tools: _FakeTools(),
    );
    expect(result.error, isNot(contains('test-key')));
  });

  test(
    'bounds an oversized list by items and advances from visible count',
    () async {
      final items = List.generate(
        100,
        (index) => {
          'id': 'todo-$index',
          'type': 'todo',
          'title': '待办 $index',
          'status': 'completed',
          'isCompleted': true,
          'completedAt': null,
          'completionScope': 'item',
          'requiresOccurrenceQuery': false,
          'deadline':
              '2026-09-${(index % 28 + 1).toString().padLeft(2, '0')}T10:00:00',
          'content': List.filled(3000, '很长的正文 ').join(),
        },
      );
      final tools = _FakeTools()
        ..results.add({
          'ok': true,
          'data': {
            'items': items,
            'total': 120,
            'offset': 0,
            'limit': 100,
            'hasMore': true,
            'nextOffset': 100,
          },
        });
      final result =
          await AIChatService(
            transport: _FakeTransport([
              _answer(
                '',
                calls: [
                  _call('list-1', 'list_items', {'type': 'todo'}),
                ],
              ),
              _answer('我会继续读取下一页。'),
            ]),
          ).send(
            session: ChatSession(id: 'session-list-bound', title: '新对话'),
            userText: '列出待办',
            settings: _settings(),
            tools: tools,
          );

      final bounded = result.executions.single.result;
      final data = bounded['data'] as Map;
      final visible = (data['items'] as List).cast<Map>();
      expect(visible, isNotEmpty);
      expect(visible.every((item) => item['id'] != null), isTrue);
      expect(
        visible.map((item) => item['id']),
        orderedEquals(List.generate(visible.length, (index) => 'todo-$index')),
      );
      expect(data['total'], 120);
      expect(data['offset'], 0);
      expect(data['hasMore'], isTrue);
      expect(data['nextOffset'], visible.length);
      expect(
        jsonEncode(bounded).length,
        lessThanOrEqualTo(AIChatService.maxToolOutputChars),
      );
      expect(visible.first['truncatedFields'], contains('content'));
      expect(visible.first['needsGetItem'], isTrue);
      expect(visible.every((item) => item['isCompleted'] == true), isTrue);
      expect(visible.every((item) => item.containsKey('completedAt')), isTrue);
      expect(visible.first['completedAt'], isNull);
      expect(visible.first['completionScope'], 'item');
      expect(visible.first['requiresOccurrenceQuery'], false);
    },
  );

  test(
    'template state survives a large get_item response before model judgment',
    () async {
      final tools = _FakeTools()
        ..results.add({
          'ok': true,
          'data': {
            'id': 'course-template',
            'type': 'event',
            'title': 'Lecture',
            for (var i = 0; i < 55; i++)
              'noise$i': List.filled(1000, 'x').join(),
            'isCompleted': null,
            'completedAt': null,
            'completionScope': 'template',
            'scopeDate': null,
            'requiresOccurrenceQuery': true,
          },
        });
      final transport = _FakeTransport([
        _answer(
          '',
          calls: [
            _call('state', 'get_item', {
              'type': 'event',
              'id': 'course-template',
            }),
          ],
        ),
        _answer('该记录是重复课程模板，需要按当天课次判断。'),
      ]);
      final result = await AIChatService(transport: transport).send(
        session: ChatSession(id: 'completion', title: 'test'),
        userText: '这门课勾选了没有？',
        settings: _settings(),
        tools: tools,
      );
      final data = result.executions.single.result['data'] as Map;
      expect(data['id'], 'course-template');
      expect(data['title'], 'Lecture');
      expect(data.containsKey('isCompleted'), isTrue);
      expect(data['isCompleted'], isNull);
      expect(data['completedAt'], isNull);
      expect(data['completionScope'], 'template');
      expect(data['requiresOccurrenceQuery'], true);
      final messages = transport.requests.last['messages'] as List;
      final delivered =
          jsonDecode((messages.last as Map)['content'] as String) as Map;
      expect(delivered['data'], data);
      expect(tools.calls, ['get_item']);
    },
  );

  test('keeps a long note id and get_item hint in an oversized list', () async {
    final tools = _FakeTools()
      ..results.add({
        'ok': true,
        'data': {
          'items': [
            {
              'id': 'note-long',
              'type': 'note',
              'title': '实验记录',
              'status': 'active',
              'content': List.filled(20000, '正文 ').join(),
            },
          ],
          'total': 1,
          'offset': 0,
          'limit': 50,
          'hasMore': false,
          'nextOffset': null,
        },
      });
    final result =
        await AIChatService(
          transport: _FakeTransport([
            _answer(
              '',
              calls: [
                _call('list-note', 'list_items', {'type': 'note'}),
              ],
            ),
            _answer('已找到这篇笔记。'),
          ]),
        ).send(
          session: ChatSession(id: 'session-note-bound', title: '新对话'),
          userText: '找笔记',
          settings: _settings(),
          tools: tools,
        );

    final item =
        ((result.executions.single.result['data'] as Map)['items'] as List)
                .single
            as Map;
    expect(item['id'], 'note-long');
    expect(item['content'], isNull);
    expect(item['truncatedFields'], contains('content'));
    expect(item['needsGetItem'], isTrue);
  });

  test(
    'preserves changeId and editable id in an oversized mutation result',
    () async {
      final tools = _FakeTools()
        ..results.add({
          'ok': true,
          'changeId': 'change-keep-me',
          'data': {
            'id': 'todo-edit-me',
            'type': 'todo',
            'title': '修改后的待办',
            'content': List.filled(20000, '变更详情 ').join(),
          },
        });
      final result =
          await AIChatService(
            transport: _FakeTransport([
              _answer(
                '',
                calls: [
                  _call('update-1', 'update_item', {'id': 'todo-edit-me'}),
                ],
              ),
              _answer('已完成修改。'),
            ]),
          ).send(
            session: ChatSession(id: 'session-change-bound', title: '新对话'),
            userText: '修改待办',
            settings: _settings(),
            tools: tools,
          );

      final bounded = result.executions.single.result;
      expect(bounded['ok'], isTrue);
      expect(bounded['changeId'], 'change-keep-me');
      expect((bounded['data'] as Map)['id'], 'todo-edit-me');
      expect(
        jsonEncode(bounded).length,
        lessThanOrEqualTo(AIChatService.maxToolOutputChars),
      );
    },
  );

  test(
    'keeps agenda occurrence and matching fields when the page is bounded',
    () async {
      final items = List.generate(
        80,
        (index) => {
          'source': {'type': 'event', 'id': 'event-$index'},
          'sourceType': 'event',
          'sourceId': 'event-$index',
          'occurrenceTime': '2026-10-09T10:00:00',
          'occurrenceDate': '2026-10-09',
          'title': '课程 $index',
          'matchedField': 'eventTime',
          'matchedFields': ['eventTime'],
          'status': 'active',
        },
      );
      final tools = _FakeTools()
        ..results.add({
          'ok': true,
          'data': {
            'items': items,
            'total': 80,
            'offset': 0,
            'limit': 30,
            'hasMore': true,
            'nextOffset': 30,
          },
          'diagnostics': List.filled(12000, 'x').join(),
        });
      final result =
          await AIChatService(
            transport: _FakeTransport([
              _answer(
                '',
                calls: [
                  _call('agenda-1', 'query_agenda', {
                    'startDate': '2026-10-06T00:00:00',
                    'endDate': '2026-10-13T00:00:00',
                  }),
                ],
              ),
              _answer('已查到日程。'),
            ]),
          ).send(
            session: ChatSession(id: 'session-agenda-bound', title: '新对话'),
            userText: '查附近日程',
            settings: _settings(),
            tools: tools,
          );

      final data = result.executions.single.result['data'] as Map;
      final item = (data['items'] as List).first as Map;
      expect(item['sourceType'], 'event');
      expect(item['sourceId'], 'event-0');
      expect(item['id'], 'event-0');
      expect(item['occurrenceTime'], contains('2026-10-09'));
      expect(item['matchedField'], 'eventTime');
      expect(item['matchedFields'], ['eventTime']);
    },
  );
}
