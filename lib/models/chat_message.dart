import 'dart:convert';

import 'package:uuid/uuid.dart';

/// A single message in an AI conversation.
///
/// System instructions are deliberately not represented here. They are
/// generated at request time and are never written to the local chat store.
class ChatMessage {
  final String id;
  final String role;
  final String content;
  final String? toolCallId;
  final String? name;
  final List<ChatToolCall> toolCalls;
  final Map<String, dynamic>? toolResult;

  /// Provider-specific fields needed to continue a tool loop (for example
  /// DeepSeek's reasoning_content). It is never rendered as assistant text.
  final Map<String, dynamic>? providerData;
  final DateTime createdAt;

  ChatMessage({
    String? id,
    required this.role,
    this.content = '',
    this.toolCallId,
    this.name,
    this.toolCalls = const [],
    this.toolResult,
    this.providerData,
    DateTime? createdAt,
  }) : id = id ?? const Uuid().v4(),
       createdAt = createdAt ?? DateTime.now();

  ChatMessage.user({required String content, String? id, DateTime? createdAt})
    : this(id: id, role: 'user', content: content, createdAt: createdAt);

  ChatMessage.assistant({
    String content = '',
    String? id,
    List<ChatToolCall> toolCalls = const [],
    Map<String, dynamic>? providerData,
    DateTime? createdAt,
  }) : this(
         id: id,
         role: 'assistant',
         content: content,
         toolCalls: toolCalls,
         providerData: providerData,
         createdAt: createdAt,
       );

  ChatMessage.tool({
    required String content,
    required String toolCallId,
    String? name,
    Map<String, dynamic>? toolResult,
    String? id,
    DateTime? createdAt,
  }) : this(
         id: id,
         role: 'tool',
         content: content,
         toolCallId: toolCallId,
         name: name,
         toolResult: toolResult,
         createdAt: createdAt,
       );

  bool get isUser => role == 'user';
  bool get isAssistant => role == 'assistant';
  bool get isTool => role == 'tool';
  bool get hasToolCalls => toolCalls.isNotEmpty;

  /// The exact message shape accepted by the OpenAI-compatible endpoint.
  Map<String, dynamic> toApiJson() {
    final result = <String, dynamic>{'role': role, 'content': content};
    if (role == 'assistant' && toolCalls.isNotEmpty) {
      result['tool_calls'] = toolCalls.map((call) => call.toApiJson()).toList();
    }
    if (role == 'tool') {
      if (toolCallId != null) result['tool_call_id'] = toolCallId;
      if (name != null && name!.trim().isNotEmpty) result['name'] = name;
    }
    if (role == 'assistant' && providerData != null) {
      result.addAll(_boundedJsonMap(providerData!));
    }
    return result;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'role': role,
    'content': _boundedString(content, maxChars: 12000),
    if (toolCallId != null) 'toolCallId': toolCallId,
    if (name != null) 'name': name,
    if (toolCalls.isNotEmpty)
      'toolCalls': toolCalls.map((call) => call.toJson()).toList(),
    if (toolResult != null) 'toolResult': _boundedJsonMap(toolResult!),
    if (providerData != null) 'providerData': _boundedJsonMap(providerData!),
    'createdAt': createdAt.toIso8601String(),
  };

