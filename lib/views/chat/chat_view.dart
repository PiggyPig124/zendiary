import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../core/database/db_service.dart';
import '../../core/theme/zen_theme.dart';
import '../../models/chat_message.dart';
import '../../models/chat_session.dart';
import '../../models/diary_entry.dart';
import '../../models/notebook_entry.dart';
import '../../models/pending_action_preview.dart';
import '../../models/reminder_rule.dart';
import '../../models/todo_task.dart';
import '../../models/unified_item.dart';
import '../../providers/app_providers.dart';
import '../../providers/chat_provider.dart';
import '../../providers/notebook_provider.dart';
import '../../providers/reminder_rule_provider.dart';
import '../../services/pending_action_service.dart';
import '../../services/pending_confirmation_service.dart';
import '../../services/workspace_action_service.dart';
import '../settings/settings_view.dart';
import '../navigation_state.dart';
import '../reminder/reminder_editor.dart';
import '../workspace/workspace_views.dart'
    show pickExplicitReminderTime, showUnifiedItemEditor;

// ChatView is recreated when the main navigation changes. Keep unsent text in
// memory for that app lifetime, keyed by the history store and session, so a
// draft cannot be shown in a different conversation. The empty key represents
// the composer before the first message creates a session.
final Expando<Map<String, String>> _chatDraftsByStore =
    Expando<Map<String, String>>('chat drafts');
const _draftWithoutSessionKey = '';

/// A calm, persistent conversation with the workspace assistant.
///
/// The assistant can use workspace tools, but the conversation keeps the
/// concrete result of every call visible and offers Undo when a change id is
/// returned. The page intentionally does not prescribe a next task.
class ChatView extends ConsumerStatefulWidget {
  const ChatView({super.key});

