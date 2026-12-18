import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

import '../core/database/db_service.dart';
import '../models/ai_settings.dart';
import '../models/chat_message.dart';
import '../models/chat_session.dart';
import '../services/ai_chat_service.dart';
import '../services/workspace_action_service.dart';
import '../views/settings/settings_view.dart';

const String chatSessionsStorageKey = 'ai_chat_sessions_v1';

abstract class ChatHistoryStore {
  List<ChatSession> loadSessions();
  Future<void> saveSessions(List<ChatSession> sessions);
}

/// Hive-backed history. It uses a key separate from AI settings and never
/// serializes the API key or the generated system prompt.
class HiveChatHistoryStore implements ChatHistoryStore {
  static const int maxSessions = 50;

  @override
  List<ChatSession> loadSessions() {
    if (!Hive.isBoxOpen(DBService.settingsBoxName)) return const [];
    final raw = Hive.box(DBService.settingsBoxName).get(chatSessionsStorageKey);
    if (raw is! List) return const [];
    final sessions = <ChatSession>[];
    for (final value in raw) {
      if (value is! Map) continue;
      final session = ChatSession.fromJson(value);
      if (session.id.trim().isNotEmpty) sessions.add(session);
    }
    sessions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return _retained(sessions);
  }

  @override
  Future<void> saveSessions(List<ChatSession> sessions) async {
    if (!Hive.isBoxOpen(DBService.settingsBoxName)) return;
    final sorted = [...sessions]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    await Hive.box(DBService.settingsBoxName).put(
      chatSessionsStorageKey,
      _retained(sorted).map((session) => session.toJson()).toList(),
    );
  }

  // Inbox records are provenance for saved items and must not disappear
  // merely because fifty newer captures have been entered.
  static List<ChatSession> _retained(List<ChatSession> sorted) {
    var conversations = 0;
    return sorted
        .where(
          (session) =>
              session.id.startsWith('inbox:') || conversations++ < maxSessions,
        )
        .toList(growable: false);
  }
}

/// Small deterministic store useful to widget tests and embedders.
class MemoryChatHistoryStore implements ChatHistoryStore {
  List<ChatSession> sessions;

  MemoryChatHistoryStore([List<ChatSession>? initial])
    : sessions = [...?initial];

  @override
  List<ChatSession> loadSessions() => [...sessions];

  @override
  Future<void> saveSessions(List<ChatSession> value) async {
    sessions = [...value];
  }
}

class ChatState {
  final List<ChatSession> sessions;
  final String? activeSessionId;
  final bool busy;
  final String? error;

  const ChatState({
    this.sessions = const [],
    this.activeSessionId,
    this.busy = false,
    this.error,
  });

  ChatSession? get activeSession {
    final id = activeSessionId;
    if (id == null) return null;
    for (final session in sessions) {
      if (session.id == id) return session;
    }
    return null;
  }

  ChatState copyWith({
    List<ChatSession>? sessions,
    String? activeSessionId,
    bool clearActiveSession = false,
    bool? busy,
    String? error,
    bool clearError = false,
  }) {
    return ChatState(
      sessions: sessions ?? this.sessions,
      activeSessionId: clearActiveSession
          ? null
          : activeSessionId ?? this.activeSessionId,
      busy: busy ?? this.busy,
      error: clearError ? null : error ?? this.error,
    );
  }
}

final chatHistoryStoreProvider = Provider<ChatHistoryStore>(
  (ref) => HiveChatHistoryStore(),
);

final chatTransportProvider = Provider<AIChatTransport>(
  (ref) => const HttpAIChatTransport(),
);

final aiChatServiceProvider = Provider<AIChatService>((ref) {
  return AIChatService(transport: ref.watch(chatTransportProvider));
});

final chatToolExecutorProvider = Provider<AIChatToolExecutor>((ref) {
  return WorkspaceActionChatToolExecutor(
    ref.read(workspaceActionServiceProvider),
  );
});

