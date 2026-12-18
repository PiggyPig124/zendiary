import 'dart:convert';

import '../models/ai_settings.dart';
import 'ai_chat_service.dart';

/// Exercises the configured provider's actual tool protocol with an isolated
/// echo function. No workspace content or mutating tool is sent by this probe.
class AICapabilityService {
  static Future<String?> testToolCalling(
    AISettings settings, {
    AIChatTransport transport = const HttpAIChatTransport(),
  }) async {
    if (!settings.isConfigured) {
      return settings.endpointError ?? '请填写模型名称和 API Key';
    }
    const toolName = 'zendiary_probe';
    final messages = <Map<String, dynamic>>[
      {
        'role': 'user',
        'content': '这是工具协议测试。请调用 zendiary_probe，value 填 OK。收到工具结果后只回复 OK。',
      },
    ];
    final definitions = [
      {
        'type': 'function',
        'function': {
          'name': toolName,
          'description': '无副作用的工具协议测试，原样返回 value。',
          'parameters': {
            'type': 'object',
            'properties': {
              'value': {'type': 'string'},
            },
            'required': ['value'],
            'additionalProperties': false,
          },
        },
      },
    ];
    var usedTool = false;
    try {
      for (var round = 0; round < 3; round++) {
        final response = await transport.complete(
          settings: settings,
          body: {
            'model': settings.modelName,
            'messages': messages,
            'tools': definitions,
            'tool_choice': 'auto',
          },
        );
        final choices = response['choices'];
        if (choices is! List || choices.isEmpty || choices.first is! Map) {
          return '服务未返回有效的对话响应';
        }
        final raw = (choices.first as Map)['message'];
        if (raw is! Map) return '服务未返回有效的消息';
        final message = Map<String, dynamic>.from(raw);
        message['role'] = 'assistant';
        final calls = message['tool_calls'];
        if (calls is! List || calls.isEmpty) {
          return usedTool &&
                  (message['content']?.toString().trim().isNotEmpty ?? false)
              ? null
              : '连接成功，但未完成工具调用测试。请确认所选模型支持 Function Calling。';
        }
        messages.add(message);
        for (final call in calls) {
          if (call is! Map ||
              call['function'] is! Map ||
              call['id'] is! String ||
              (call['id'] as String).isEmpty) {
            return '模型返回的工具调用格式不完整';
          }
          final function = call['function'] as Map;
          if (function['name'] != toolName ||
              function['arguments'] is! String) {
            return '模型没有按测试工具定义调用';
          }
          final args = jsonDecode(function['arguments'] as String);
          if (args is! Map || args['value'] != 'OK') {
            return '模型返回的工具参数未通过测试';
          }
          usedTool = true;
          messages.add({
            'role': 'tool',
            'tool_call_id': call['id'],
            'content': jsonEncode({'ok': true, 'value': 'OK'}),
          });
        }
      }
      return '工具调用已收到，但模型未完成结果回传后的回复';
    } on ChatRequestException catch (error) {
      return error.message;
    } catch (_) {
      return '工具调用测试未完成，请检查服务兼容性或稍后重试';
    }
  }
}