  @override
  ConsumerState<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends ConsumerState<ChatView> {
  final _inputController = TextEditingController();
  final _inputFocus = FocusNode();
  final _scrollController = ScrollController();
  String? _latestScrollKey;
  ChatHistoryStore? _draftStore;
  Map<String, String>? _drafts;
  String? _draftSessionKey;

  @override
  void dispose() {
    _rememberDraft();
    _inputController.dispose();
    _inputFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _send() {
    final text = _inputController.text.trim();
    if (text.isEmpty || ref.read(chatControllerProvider).busy) return;
    _clearDraft();
    unawaited(ref.read(chatControllerProvider.notifier).send(text));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.enter ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    // Let an IME finish a composing phrase first. The next Enter then sends
    // the completed message; Shift+Enter remains a normal newline.
    if (_inputController.value.composing.isValid &&
        !_inputController.value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    _send();
    return KeyEventResult.handled;
  }

  void _newConversation() {
    _rememberDraft();
    ref.read(chatControllerProvider.notifier).newConversation();
  }

  void _selectSession(String id) {
    _rememberDraft();
    ref.read(chatControllerProvider.notifier).selectSession(id);
  }

  void _deleteSession(String id) {
    _rememberDraft();
    _drafts?.remove(id);
    if (ref.read(chatControllerProvider).activeSessionId == id) {
      // Do not let the build caused by deletion save this draft back under
      // the removed session before the next session is restored.
      _draftSessionKey = null;
      _inputController.clear();
    }
    ref.read(chatControllerProvider.notifier).deleteSession(id);
  }

  Map<String, String> _draftsFor(ChatHistoryStore store) {
    return _chatDraftsByStore[store] ??= <String, String>{};
  }

  void _syncDraftForSession(ChatHistoryStore store, String? sessionId) {
    if (!identical(_draftStore, store)) {
      _rememberDraft();
      _draftStore = store;
      _drafts = _draftsFor(store);
      _draftSessionKey = null;
    } else {
      _drafts ??= _draftsFor(store);
    }

    final key = sessionId ?? _draftWithoutSessionKey;
    if (_draftSessionKey == key) return;

    _rememberDraft();
    _draftSessionKey = key;
    final draft = _drafts?[key] ?? '';
    if (_inputController.text == draft) return;
    _inputController.value = TextEditingValue(
      text: draft,
      selection: TextSelection.collapsed(offset: draft.length),
    );
  }

  void _rememberDraft() {
    final key = _draftSessionKey;
    final drafts = _drafts;
    if (key == null || drafts == null) return;
    final text = _inputController.text;
    if (text.isEmpty) {
      drafts.remove(key);
    } else {
      drafts[key] = text;
    }
  }

  void _clearDraft() {
    final key = _draftSessionKey;
    if (key != null) _drafts?.remove(key);
    _inputController.clear();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chatControllerProvider);
    final pendingRevision = ref.watch(pendingInboxRevisionProvider);
    final aiSettings = ref.watch(aiSettingsProvider);
    final session = state.activeSession;
    _syncDraftForSession(ref.read(chatHistoryStoreProvider), session?.id);
    final configured = aiSettings.enabled && aiSettings.isConfigured;
    if (session != null && session.messages.isNotEmpty) {
      _scrollToLatest(session, pendingRevision);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 760;
        return Container(
          color: ZenTheme.backgroundCanvas,
          child: Column(
            children: [
              _Header(
                busy: state.busy,
                narrow: narrow,
                onNew: state.busy ? null : _newConversation,
                onHistory: narrow ? () => _showHistory(context, state) : null,
              ),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!narrow)
                      _HistoryPane(
                        sessions: state.sessions,
                        activeId: state.activeSessionId,
                        busy: state.busy,
                        onSelect: _selectSession,
                        onDelete: _deleteSession,
                      ),
                    Expanded(
                      child: Column(
                        children: [
                          if (!configured)
                            _ConfigurationBanner(
                              enabled: aiSettings.enabled,
                              onSettings: () => ref
                                  .read(navIndexProvider.notifier)
                                  .setIndex(navIndexSettings),
                            ),
                          if (session == null || session.messages.isEmpty)
                            const Expanded(child: _EmptyChat())
                          else
                            Expanded(
                              child: _MessageList(
                                messages: session.messages,
                                controller: _scrollController,
                                busy: state.busy,
                                onUndo: (message) => ref
                                    .read(chatControllerProvider.notifier)
                                    .undoToolMessage(message),
                                sessionId: session.id,
                                inboxSourceId: _inboxSourceId(session.id),
                              ),
                            ),
                          if (state.error != null)
                            _ErrorBanner(
                              text: state.error!,
                              onDismiss: () => ref
                                  .read(chatControllerProvider.notifier)
                                  .clearError(),
                            ),
                          if (!narrow && session == null)
                            const SizedBox(height: 4),
                          _Composer(
                            controller: _inputController,
                            focusNode: _inputFocus,
                            busy: state.busy,
                            onKeyEvent: _onKey,
                            onSend: _send,
                            onStop: () => ref
                                .read(chatControllerProvider.notifier)
                                .stop(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _scrollToLatest(ChatSession session, int pendingRevision) {
    final key = '${session.id}:${session.messages.length}:$pendingRevision';
    if (_latestScrollKey == key) return;
    _latestScrollKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  void _showHistory(BuildContext context, ChatState state) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: 420,
          child: _HistoryPane(
            sessions: state.sessions,
            activeId: state.activeSessionId,
            busy: state.busy,
            compact: true,
            onSelect: (id) {
              _selectSession(id);
              Navigator.of(context).pop();
            },
            onDelete: _deleteSession,
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final bool busy;
  final bool narrow;
  final VoidCallback? onNew;
  final VoidCallback? onHistory;

  const _Header({
    required this.busy,
    required this.narrow,
    required this.onNew,
    required this.onHistory,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: ZenTheme.borderSubtle)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.forum_outlined,
            color: ZenTheme.accentMatcha,
            size: 21,
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('AI 对话', style: ZenTheme.headingPage),
                SizedBox(height: 2),
                Text('把想做的事告诉我，条目和提醒会留在这里。', style: ZenTheme.labelSmall),
              ],
            ),
          ),
          if (onHistory != null)
            IconButton(
              tooltip: '对话记录',
              onPressed: onHistory,
              icon: const Icon(Icons.history, size: 20),
            ),
          TextButton.icon(
            onPressed: onNew,
            icon: const Icon(Icons.add, size: 17),
            label: Text(narrow ? '新对话' : '新建对话'),
          ),
          if (busy)
            const Padding(
              padding: EdgeInsets.only(left: 8),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 1.8),
              ),
            ),
        ],
      ),
    );
  }
}

class _HistoryPane extends StatelessWidget {
  final List<ChatSession> sessions;
  final String? activeId;
  final bool busy;
  final bool compact;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onDelete;

  const _HistoryPane({
    required this.sessions,
    required this.activeId,
    required this.busy,
    required this.onSelect,
    required this.onDelete,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: compact ? double.infinity : 224,
      decoration: const BoxDecoration(
        color: ZenTheme.backgroundMuted,
        border: Border(right: BorderSide(color: ZenTheme.borderSubtle)),
      ),
      child: sessions.isEmpty
          ? const Center(child: Text('还没有对话', style: ZenTheme.emptyState))
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 16),
              itemCount: sessions.length,
              separatorBuilder: (_, _) => const SizedBox(height: 2),
              itemBuilder: (context, index) {
                final session = sessions[index];
                return Material(
                  color: session.id == activeId
                      ? ZenTheme.interactivePressed
                      : Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ZenTheme.radiusMd),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    dense: true,
                    selected: session.id == activeId,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(ZenTheme.radiusMd),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    minVerticalPadding: 6,
                    title: Text(
                      session.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ZenTheme.textStyle(fontSize: 13),
                    ),
                    subtitle: session.messages.isEmpty
                        ? const Text('空对话', style: ZenTheme.labelSmall)
                        : Text(
                            '${session.messages.length} 条消息',
                            style: ZenTheme.labelSmall,
                          ),
                    trailing: IconButton(
                      tooltip: '删除对话',
                      onPressed: busy ? null : () => onDelete(session.id),
                      icon: const Icon(Icons.delete_outline, size: 17),
                      visualDensity: VisualDensity.compact,
                    ),
                    onTap: busy ? null : () => onSelect(session.id),
                  ),
                );
              },
            ),
    );
  }
}

class _EmptyChat extends ConsumerWidget {
  const _EmptyChat();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configured = ref.watch(aiSettingsProvider).isConfigured;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.chat_bubble_outline,
                size: 38,
                color: ZenTheme.accentMatcha,
              ),
              const SizedBox(height: 12),
              const Text('想整理什么，直接告诉我', style: ZenTheme.headingZen),
              const SizedBox(height: 8),
              Text(
                configured
                    ? '我可以查询、创建和修改你的待办与提醒。每次修改都会显示在对话里。'
                    : '先把想法写下来也可以。连接 AI 后，这里可以帮你整理待办和提醒。',
                textAlign: TextAlign.center,
                style: ZenTheme.labelLarge,
              ),
              const SizedBox(height: 16),
              const Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  _PromptHint('把明天的考试加到待办'),
                  _PromptHint('列出这周的提醒'),
                  _PromptHint('把这个提醒改到晚上八点'),
                ],
              ),
              if (!configured) ...[
                const SizedBox(height: 18),
                OutlinedButton.icon(
                  onPressed: () => ref
                      .read(navIndexProvider.notifier)
                      .setIndex(navIndexSettings),
                  icon: const Icon(Icons.settings_outlined, size: 17),
                  label: const Text('去设置 AI'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ConfigurationBanner extends StatelessWidget {
  final bool enabled;
  final VoidCallback onSettings;

  const _ConfigurationBanner({required this.enabled, required this.onSettings});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: ZenTheme.backgroundWarm,
        border: Border.all(color: ZenTheme.borderWarm),
        borderRadius: BorderRadius.circular(ZenTheme.radiusMd),
      ),
      child: Row(
        children: [
          const Icon(Icons.tune_outlined, size: 17, color: ZenTheme.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              enabled ? 'AI 连接信息还不完整，消息仍会保留在这里。' : 'AI 还没有开启，消息仍会保留在这里。',
              style: ZenTheme.labelSmall,
            ),
          ),
          TextButton(onPressed: onSettings, child: const Text('去设置')),
        ],
      ),
    );
  }
}