final chatControllerProvider = NotifierProvider<ChatController, ChatState>(
  ChatController.new,
);

// A short alias keeps the provider discoverable for integrations that call it
// simply `chatProvider`.
final chatProvider = chatControllerProvider;

class WorkspaceActionChatToolExecutor implements AIChatToolExecutor {
  final WorkspaceActionService service;

  const WorkspaceActionChatToolExecutor(this.service);

  @override
  List<Map<String, dynamic>> get toolDefinitions =>
      WorkspaceActionService.toolDefinitions;

  @override
  Future<Map<String, dynamic>> execute(
    String name,
    Map<String, dynamic> arguments,
  ) => service.execute(name, arguments);

  @override
  Future<Map<String, dynamic>> undo(String changeId) => service.undo(changeId);
}

class ChatController extends Notifier<ChatState> {
  ChatHistoryStore get _store => ref.read(chatHistoryStoreProvider);
  ChatCancellationToken? _cancellation;
  bool _historySaveFailed = false;
  String? _pendingCaptureSessionId;
  static const _historyFailureMessage = '聊天记录暂时没有保存成功，但已经完成的修改仍然保留。';

  @override
  ChatState build() {
    final sessions = _sort(_store.loadSessions());
    ref.onDispose(() => _cancellation?.cancel());
    return ChatState(
      sessions: sessions,
      activeSessionId: sessions.isEmpty ? null : sessions.first.id,
    );
  }

  void newConversation() {
    if (state.busy) return;
    final session = ChatSession(id: const Uuid().v4(), title: '新对话');
    final sessions = _sort([session, ...state.sessions]);
    state = state.copyWith(
      sessions: sessions,
      activeSessionId: session.id,
      clearError: true,
    );
    _persist(sessions);
  }

  /// Records an already processed capture. This must never send it through
  /// the model again: the referenced items already exist in the workspace.
  Future<String> recordCapture({
    required String sourceId,
    required String sourceText,
    required String reply,
    List<Map<String, dynamic>> items = const [],
    Map<String, dynamic>? pendingAction,
    bool activate = false,
  }) async {
    final id = 'inbox:$sourceId';
    if (activate && state.busy) _pendingCaptureSessionId = id;
    if (state.sessions.any((session) => session.id == id)) {
      if (activate && !state.busy) selectSession(id);
      return id;
    }
    final firstLine = sourceText.trim().split('\n').first;
    final title = firstLine.length > 30
        ? '${firstLine.substring(0, 30)}…'
        : firstLine;
    final session = ChatSession(
      id: id,
      title: '收件箱 · $title',
      messages: [
        ChatMessage.user(content: sourceText),
        ChatMessage.assistant(content: reply),
        if (pendingAction != null)
          ChatMessage(
            role: 'assistant',
            name: 'inbox_pending_action',
            content: '以下操作尚未执行，等待确认：${jsonEncode(pendingAction)}',
            toolResult: {'pendingAction': pendingAction},
          ),
        for (final item in items)
          ChatMessage(
            role: 'assistant',
            name: 'inbox_capture',
            // Text is also available to the next model turn, including IDs,
            // while the UI renders the structured record as an editable card.
            content: item['type'] == 'draft'
                ? '收件箱仅保存了原文，尚未创建待办或事件，可继续整理：${jsonEncode(item)}'
                : '收件箱已保存的条目（无需重复创建）：${jsonEncode(item)}',
            toolResult: {
              'ok': true,
              'summary': item['title']?.toString() ?? '已保存的条目',
              'data': item,
            },
          ),
      ],
    );
    final sessions = _sort([session, ...state.sessions]);
    state = state.copyWith(
      sessions: sessions,
      activeSessionId: activate && !state.busy ? id : state.activeSessionId,
    );
    if (!await _saveSessions(sessions)) {
      state = state.copyWith(error: _historyFailureMessage);
    }
    return id;
  }

