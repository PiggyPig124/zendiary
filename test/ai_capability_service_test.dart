import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/ai_settings.dart';
import 'package:zendiary/services/ai_capability_service.dart';
import 'package:zendiary/services/ai_chat_service.dart';

class _ProbeTransport implements AIChatTransport {
  final List<Map<String, dynamic>> responses;
  final requests = <Map<String, dynamic>>[];
  _ProbeTransport(this.responses);
  @override
  Future<Map<String, dynamic>> complete({
    required AISettings settings,
    required Map<String, dynamic> body,
    ChatCancellationToken? cancellation,
  }) async {
    requests.add(jsonDecode(jsonEncode(body)) as Map<String, dynamic>);
    return responses.removeAt(0);
  }
}

void main() {
  const settings = AISettings(
    enabled: true,
    baseUrl: 'https://example.com/v1',
    apiKey: 'private-test-key',
    modelName: 'configured-model',
  );
  Map<String, dynamic> response(Map<String, dynamic> message) => {
    'choices': [
      {'message': message},
    ],
  };
  test(
    'probe checks tool invocation and tool result round trip without workspace data',
    () async {
      final transport = _ProbeTransport([
        response({
          'role': 'assistant',
          'content': null,
          'reasoning_content': 'provider metadata',
          'tool_calls': [
            {
              'id': 'echo-1',
              'type': 'function',
              'function': {
                'name': 'zendiary_probe',
                'arguments': '{"value":"OK"}',
              },
            },
          ],
        }),
        response({'role': 'assistant', 'content': 'OK'}),
      ]);
      expect(
        await AICapabilityService.testToolCalling(
          settings,
          transport: transport,
        ),
        isNull,
      );
      expect(transport.requests, hasLength(2));
      final secondMessages = transport.requests.last['messages'] as List;
      expect(secondMessages.last['role'], 'tool');
      expect(secondMessages.last['tool_call_id'], 'echo-1');
      expect(secondMessages[1]['reasoning_content'], 'provider metadata');
      expect(jsonEncode(transport.requests), isNot(contains(settings.apiKey)));
      expect(transport.requests.first['model'], settings.modelName);
    },
  );
  test('text-only OK does not pass the tool capability check', () async {
    final transport = _ProbeTransport([
      response({'role': 'assistant', 'content': 'OK'}),
    ]);
    expect(
      await AICapabilityService.testToolCalling(settings, transport: transport),
      contains('未完成工具调用测试'),
    );
  });
  test('unconfigured settings do not send requests', () async {
    final transport = _ProbeTransport([]);
    expect(
      await AICapabilityService.testToolCalling(
        const AISettings(),
        transport: transport,
      ),
      isNotNull,
    );
    expect(transport.requests, isEmpty);
  });
}