class _PromptHint extends StatelessWidget {
  final String text;
  const _PromptHint(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: ZenTheme.backgroundCard,
        border: Border.all(color: ZenTheme.borderCard),
        borderRadius: BorderRadius.circular(ZenTheme.radiusFull),
      ),
      child: Text(text, style: ZenTheme.labelSmall),
    );
  }
}

String? _inboxSourceId(String? sessionId) {
  const prefix = 'inbox:';
  if (sessionId == null || !sessionId.startsWith(prefix)) return null;
  final sourceId = sessionId.substring(prefix.length).trim();
  return sourceId.isEmpty ? null : sourceId;
}

class _MessageList extends ConsumerWidget {
  final List<ChatMessage> messages;
  final ScrollController controller;
  final bool busy;
  final ValueChanged<ChatMessage> onUndo;
  final String? sessionId;
  final String? inboxSourceId;

  const _MessageList({
    required this.messages,
    required this.controller,
    required this.busy,
    required this.onUndo,
    this.sessionId,
    this.inboxSourceId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sourceId = inboxSourceId;
    final isInbox = sourceId != null && sessionId != null;
    if (isInbox) {
      // Hive-backed queues are watched through a lightweight revision signal.
      // The signal itself is safe when the settings box is not open, which is
      // common in isolated chat widget tests.
      ref.watch(pendingInboxRevisionProvider);
    }
    final visibleMessages = messages
        .where((message) => !_isPendingActionMetadata(message))
        .toList(growable: false);
    final pendingReminders = isInbox
        ? _pendingRemindersFor(ref, sourceId)
        : const <PendingReminderRecord>[];
    final pendingActions = isInbox
        ? _pendingActionsFor(messages)
        : const <PendingActionPreview>[];
    final extraCount = pendingReminders.length + pendingActions.length;
    return ListView.builder(
      controller: controller,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      itemCount: visibleMessages.length + extraCount,
      itemBuilder: (context, index) {
        if (index >= visibleMessages.length) {
          final pendingIndex = index - visibleMessages.length;
          if (pendingIndex < pendingReminders.length) {
            final pending = pendingReminders[pendingIndex];
            return _ChatPendingReminderCard(
              confirmation: AiReminderConfirmation(
                entry: pending.entry,
                intent: pending.intent,
              ),
              enabled: !busy,
              needsSchedule: _reminderNeedsSchedule(ref, pending),
              onConfirm: () => unawaited(
                _confirmChatReminder(context, ref, sessionId!, pending),
              ),
              onDismiss: () => unawaited(
                _dismissChatReminder(context, ref, sessionId!, pending),
              ),
            );
          }
          final action = pendingActions[pendingIndex - pendingReminders.length];
          return _ChatPendingActionCard(
            preview: action,
            enabled: !busy,
            onConfirm: () =>
                unawaited(_confirmChatAction(context, ref, sessionId!, action)),
            onDismiss: () =>
                unawaited(_dismissChatAction(context, ref, sessionId!, action)),
          );
        }
        final message = visibleMessages[index];
        if (message.isTool) {
          return _ToolMessage(message: message, busy: busy, onUndo: onUndo);
        }
        if (message.toolResult != null) {
          return _ToolMessage(message: message, busy: busy, onUndo: onUndo);
        }
        if (message.content.trim().isEmpty) return const SizedBox.shrink();
        return _TextMessage(message: message);
      },
    );
  }
}

bool _isPendingActionMetadata(ChatMessage message) {
  return message.name == 'inbox_pending_action' &&
      _pendingActionMetadata(message) != null;
}

PendingActionPreview? _pendingActionMetadata(ChatMessage message) {
  final structured = message.toolResult?['pendingAction'];
  if (structured is Map) {
    try {
      return PendingActionPreview.fromJson(structured);
    } catch (_) {
      return null;
    }
  }
  // Keep old inbox sessions readable when they only persisted the JSON
  // payload in content. The raw metadata message is still hidden from UI.
  const prefix = '以下操作尚未执行，等待确认：';
  if (message.name != 'inbox_pending_action' ||
      !message.content.startsWith(prefix)) {
    return null;
  }
  try {
    final value = jsonDecode(message.content.substring(prefix.length));
    return value is Map ? PendingActionPreview.fromJson(value) : null;
  } on FormatException {
    return null;
  }
}

List<PendingReminderRecord> _pendingRemindersFor(
  WidgetRef ref,
  String sourceId,
) {
  if (!Hive.isBoxOpen(DBService.settingsBoxName)) {
    return const <PendingReminderRecord>[];
  }
  try {
    final entries = _tryWatchEntries(ref);
    final rules = _tryWatchRules(ref);
    final todos = _tryWatchTodos(ref);
    return PendingConfirmationService.loadAll()
        .where((record) {
          if (record.entry.id != sourceId) return false;
          // A deleted source or an already-created rule leaves an old queue item
          // behind after an edit. Do not offer a second confirmation for it.
          if (entries != null &&
              !entries.any((entry) => entry.id == record.entry.id)) {
            return false;
          }
          if (rules == null || todos == null) return true;
          return !_reminderAlreadyConfirmed(record, rules, todos);
        })
        .toList(growable: false);
  } catch (_) {
    return const <PendingReminderRecord>[];
  }
}

List<PendingActionPreview> _pendingActionsFor(List<ChatMessage> messages) {
  if (!Hive.isBoxOpen(DBService.settingsBoxName)) {
    return const <PendingActionPreview>[];
  }
  try {
    final pending = PendingActionService.loadAll();
    final matched = <PendingActionPreview>[];
    final seen = <String>{};
    for (final message in messages) {
      final metadata = _pendingActionMetadata(message);
      if (metadata == null) continue;
      final key = _pendingActionKey(metadata);
      if (!seen.add(key)) continue;
      for (final current in pending) {
        if (_samePendingAction(current, metadata)) {
          matched.add(current);
          break;
        }
      }
    }
    return matched;
  } catch (_) {
    return const <PendingActionPreview>[];
  }
}

String _pendingActionKey(PendingActionPreview preview) =>
    '${preview.type.name}|${preview.createdAt.toIso8601String()}|${preview.reason}';

bool _samePendingAction(
  PendingActionPreview actual,
  PendingActionPreview expected,
) {
  return actual.type == expected.type &&
      actual.createdAt == expected.createdAt &&
      actual.reason == expected.reason;
}

List<DiaryEntry>? _tryWatchEntries(WidgetRef ref) {
  try {
    return ref.watch(allEntriesProvider);
  } catch (_) {
    return null;
  }
}

List<TodoTask>? _tryWatchTodos(WidgetRef ref) {
  try {
    return ref.watch(todoListProvider);
  } catch (_) {
    return null;
  }
}

List<ReminderRule>? _tryWatchRules(WidgetRef ref) {
  try {
    return ref.watch(reminderRuleProvider);
  } catch (_) {
    return null;
  }
}

bool _reminderAlreadyConfirmed(
  PendingReminderRecord record,
  List<ReminderRule> rules,
  List<TodoTask> todos,
) {
  final entryId = record.entry.id;
  final sourceTodos = todos.where((todo) => todo.sourceEntryId == entryId);
  final sourceTodoIds = sourceTodos.map((todo) => todo.id).toSet();
  final recurringReminder = const [
    'daily',
    'weekly',
    'every_n_days',
    'monthly',
  ].contains(record.intent.reminder.scheduleType);
  return rules.any(
    (rule) =>
        rule.isActive &&
        ((rule.targetType == 'event' && rule.targetId == entryId) ||
            (rule.targetType == 'todo' &&
                record.entry.category == 'todo' &&
                sourceTodoIds.contains(rule.targetId) &&
                (rule.isCustomReminder ||
                    (recurringReminder &&
                        const [
                          'daily',
                          'weekly',
                          'every_n_days',
                          'monthly',
                        ].contains(rule.scheduleType)) ||
                    (!recurringReminder && rule.note == '事项提醒')))),
  );
}

bool _reminderNeedsSchedule(WidgetRef ref, PendingReminderRecord record) {
  if (record.entry.category != 'todo') return false;
  final recurring = const [
    'daily',
    'weekly',
    'every_n_days',
    'monthly',
  ].contains(record.intent.reminder.scheduleType);
  if (record.intent.scheduledAt != null) return false;
  final todos = _tryWatchTodos(ref);
  if (todos == null) return true;
  final sourceTodos = todos.where(
    (todo) => todo.sourceEntryId == record.entry.id,
  );
  if (recurring) {
    return sourceTodos.isEmpty ||
        sourceTodos.any((todo) => todo.scheduledAt == null);
  }
  if (record.intent.todoDeadline != null) return false;
  return sourceTodos.isEmpty ||
      sourceTodos.any(
        (todo) => todo.scheduledAt == null && todo.deadline == null,
      );
}

PendingReminderRecord? _loadPendingReminder(String sourceId) {
  if (!Hive.isBoxOpen(DBService.settingsBoxName)) return null;
  try {
    for (final record in PendingConfirmationService.loadAll()) {
      if (record.entry.id == sourceId) return record;
    }
  } catch (_) {
    return null;
  }
  return null;
}

Future<void> _confirmChatReminder(
  BuildContext context,
  WidgetRef ref,
  String sessionId,
  PendingReminderRecord pending,
) async {
  final history = ref.read(chatControllerProvider.notifier);
  final currentPending = _loadPendingReminder(pending.entry.id);
  if (currentPending == null) {
    _refreshPendingInbox(ref);
    return;
  }
  // The entry may have been edited after the card was rendered. Confirmation
  // must use the latest source item so an edit cannot recreate an old rule.
  final entries = _tryWatchEntries(ref);
  if (entries == null) {
    _showChatActionError(context, '条目还没有准备好，请稍后再试。');
    return;
  }
  DiaryEntry? latestEntry;
  for (final entry in entries) {
    if (entry.id == pending.entry.id) {
      latestEntry = entry;
      break;
    }
  }
  final currentEntry = latestEntry;
  if (currentEntry == null) {
    PendingConfirmationService.clear(currentPending.entry.id);
    _refreshPendingInbox(ref);
    await _flushCaptureChanges();
    await history.appendCaptureReply(sessionId, '原收件箱条目已不存在，已清理待确认提醒。');
    return;
  }
  final latestPending = PendingReminderRecord(
    entry: currentEntry,
    intent: currentPending.intent,
  );
  final rules = _tryWatchRules(ref);
  final todos = _tryWatchTodos(ref);
  if (rules != null &&
      todos != null &&
      _reminderAlreadyConfirmed(latestPending, rules, todos)) {
    PendingConfirmationService.clear(currentPending.entry.id);
    _refreshPendingInbox(ref);
    await _flushCaptureChanges();
    await history.appendCaptureReply(sessionId, '提醒已经存在，已清理重复的待确认项。');
    return;
  }
  final confirmation = AiReminderConfirmation(
    entry: currentEntry,
    intent: currentPending.intent,
  );
  DateTime? explicitReminderAt;
  if (_reminderNeedsSchedule(ref, latestPending)) {
    explicitReminderAt = await pickExplicitReminderTime(context);
    if (explicitReminderAt == null || !context.mounted) return;
  }
  bool confirmed;
  try {
    confirmed = ref
        .read(allEntriesProvider.notifier)
        .confirmAiReminder(
          confirmation,
          explicitReminderAt: explicitReminderAt,
        );
  } catch (_) {
    _showChatActionError(context, '提醒还没有确认成功，请稍后重试。');
    return;
  }
  if (!confirmed) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('提醒还没有确认成功，请先选择明确的提醒时刻。')));
    }
    return;
  }
  PendingConfirmationService.clear(currentPending.entry.id);
  _refreshPendingInbox(ref);
  await _flushCaptureChanges();
  await history.appendCaptureReply(
    sessionId,
    '已确认提醒：${currentEntry.aiSummary ?? currentEntry.content}',
  );
}