  Future<void> appendCaptureReply(String sessionId, String reply) async {
    final session = state.sessions
        .where((item) => item.id == sessionId)
        .firstOrNull;
    if (session == null) return;
    final updated = session.copyWith(
      messages: [
        ...session.messages,
        ChatMessage.assistant(content: reply),
      ],
    );
    final sessions = _sort([
      updated,
      ...state.sessions.where((item) => item.id != sessionId),
    ]);
    state = state.copyWith(sessions: sessions);
    if (!await _saveSessions(sessions)) {
      state = state.copyWith(error: _historyFailureMessage);
    }
  }

  void selectSession(String id) {
    if (state.busy) return;
    if (!state.sessions.any((session) => session.id == id)) return;
    state = state.copyWith(activeSessionId: id, clearError: true);
  }

  void deleteSession(String id) {
    if (state.busy) return;
    final sessions = state.sessions
        .where((session) => session.id != id)
        .toList();
    final active = state.activeSessionId == id;
    state = state.copyWith(
      sessions: sessions,
      activeSessionId: active
          ? (sessions.isEmpty ? null : sessions.first.id)
          : state.activeSessionId,
      clearActiveSession: active && sessions.isEmpty,
      clearError: true,
    );
    _persist(sessions);
  }

  void stop() => _cancellation?.cancel();

  void clearError() {
    if (state.error != null) {
      state = state.copyWith(clearError: true);
    }
  }

  Future<void> send(String input) async {
    final text = input.trim();
    if (text.isEmpty || state.busy) return;

    var session = state.activeSession;
    session ??= ChatSession(id: const Uuid().v4(), title: '新对话');
    final requestSession = session;
    final sessionsWithSession = [
      ...state.sessions.where((item) => item.id != requestSession.id),
      requestSession,
    ];
    state = state.copyWith(
      sessions: _sort(sessionsWithSession),
      activeSessionId: requestSession.id,
      busy: true,
      clearError: true,
    );
    _historySaveFailed = false;
    final token = ChatCancellationToken();
    _cancellation = token;
    try {
      final settings = ref.read(aiSettingsProvider);
      if (!settings.enabled || !settings.isConfigured) {
        final unavailable = _appendUnavailable(requestSession, text, settings);
        await _finish(unavailable, error: null);
        return;
      }
      final result = await ref
          .read(aiChatServiceProvider)
          .send(
            session: requestSession,
            userText: text,
            settings: settings,
            tools: ref.read(chatToolExecutorProvider),
            cancellation: token,
            onProgress: (messages) async {
              final progressive = requestSession.copyWith(
                title: _titleFrom(requestSession, text),
                messages: messages,
              );
              final progressiveSessions = _sort([
                ...state.sessions.where((item) => item.id != progressive.id),
                progressive,
              ]);
              state = state.copyWith(
                sessions: progressiveSessions,
                activeSessionId: progressive.id,
                busy: true,
              );
              final saved = await _saveSessions(progressiveSessions);
              if (!saved) {
                _historySaveFailed = true;
                state = state.copyWith(error: _historyFailureMessage);
              }
            },
          );
      await _finish(result.session, error: result.error);
    } catch (_) {
      final latest = _latestRequestSession(requestSession, text);
      await _finish(latest, error: '这次对话没有完成，已保留你的消息，可以继续发送。');
    } finally {
      if (identical(_cancellation, token)) _cancellation = null;
    }
  }

