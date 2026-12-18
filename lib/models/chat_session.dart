import 'chat_message.dart';

class ChatSession {
  final String id;
  final String title;
  final List<ChatMessage> messages;
  final DateTime createdAt;
  final DateTime updatedAt;

  ChatSession({
    required this.id,
    required this.title,
    this.messages = const [],
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? createdAt ?? DateTime.now();

  bool get isEmpty => messages.isEmpty;

  ChatSession copyWith({
    String? title,
    List<ChatMessage>? messages,
    DateTime? updatedAt,
  }) {
    return ChatSession(
      id: id,
      title: title ?? this.title,
      messages: messages ?? this.messages,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': _boundedTitle(title),
    'messages': messages.map((message) => message.toJson()).toList(),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory ChatSession.fromJson(Map<dynamic, dynamic> json) {
    final rawMessages = json['messages'];
    final messages = rawMessages is List
        ? rawMessages
              .whereType<Map>()
              .map(ChatMessage.fromJson)
              .toList(growable: false)
        : const <ChatMessage>[];
    final createdAt = DateTime.tryParse(json['createdAt']?.toString() ?? '');
    return ChatSession(
      id: json['id']?.toString() ?? '',
      title: _boundedTitle(json['title']?.toString() ?? '新对话'),
      messages: messages,
      createdAt: createdAt,
      updatedAt:
          DateTime.tryParse(json['updatedAt']?.toString() ?? '') ?? createdAt,
    );
  }

  static String _boundedTitle(String title) {
    final value = title.trim();
    if (value.isEmpty) return '新对话';
    return value.length <= 80 ? value : '${value.substring(0, 80)}…';
  }
}