Future<void> _dismissChatReminder(
  BuildContext context,
  WidgetRef ref,
  String sessionId,
  PendingReminderRecord pending,
) async {
  final history = ref.read(chatControllerProvider.notifier);
  try {
    final current = _loadPendingReminder(pending.entry.id);
    if (current == null) {
      _refreshPendingInbox(ref);
      return;
    }
    PendingConfirmationService.clear(current.entry.id);
    _refreshPendingInbox(ref);
    await _flushCaptureChanges();
    await history.appendCaptureReply(
      sessionId,
      '已取消提醒：${current.entry.aiSummary ?? current.entry.content}',
    );
  } catch (_) {
    if (context.mounted) {
      _showChatActionError(context, '提醒还没有取消成功，请稍后重试。');
    }
  }
}

Future<void> _confirmChatAction(
  BuildContext context,
  WidgetRef ref,
  String sessionId,
  PendingActionPreview preview,
) async {
  final history = ref.read(chatControllerProvider.notifier);
  try {
    final current = _loadMatchingPendingAction(preview);
    if (current == null) {
      _refreshPendingInbox(ref);
      return;
    }
    final rules = ref.read(reminderRuleProvider.notifier);
    if (current.type == PendingActionType.lowLoad) {
      rules.pauseRules(current.rules.map((rule) => rule.id));
      ref
          .read(lowLoadStatusProvider.notifier)
          .activate(
            LowLoadStatus(
              active: true,
              reason: current.reason,
              startedAt: DateTime.now(),
              until: current.rangeEnd,
              affectedCount: current.affectedCount,
            ),
          );
    } else {
      rules.disableRules(current.rules.map((rule) => rule.id));
    }
    PendingActionService.clear(current);
    _refreshPendingInbox(ref);
    await _flushCaptureChanges();
    await history.appendCaptureReply(sessionId, '已确认操作：${current.title}');
  } catch (_) {
    if (context.mounted) {
      _showChatActionError(context, '操作还没有确认成功，请稍后重试。');
    }
  }
}