  Future<void> undoToolMessage(ChatMessage message) async {
    final changeId = message.toolResult?['changeId']?.toString();
    if (changeId == null || changeId.trim().isEmpty || state.busy) return;
    final session = state.activeSession;
    if (session == null) return;
    state = state.copyWith(busy: true, clearError: true);
    _historySaveFailed = false;
    Map<String, dynamic> result;
    try {
      result = await ref.read(chatToolExecutorProvider).undo(changeId);
    } catch (error) {
      state = state.copyWith(busy: false, error: '撤销没有完成，请稍后重试。');
      return;
    }
    final original = message.toolResult ?? const <String, dynamic>{};
    final updatedResult = <String, dynamic>{...original, 'undo': result};
    final updatedMessage = message.copyWith(
      content: jsonEncode(updatedResult),
      toolResult: updatedResult,
    );
    final updated = session.copyWith(
      messages: [
        for (final item in session.messages)
          if (item.id == message.id) updatedMessage else item,
      ],
    );
    await _finish(
      updated,
      error: result['ok'] == true ? null : _errorOf(result),
    );
  }

  Future<void> _finish(ChatSession session, {required String? error}) async {
    final sessions = _sort([
      ...state.sessions.where((item) => item.id != session.id),
      session,
    ]);
    final progressSaveFailed = _historySaveFailed;
    _historySaveFailed = false;
    final activeId = _pendingCaptureSessionId ?? session.id;
    _pendingCaptureSessionId = null;
    state = state.copyWith(
      sessions: sessions,
      activeSessionId: activeId,
      busy: false,
      error: _withHistoryWarning(error, progressSaveFailed),
      clearError: error == null && !progressSaveFailed,
    );
    if (!await _saveSessions(sessions)) {
      state = state.copyWith(
        busy: false,
        error: _withHistoryWarning(
          _withHistoryWarning(error, progressSaveFailed),
          true,
        ),
      );
    }
  }

  void _persist(List<ChatSession> sessions) {
    // UI actions are synchronous from the caller's perspective. Hive writes
    // are awaited by send/undo; this best-effort write still survives normal
    // app shutdown and keeps tests free of unhandled futures.
    unawaited(() async {
      if (!await _saveSessions(sessions)) {
        state = state.copyWith(error: _historyFailureMessage);
      }
    }());
  }

  Future<bool> _saveSessions(List<ChatSession> sessions) async {
    try {
      await _store.saveSessions(sessions);
      return true;
    } catch (_) {
      return false;
    }
  }

  ChatSession _latestRequestSession(ChatSession request, String text) {
    final current = state.activeSession;
    final candidate = current?.id == request.id ? current! : request;
    final alreadyHasMessage = candidate.messages.reversed
        .take(8)
        .any((message) => message.isUser && message.content == text);
    if (alreadyHasMessage) return candidate;
    return candidate.copyWith(
      title: _titleFrom(candidate, text),
      messages: [
        ...candidate.messages,
        ChatMessage.user(content: text),
      ],
    );
  }

  static String? _withHistoryWarning(String? error, bool failed) {
    if (!failed) return error;
    if (error?.contains(_historyFailureMessage) == true) return error;
    if (error == null || error.trim().isEmpty) return _historyFailureMessage;
    return '$error\n$_historyFailureMessage';
  }

  static ChatSession _appendUnavailable(
    ChatSession session,
    String text,
    AISettings settings,
  ) {
    final reason = !settings.enabled
        ? 'AI 还没有开启。你可以先把要做的事写在这里，之后再到设置里连接 AI。'
        : 'AI 连接信息还不完整。消息已保留；到设置里填好服务地址、密钥和模型后，可以继续这段对话。';
    return session.copyWith(
      title: _titleFrom(session, text),
      messages: [
        ...session.messages,
        ChatMessage.user(content: text),
        ChatMessage.assistant(content: reason),
      ],
    );
  }

  static String _titleFrom(ChatSession session, String text) {
    if (session.title != '新对话') return session.title;
    final line = text.split(RegExp(r'\r?\n')).first.trim();
    return line.length <= 36 ? line : '${line.substring(0, 36)}…';
  }

  static String? _errorOf(Map<String, dynamic> result) {
    final value = result['error']?.toString().trim();
    return value == null || value.isEmpty ? '撤销没有完成。' : value;
  }

  static List<ChatSession> _sort(List<ChatSession> sessions) {
    final copy = [...sessions];
    copy.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return copy;
  }
}
