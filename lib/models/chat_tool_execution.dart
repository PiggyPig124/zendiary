import 'chat_message.dart';

/// A user-facing record of one tool call made during a chat turn.
///
/// The durable source of truth is still the tool-role [ChatMessage]. This
/// value is convenient for progress reporting and tests, and intentionally
/// keeps only bounded arguments/results.
class ChatToolExecution {
  final String callId;
  final String name;
  final Map<String, dynamic> arguments;
  final Map<String, dynamic> result;
  final ChatMessage message;

  const ChatToolExecution({
    required this.callId,
    required this.name,
    required this.arguments,
    required this.result,
    required this.message,
  });

  bool get ok => result['ok'] == true;
  String? get changeId => result['changeId']?.toString();
  String get summary => result['summary']?.toString().trim().isNotEmpty == true
      ? result['summary'].toString()
      : ok
      ? '已完成：$name'
      : result['error']?.toString() ?? '这次操作没有完成';
}