Future<void> _dismissChatAction(
  BuildContext context,
  WidgetRef ref,
  String sessionId,
  PendingActionPreview preview,
) async {
  final history = ref.read(chatControllerProvider.notifier);
  try {
    final current = _loadMatchingPendingAction(preview);
    if (current == null) {
      _refreshPendingInbox(ref);
      return;
    }
    PendingActionService.clear(current);
    _refreshPendingInbox(ref);
    await _flushCaptureChanges();
    await history.appendCaptureReply(sessionId, '已取消操作：${current.title}');
  } catch (_) {
    if (context.mounted) {
      _showChatActionError(context, '操作还没有取消成功，请稍后重试。');
    }
  }
}

PendingActionPreview? _loadMatchingPendingAction(
  PendingActionPreview expected,
) {
  if (!Hive.isBoxOpen(DBService.settingsBoxName)) return null;
  try {
    for (final current in PendingActionService.loadAll()) {
      if (_samePendingAction(current, expected)) return current;
    }
  } catch (_) {
    return null;
  }
  return null;
}

void _refreshPendingInbox(WidgetRef ref) {
  ref.read(pendingInboxRevisionProvider.notifier).refresh();
}

Future<void> _flushCaptureChanges() async {
  for (final name in [
    DBService.diaryBoxName,
    DBService.todoBoxName,
    DBService.reminderRuleBoxName,
    DBService.settingsBoxName,
  ]) {
    if (Hive.isBoxOpen(name)) await Hive.box(name).flush();
  }
}

void _showChatActionError(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

class _TextMessage extends StatelessWidget {
  final ChatMessage message;
  const _TextMessage({required this.message});

  @override
  Widget build(BuildContext context) {
    final user = message.isUser;
    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 720),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: user ? ZenTheme.interactivePressed : ZenTheme.backgroundCard,
          border: Border.all(
            color: user ? ZenTheme.borderSage : ZenTheme.borderCard,
          ),
          borderRadius: BorderRadius.circular(ZenTheme.radiusLg),
        ),
        child: SelectableText(message.content, style: ZenTheme.bodyMain),
      ),
    );
  }
}

class _ToolMessage extends ConsumerWidget {
  final ChatMessage message;
  final bool busy;
  final ValueChanged<ChatMessage> onUndo;

  const _ToolMessage({
    required this.message,
    required this.busy,
    required this.onUndo,
  });