  factory ChatMessage.fromJson(Map<dynamic, dynamic> json) {
    final role = _safeRole(json['role']);
    final rawToolCalls = json['toolCalls'];
    final toolCalls = rawToolCalls is List
        ? rawToolCalls
              .whereType<Map>()
              .map(ChatToolCall.fromJson)
              .toList(growable: false)
        : const <ChatToolCall>[];
    final rawResult = json['toolResult'];
    return ChatMessage(
      id: json['id']?.toString(),
      role: role,
      content: _boundedString(
        json['content']?.toString() ?? '',
        maxChars: 12000,
      ),
      toolCallId: json['toolCallId']?.toString(),
      name: json['name']?.toString(),
      toolCalls: toolCalls,
      toolResult: rawResult is Map
          ? Map<String, dynamic>.from(
              _boundedJsonMap(Map<String, dynamic>.from(rawResult)),
            )
          : null,
      providerData: json['providerData'] is Map
          ? Map<String, dynamic>.from(
              _boundedJsonMap(
                Map<String, dynamic>.from(json['providerData'] as Map),
              ),
            )
          : null,
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? ''),
    );
  }

  ChatMessage copyWith({
    String? content,
    String? toolCallId,
    String? name,
    List<ChatToolCall>? toolCalls,
    Map<String, dynamic>? toolResult,
    bool clearToolResult = false,
    Map<String, dynamic>? providerData,
  }) {
    return ChatMessage(
      id: id,
      role: role,
      content: content ?? this.content,
      toolCallId: toolCallId ?? this.toolCallId,
      name: name ?? this.name,
      toolCalls: toolCalls ?? this.toolCalls,
      toolResult: clearToolResult ? null : toolResult ?? this.toolResult,
      providerData: providerData ?? this.providerData,
      createdAt: createdAt,
    );
  }

  static String _safeRole(dynamic value) {
    final role = value?.toString() ?? 'assistant';
    return switch (role) {
      'user' || 'assistant' || 'tool' => role,
      _ => 'assistant',
    };
  }
}

class ChatToolCall {
  final String id;
  final String name;
  final Map<String, dynamic> arguments;
  final String rawArguments;

  ChatToolCall({
    String? id,
    required this.name,
    required this.arguments,
    String? rawArguments,
  }) : id = id ?? const Uuid().v4(),
       rawArguments = rawArguments ?? jsonEncode(arguments);

  Map<String, dynamic> toApiJson() => {
    'id': id,
    'type': 'function',
    'function': {'name': name, 'arguments': rawArguments},
  };

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'arguments': _boundedJsonMap(arguments),
    'rawArguments': _boundedString(rawArguments, maxChars: 6000),
  };

  factory ChatToolCall.fromJson(Map<dynamic, dynamic> json) {
    final rawArgs = json['rawArguments']?.toString();
    final source = json['arguments'];
    final arguments = source is Map
        ? Map<String, dynamic>.from(source)
        : _decodeArguments(rawArgs ?? source?.toString() ?? '{}');
    return ChatToolCall(
      id: json['id']?.toString(),
      name: json['name']?.toString() ?? '',
      arguments: arguments,
      rawArguments: rawArgs ?? jsonEncode(arguments),
    );
  }

  static Map<String, dynamic> _decodeArguments(String value) {
    try {
      final decoded = jsonDecode(value);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
    } on FormatException {
      return const {};
    }
  }
}

String _boundedString(String value, {required int maxChars}) {
  if (value.length <= maxChars) return value;
  return '${value.substring(0, maxChars)}\n…（内容已截断）';
}

Map<String, dynamic> _boundedJsonMap(Map<String, dynamic> value) {
  // Tool output is user data and can be surprisingly large. Keep the useful
  // top-level fields while bounding individual values before persistence.
  final result = <String, dynamic>{};
  for (final entry in value.entries) {
    if (result.length >= 80) break;
    final item = entry.value;
    if (item is String) {
      result[entry.key] = _boundedString(item, maxChars: 4000);
    } else if (item is Map) {
      result[entry.key] = _boundedJsonMap(Map<String, dynamic>.from(item));
    } else if (item is List) {
      result[entry.key] = item.take(80).map((element) {
        if (element is String) return _boundedString(element, maxChars: 1000);
        if (element is Map) {
          return _boundedJsonMap(Map<String, dynamic>.from(element));
        }
        return element;
      }).toList();
    } else if (item == null || item is num || item is bool) {
      result[entry.key] = item;
    } else {
      result[entry.key] = _boundedString(item.toString(), maxChars: 1000);
    }
  }
  return result;
}