  Map<String, dynamic> get result {
    final raw = message.toolResult;
    if (raw != null) return raw;
    try {
      final value = jsonDecode(message.content);
      return value is Map ? Map<String, dynamic>.from(value) : const {};
    } on FormatException {
      return const {};
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = result;
    final ok = data['ok'] == true;
    final undo = data['undo'];
    final undone = undo is Map && undo['ok'] == true;
    final changeId = data['changeId']?.toString();
    final summary = data['summary']?.toString().trim();
    final error = data['error']?.toString().trim();
    final resultItem = _watchCurrentItem(ref, data);
    final editCandidate =
        ok &&
        !undone &&
        _editableToolNames.contains(message.name) &&
        _resultPayload(data) != null;
    final itemTitle = resultItem?.title.trim();
    final headline = itemTitle?.isNotEmpty == true
        ? itemTitle!
        : _summaryTitle(summary) ??
              (ok
                  ? '已完成一项操作'
                  : error?.isNotEmpty == true
                  ? error!
                  : '这项操作没有完成');
    final status = message.name == 'inbox_capture'
        ? (_resultPayload(data)?['type'] == 'draft' ? '原文已保存 · 未分类' : '收件箱记录')
        : _toolStatus(toolName: message.name, ok: ok, undone: undone);

    return Container(
      margin: const EdgeInsets.only(left: 8, right: 8, bottom: 10),
      decoration: BoxDecoration(
        // A successful operation is a normal result, so keep it on the
        // neutral card surface. Error state keeps a warm red surface visible.
        color: ok ? ZenTheme.backgroundCard : ZenTheme.statusOverdueBg,
        border: Border.all(
          color: ok ? ZenTheme.statusSuccessBorder : ZenTheme.statusErrorBorder,
        ),
        borderRadius: BorderRadius.circular(ZenTheme.radiusLg),
      ),
      child: Material(
        color: Colors.transparent,
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 10),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          leading: Icon(
            ok ? Icons.check_circle_outline : Icons.info_outline,
            size: 19,
            color: ok ? ZenTheme.statusSuccess : ZenTheme.statusError,
          ),
          title: Text(
            headline,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: ZenTheme.bodyMain.copyWith(fontWeight: FontWeight.w600),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(status, style: ZenTheme.labelSmall)],
          ),
          trailing: _ToolActions(
            showEdit: editCandidate,
            editEnabled: resultItem != null && !busy,
            onEdit: resultItem == null
                ? null
                : () => _openCurrentItemEditor(context, ref, resultItem),
            showUndo: changeId != null && ok,
            undoEnabled: !busy && !undone,
            undoLabel: undone ? '已撤销' : '撤销',
            onUndo: () => onUndo(message),
          ),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: SelectableText(_details(data), style: ZenTheme.caption),
            ),
          ],
        ),
      ),
    );
  }

  String _details(Map<String, dynamic> data) {
    final copy = Map<String, dynamic>.from(data);
    copy.remove('summary');
    if (message.name?.trim().isNotEmpty == true) {
      copy['tool'] = message.name;
    }
    return const JsonEncoder.withIndent('  ').convert(copy);
  }
}

String? _summaryTitle(String? summary) {
  final value = summary?.trim();
  if (value == null || value.isEmpty) return null;
  return value
      .replaceFirst(
        RegExp(r'^(?:创建|更新|完成|恢复|归档|删除)(?:待办|日程|笔记|提醒|事项)?[：:]\s*'),
        '',
      )
      .trim();
}

String _toolStatus({
  required String? toolName,
  required bool ok,
  required bool undone,
}) {
  if (undone) return '已撤销';
  if (!ok) return '操作未完成';
  return switch (toolName) {
    'create_item' => '已创建',
    'update_item' => '已更新',
    'create_reminder' => '提醒已创建',
    'update_reminder' => '提醒已更新',
    'inbox_capture' => '已记录',
    'archive_item' => '已归档',
    'complete_item' => '已完成',
    'restore_item' => '已恢复',
    _ => '已完成',
  };
}

const _editableToolNames = {
  'create_item',
  'update_item',
  'create_reminder',
  'update_reminder',
  'inbox_capture',
};

Map<String, dynamic>? _resultPayload(Map<String, dynamic> result) {
  final raw = result['data'];
  if (raw is! Map) return null;
  final payload = Map<String, dynamic>.from(raw);
  final type = payload['type']?.toString().trim();
  final id = payload['id']?.toString().trim();
  if (type == null || type.isEmpty || id == null || id.isEmpty) return null;
  return payload;
}

/// Resolve the result card against live provider state. A tool result is a
/// historical message, so its data map must never become an editable object
/// after the source was deleted or undone.
UnifiedItem? _watchCurrentItem(WidgetRef ref, Map<String, dynamic> result) {
  final payload = _resultPayload(result);
  if (payload == null) return null;
  final type = payload['type']!.toString();
  final id = payload['id']!.toString();
  try {
    switch (type) {
      case 'draft':
        final entries = ref.watch(allEntriesProvider);
        for (final entry in entries) {
          if (entry.id == id && entry.category == 'draft') {
            return unifiedDraftItem(entry);
          }
        }
      case 'todo':
        final todos = ref.watch(todoListProvider);
        for (final todo in todos) {
          if (todo.id == id) return unifiedTodoItem(todo, DateTime.now());
        }
      case 'event':
        final entries = ref.watch(allEntriesProvider);
        for (final entry in entries) {
          if (entry.id == id && entry.category == 'event') {
            return unifiedEventItem(entry);
          }
        }
      case 'note':
        final notebook = ref.watch(notebookListProvider);
        for (final note in notebook) {
          if (note.id == id) return unifiedNoteItem(note);
        }
        final entries = ref.watch(allEntriesProvider);
        for (final entry in entries) {
          if (entry.id == id && entry.category == 'note') {
            return unifiedDiaryNoteItem(entry);
          }
        }
      case 'reminder':
        final rules = ref.watch(reminderRuleProvider);
        for (final rule in rules) {
          if (rule.id == id) return unifiedReminderItem(rule);
        }
    }
  } catch (_) {
    // Chat history can be opened from an isolated surface before Hive has
    // been initialized. The result card remains readable without edit state.
  }
  return null;
}

class _ToolActions extends StatelessWidget {
  final bool showEdit;
  final bool editEnabled;
  final VoidCallback? onEdit;
  final bool showUndo;
  final bool undoEnabled;
  final String undoLabel;
  final VoidCallback onUndo;

  const _ToolActions({
    required this.showEdit,
    required this.editEnabled,
    required this.onEdit,
    required this.showUndo,
    required this.undoEnabled,
    required this.undoLabel,
    required this.onUndo,
  });

  @override
  Widget build(BuildContext context) {
    if (!showEdit && !showUndo) return const SizedBox.shrink();
    final compact = MediaQuery.sizeOf(context).width < 480;
    final buttons = <Widget>[
      if (showEdit)
        TextButton(
          onPressed: editEnabled ? onEdit : null,
          style: TextButton.styleFrom(
            padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 8),
            minimumSize: const Size(40, 40),
          ),
          child: const Text('编辑'),
        ),
      if (showUndo)
        TextButton(
          onPressed: undoEnabled ? onUndo : null,
          style: TextButton.styleFrom(
            padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 8),
            minimumSize: const Size(40, 40),
          ),
          child: Text(undoLabel),
        ),
    ];
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: compact ? 116 : 172),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: buttons,
      ),
    );
  }
}

class _ChatPendingReminderCard extends StatelessWidget {
  final AiReminderConfirmation confirmation;
  final bool enabled;
  final bool needsSchedule;
  final VoidCallback onConfirm;
  final VoidCallback onDismiss;

  const _ChatPendingReminderCard({
    required this.confirmation,
    required this.enabled,
    required this.needsSchedule,
    required this.onConfirm,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final intent = confirmation.intent;
    final scheduleLabel = switch (intent.reminder.scheduleType) {
      'daily' => '每天',
      'weekly' => '每周',
      'every_n_days' => '每 ${intent.reminder.scheduleInterval} 天',
      'monthly' => '每月',
      _ => '一次',
    };
    final detail = [
      confirmation.entry.aiSummary ?? confirmation.entry.content,
      if (needsSchedule) '还没有具体计划时间',
      scheduleLabel,
      intent.reminder.advanceMinutes.isEmpty
          ? '到点'
          : intent.reminder.advanceMinutes
                .map((minutes) => minutes == 0 ? '到点' : '提前$minutes分钟')
                .join('、'),
    ].join(' · ');
    return _ChatPendingCard(
      icon: Icons.notifications_active_outlined,
      enabled: enabled,
      title: needsSchedule
          ? '待指定提醒时刻'
          : confirmation.entry.category == 'todo'
          ? '确认待办提醒'
          : '确认提醒',
      detail: detail,
      onConfirm: onConfirm,
      onDismiss: onDismiss,
      confirmLabel: needsSchedule ? '选择提醒时间' : '确认',
    );
  }
}

class _ChatPendingActionCard extends StatelessWidget {
  final PendingActionPreview preview;
  final bool enabled;
  final VoidCallback onConfirm;
  final VoidCallback onDismiss;

  const _ChatPendingActionCard({
    required this.preview,
    required this.enabled,
    required this.onConfirm,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return _ChatPendingCard(
      icon: Icons.auto_awesome_outlined,
      enabled: enabled,
      title: preview.title,
      detail: '${preview.reason} · 将影响 ${preview.affectedCount} 项',
      onConfirm: onConfirm,
      onDismiss: onDismiss,
    );
  }
}

class _ChatPendingCard extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final String title;
  final String detail;
  final VoidCallback onConfirm;
  final VoidCallback onDismiss;
  final String confirmLabel;

  const _ChatPendingCard({
    required this.icon,
    required this.enabled,
    required this.title,
    required this.detail,
    required this.onConfirm,
    required this.onDismiss,
    this.confirmLabel = '确认',
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 8, right: 8, bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
      decoration: BoxDecoration(
        color: ZenTheme.statusUpcomingBg,
        border: Border.all(color: ZenTheme.borderWarm),
        borderRadius: BorderRadius.circular(ZenTheme.radiusLg),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final actions = Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 2,
            children: [
              TextButton(
                onPressed: enabled ? onDismiss : null,
                style: TextButton.styleFrom(
                  minimumSize: const Size(40, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text('忽略'),
              ),
              FilledButton(
                onPressed: enabled ? onConfirm : null,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(40, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: Text(confirmLabel),
              ),
            ],
          );
          final summary = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: ZenTheme.statusUpcoming),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: ZenTheme.headingSection),
                    const SizedBox(height: 3),
                    Text(
                      detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ZenTheme.labelSmall,
                    ),
                  ],
                ),
              ),
            ],
          );
          if (constraints.maxWidth < 500) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                summary,
                Align(alignment: Alignment.centerRight, child: actions),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: summary),
              actions,
            ],
          );
        },
      ),
    );
  }
}

Future<void> _openCurrentItemEditor(
  BuildContext context,
  WidgetRef ref,
  UnifiedItem item,
) async {
  switch (item.source) {
    case UnifiedItemSource.note:
      await _showChatNoteEditor(context, ref, item.id);
    case UnifiedItemSource.reminder:
      await _showChatReminderEditor(context, ref, item.id);
    case UnifiedItemSource.todo:
    case UnifiedItemSource.event:
      await showUnifiedItemEditor(context, ref, item);
    case UnifiedItemSource.draft:
      await _showChatDraftEditor(context, ref, item.id);
  }
}

Future<void> _showChatDraftEditor(
  BuildContext context,
  WidgetRef ref,
  String id,
) async {
  final entry = ref
      .read(allEntriesProvider)
      .where((entry) => entry.id == id && entry.category == 'draft')
      .firstOrNull;
  if (entry == null) return;
  final text = await showDialog<String>(
    context: context,
    builder: (_) => _ChatDraftEditDialog(content: entry.content),
  );
  if (text == null || !context.mounted) return;
  if (ref
      .read(allEntriesProvider)
      .any((entry) => entry.id == id && entry.category == 'draft')) {
    ref.read(allEntriesProvider.notifier).editEntry(id, text);
  }
}

class _ChatDraftEditDialog extends StatefulWidget {
  final String content;
  const _ChatDraftEditDialog({required this.content});
  @override
  State<_ChatDraftEditDialog> createState() => _ChatDraftEditDialogState();
}

class _ChatDraftEditDialogState extends State<_ChatDraftEditDialog> {
  late final TextEditingController controller = TextEditingController(
    text: widget.content,
  );
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('编辑原文'),
    content: SizedBox(
      width: 480,
      child: TextField(
        controller: controller,
        autofocus: true,
        minLines: 3,
        maxLines: 6,
        decoration: const InputDecoration(hintText: '记录内容'),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      TextButton(
        onPressed: () {
          final value = controller.text.trim();
          if (value.isNotEmpty) Navigator.pop(context, value);
        },
        child: const Text('保存'),
      ),
    ],
  );
}

Future<void> _showChatNoteEditor(
  BuildContext context,
  WidgetRef ref,
  String id,
) async {
  final notebook = ref
      .read(notebookListProvider)
      .cast<NotebookEntry?>()
      .firstWhere((note) => note?.id == id, orElse: () => null);
  final diary = notebook == null
      ? ref
            .read(allEntriesProvider)
            .cast<DiaryEntry?>()
            .firstWhere(
              (entry) => entry?.id == id && entry?.category == 'note',
              orElse: () => null,
            )
      : null;
  if (notebook == null && diary == null) return;
  final initialTitle = notebook?.title ?? diary?.aiSummary ?? '';
  final initialContent = notebook?.content ?? diary?.content ?? '';
  final values = await showDialog<_ChatNoteEditValues>(
    context: context,
    builder: (_) =>
        _ChatNoteEditDialog(title: initialTitle, content: initialContent),
  );
  if (values == null || !context.mounted) return;
  final result = await ref.read(workspaceActionServiceProvider).execute(
    'update_item',
    {
      'type': 'note',
      'id': id,
      'title': values.title,
      'content': values.content,
    },
  );
  if (!context.mounted || result['ok'] == true) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(result['error']?.toString() ?? '笔记更新失败')),
  );
}

Future<void> _showChatReminderEditor(
  BuildContext context,
  WidgetRef ref,
  String id,
) async {
  final rule = ref
      .read(reminderRuleProvider)
      .cast<ReminderRule?>()
      .firstWhere((value) => value?.id == id, orElse: () => null);
  if (rule == null) return;
  final events = ref
      .read(allEntriesProvider)
      .where((entry) => entry.category == 'event')
      .toList(growable: false);
  final values = await showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => ReminderEditor(
      initial: rule,
      todos: ref.read(todoListProvider),
      events: events,
    ),
  );
  if (values == null || !context.mounted) return;
  final result = await ref
      .read(workspaceActionServiceProvider)
      .execute('update_reminder', values);
  if (!context.mounted || result['ok'] == true) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(result['error']?.toString() ?? '提醒更新失败')),
  );
}

class _ChatNoteEditValues {
  final String title;
  final String content;

  const _ChatNoteEditValues({required this.title, required this.content});
}

class _ChatNoteEditDialog extends StatefulWidget {
  final String title;
  final String content;

  const _ChatNoteEditDialog({required this.title, required this.content});

  @override
  State<_ChatNoteEditDialog> createState() => _ChatNoteEditDialogState();
}

class _ChatNoteEditDialogState extends State<_ChatNoteEditDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _contentController;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.title);
    _contentController = TextEditingController(text: widget.content);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _contentController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('编辑笔记', style: ZenTheme.headingDialog),
      content: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _titleController,
                autofocus: true,
                maxLines: 2,
                decoration: const InputDecoration(labelText: '标题'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _contentController,
                minLines: 4,
                maxLines: 10,
                decoration: const InputDecoration(labelText: '正文'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final title = _titleController.text.trim();
            final content = _contentController.text;
            if (title.isEmpty && content.trim().isEmpty) return;
            Navigator.pop(
              context,
              _ChatNoteEditValues(title: title, content: content),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String text;
  final VoidCallback onDismiss;

  const _ErrorBanner({required this.text, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: ZenTheme.statusOverdueBg,
        border: Border.all(color: ZenTheme.statusErrorBorder),
        borderRadius: BorderRadius.circular(ZenTheme.radiusMd),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline, size: 17, color: ZenTheme.statusError),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: ZenTheme.labelSmall)),
          IconButton(
            tooltip: '关闭提示',
            onPressed: onDismiss,
            icon: const Icon(Icons.close, size: 16),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool busy;
  final KeyEventResult Function(FocusNode, KeyEvent) onKeyEvent;
  final VoidCallback onSend;
  final VoidCallback onStop;

  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.busy,
    required this.onKeyEvent,
    required this.onSend,
    required this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Focus(
        onKeyEvent: onKeyEvent,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          minLines: 1,
          maxLines: 5,
          textInputAction: TextInputAction.newline,
          decoration: InputDecoration(
            hintText: '告诉我你想安排、查询或修改什么…',
            suffixIcon: busy
                ? IconButton(
                    tooltip: '停止',
                    onPressed: onStop,
                    icon: const Icon(Icons.stop_circle_outlined),
                  )
                : IconButton(
                    tooltip: '发送',
                    onPressed: onSend,
                    icon: const Icon(Icons.arrow_upward_rounded),
                  ),
          ),
          onSubmitted: (_) {
            if (!HardwareKeyboard.instance.isShiftPressed) onSend();
          },
        ),
      ),
    );
  }
}
