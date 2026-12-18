import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/zen_theme.dart';
import '../../models/diary_entry.dart';
import '../../models/notebook_entry.dart';
import '../../models/pending_action_preview.dart';
import '../../models/reminder_rule.dart';
import '../../models/unified_item.dart';
import '../../providers/app_providers.dart';
import '../../providers/chat_provider.dart';
import '../../providers/notebook_provider.dart';
import '../../providers/reminder_rule_provider.dart';
import '../../services/inbox_capture_trace_service.dart';
import '../../services/pending_action_service.dart';
import '../../services/pending_confirmation_service.dart';
import '../../services/planner_service.dart';
import '../../services/unified_item_service.dart';
import '../draft/draft_view.dart';
import '../navigation_state.dart';
import '../timeline/timeline_shared.dart';
import 'item_details/unified_item_details_sheet.dart';
import 'workspace_shared_helpers.dart';

/// Opens a fast capture modal with immediate keyboard focus.
///
/// Submits through [DiaryNotifier.addEntry], shows an inline confirmation card
/// when local rules or AI produce a reminder/action needing confirmation, and
/// leaves unorganized raw text safely in the Inbox.
Future<void> showQuickCaptureSheet(BuildContext context, WidgetRef ref) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 680),
    builder: (sheetContext) => const _QuickCaptureSheetBody(),
  );
}

class _QuickCaptureSheetBody extends ConsumerStatefulWidget {
  const _QuickCaptureSheetBody();

  @override
  ConsumerState<_QuickCaptureSheetBody> createState() =>
      _QuickCaptureSheetBodyState();
}

class _QuickCaptureSheetBodyState
    extends ConsumerState<_QuickCaptureSheetBody> {
  final _controller = TextEditingController();
  bool _submitting = false;
  String? _statusMessage;
  bool _isError = false;
  AiReminderConfirmation? _reminderConfirmation;
  PendingActionPreview? _pendingAction;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _submitting) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final existingIds = ref
        .read(allEntriesProvider)
        .map((entry) => entry.id)
        .toSet();
    setState(() {
      _submitting = true;
      _statusMessage = null;
      _isError = false;
      _reminderConfirmation = null;
      _pendingAction = null;
    });
    try {
      final result = await container
          .read(allEntriesProvider.notifier)
          .addEntry(text);
      final newlyPersisted = ref
          .read(allEntriesProvider)
          .cast<DiaryEntry?>()
          .firstWhere(
            (entry) =>
                entry != null &&
                !existingIds.contains(entry.id) &&
                entry.content == text,
            orElse: () => null,
          );
      final sourceId =
          result.entryId ??
          result.sourceEntry?.id ??
          result.reminderConfirmation?.entry.id ??
          result.noteId ??
          newlyPersisted?.id ??
          'capture:${text.hashCode}';
      final trace = InboxCaptureTraceService.build(
        sourceText: text,
        result: result,
        entries: container.read(allEntriesProvider),
        todos: container.read(todoListProvider),
        notes: container.read(notebookListProvider),
        rules: container.read(reminderRuleProvider),
      );
      try {
        await container
            .read(chatControllerProvider.notifier)
            .recordCapture(
              sourceId: sourceId,
              sourceText: text,
              reply: trace.reply,
              items: trace.items,
              pendingAction: result.pendingActionPreview?.toJson(),
              activate: trace.activate,
            );
      } catch (_) {}
      if (!mounted) return;
      if (_controller.text.trim() == text) _controller.clear();
      setState(() {
        _submitting = false;
        _reminderConfirmation = result.reminderConfirmation;
        _pendingAction = result.pendingActionPreview;
        _statusMessage = switch (result.outcome) {
          DiaryAddOutcome.todoCreated ||
          DiaryAddOutcome.localTodoCreated => '已整理到待办',
          DiaryAddOutcome.noteCreated => '已整理到笔记',
          DiaryAddOutcome.aiUpdated || DiaryAddOutcome.localUpdated => '已自动整理',
          DiaryAddOutcome.reminderNeedsConfirmation ||
          DiaryAddOutcome.localReminderNeedsConfirmation => '识别到提醒，请确认',
          DiaryAddOutcome.pendingActionNeedsConfirmation => '有一项操作待确认',
          DiaryAddOutcome.aiDisabled ||
          DiaryAddOutcome.aiNotConfigured ||
          DiaryAddOutcome.aiFailed => '原文已保存到收件箱，可稍后再整理',
          DiaryAddOutcome.savedOnly => '已保存到收件箱',
        };
      });
    } catch (_) {
      if (!mounted) return;
      final persisted = ref
          .read(allEntriesProvider)
          .any(
            (entry) =>
                !existingIds.contains(entry.id) && entry.content == text,
          );
      setState(() {
        _submitting = false;
        _isError = !persisted;
        _statusMessage = persisted
            ? '原文已保存到收件箱，整理还没完成'
            : '这条内容还没有保存，仍在输入框里，请重试';
      });
    }
  }

  Future<void> _confirmReminder(AiReminderConfirmation confirmation) async {
    final needsSchedule = _reminderNeedsScheduleFor(ref, confirmation);
    DateTime? explicitAt;
    if (needsSchedule) {
      explicitAt = await pickExplicitReminderTime(context);
      if (explicitAt == null || !mounted) return;
    }
    final ok = ref
        .read(allEntriesProvider.notifier)
        .confirmAiReminder(confirmation, explicitReminderAt: explicitAt);
    if (!mounted) return;
    setState(() {
      if (ok) {
        _reminderConfirmation = null;
        _statusMessage = '提醒已确认';
      } else {
        _isError = true;
        _statusMessage = '请选择明确的提醒时刻后再确认';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 4, 18, 18 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text('随手记录', style: ZenTheme.headingSection),
                const Spacer(),
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    ref
                        .read(navIndexProvider.notifier)
                        .setIndex(navIndexInbox);
                  },
                  child: const Text('打开收件箱'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controller,
              autofocus: true,
              minLines: 2,
              maxLines: 5,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: '记下作业、课程安排或想法……',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(ZenTheme.radiusMd),
                ),
                suffixIcon: IconButton(
                  tooltip: '保存并整理',
                  onPressed: _submitting ? null : _submit,
                  icon: _submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.arrow_upward_rounded),
                ),
              ),
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 10),
              Text(
                _statusMessage!,
                style: ZenTheme.labelSmall.copyWith(
                  color: _isError
                      ? ZenTheme.statusOverdue
                      : ZenTheme.accentGreen,
                ),
              ),
            ],
            if (_reminderConfirmation != null) ...[
              const SizedBox(height: 10),
              _PendingReminderCard(
                confirmation: _reminderConfirmation!,
                needsSchedule: _reminderNeedsScheduleFor(
                  ref,
                  _reminderConfirmation!,
                ),
                onConfirm: () => unawaited(
                  _confirmReminder(_reminderConfirmation!),
                ),
                onDismiss: () {
                  PendingConfirmationService.clear(
                    _reminderConfirmation!.entry.id,
                  );
                  setState(() {
                    _reminderConfirmation = null;
                    _statusMessage = '已保留在收件箱，稍后可再处理';
                  });
                },
              ),
            ],
            if (_pendingAction != null && !_pendingAction!.isEmpty) ...[
              const SizedBox(height: 10),
              _PendingActionCard(
                preview: _pendingAction!,
                onConfirm: () {
                  _applyPendingActionFor(ref, _pendingAction!);
                  setState(() {
                    _pendingAction = null;
                    _statusMessage = '已确认操作';
                  });
                },
                onDismiss: () {
                  PendingActionService.clear(_pendingAction!);
                  setState(() {
                    _pendingAction = null;
                    _statusMessage = '已忽略，保留在收件箱';
                  });
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

bool _reminderNeedsScheduleFor(
  WidgetRef ref,
  AiReminderConfirmation reminder,
) {
  if (reminder.entry.category != 'todo') return false;
  final recurring = const [
    'daily',
    'weekly',
    'every_n_days',
    'monthly',
  ].contains(reminder.intent.reminder.scheduleType);
  if (reminder.intent.scheduledAt != null) return false;
  final sourceTodos = ref
      .read(todoListProvider)
      .where((todo) => todo.sourceEntryId == reminder.entry.id)
      .toList();
  if (recurring) {
    return sourceTodos.isEmpty ||
        sourceTodos.any((todo) => todo.scheduledAt == null);
  }
  if (reminder.intent.todoDeadline != null) return false;
  return sourceTodos.isEmpty ||
      sourceTodos.any(
        (todo) => todo.scheduledAt == null && todo.deadline == null,
      );
}

void _applyPendingActionFor(WidgetRef ref, PendingActionPreview preview) {
  if (preview.isEmpty) return;
  final rules = ref.read(reminderRuleProvider.notifier);
  if (preview.type == PendingActionType.lowLoad) {
    rules.pauseRules(preview.rules.map((rule) => rule.id));
    ref
        .read(lowLoadStatusProvider.notifier)
        .activate(
          LowLoadStatus(
            active: true,
            reason: preview.reason,
            startedAt: DateTime.now(),
            until: preview.rangeEnd,
            affectedCount: preview.affectedCount,
          ),
        );
  } else {
    rules.disableRules(preview.rules.map((rule) => rule.id));
  }
  PendingActionService.clear(preview);
}

class InboxView extends ConsumerStatefulWidget {
  const InboxView({super.key});

  @override
  ConsumerState<InboxView> createState() => _InboxViewState();
}

class _InboxViewState extends ConsumerState<InboxView> {
  final _controller = TextEditingController();
  final Set<String> _selectedDraftIds = <String>{};
  final List<PendingActionPreview> _pendingActions = [];
  final List<AiReminderConfirmation> _pendingReminders = [];
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _reloadPendingQueues(notify: false);
  }

  void _reloadPendingQueues({bool notify = true}) {
    final nextActions = PendingActionService.loadAll();
    final nextReminders = <AiReminderConfirmation>[];
    final pending = PendingConfirmationService.loadAll();
    final entries = ref.read(allEntriesProvider);
    final rules = ref.read(reminderRuleProvider);
    for (final record in pending) {
      final entryStillExists = entries.any(
        (entry) => entry.id == record.entry.id,
      );
      final sourceTodos = ref
          .read(todoListProvider)
          .where((todo) => todo.sourceEntryId == record.entry.id)
          .toSet();
      final sourceTodoIds = sourceTodos.map((todo) => todo.id).toSet();
      final recurringReminder = const [
        'daily',
        'weekly',
        'every_n_days',
        'monthly',
      ].contains(record.intent.reminder.scheduleType);
      final alreadyConfirmed = rules.any(
        (rule) =>
            rule.isActive &&
            ((rule.targetType == 'event' && rule.targetId == record.entry.id) ||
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
      if (entryStillExists && !alreadyConfirmed) {
        nextReminders.add(
          AiReminderConfirmation(entry: record.entry, intent: record.intent),
        );
      } else {
        PendingConfirmationService.clear(record.entry.id);
      }
    }
    if (!mounted || !notify) {
      _pendingActions
        ..clear()
        ..addAll(nextActions);
      _pendingReminders
        ..clear()
        ..addAll(nextReminders);
      return;
    }
    setState(() {
      _pendingActions
        ..clear()
        ..addAll(nextActions);
      _pendingReminders
        ..clear()
        ..addAll(nextReminders);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _submitting) return;
    final existingEntryIds = ref
        .read(allEntriesProvider)
        .map((entry) => entry.id)
        .toSet();
    setState(() => _submitting = true);
    final captureContainer = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    messenger.removeCurrentSnackBar();
    messenger.showSnackBar(
      const SnackBar(content: Text('正在保存…'), duration: Duration(seconds: 2)),
    );

    try {
      final result = await captureContainer
          .read(allEntriesProvider.notifier)
          .addEntry(text);

      final newlyPersisted = ref
          .read(allEntriesProvider)
          .cast<DiaryEntry?>()
          .firstWhere(
            (entry) =>
                entry != null &&
                !existingEntryIds.contains(entry.id) &&
                entry.content == text,
            orElse: () => null,
          );
      final sourceId =
          result.entryId ??
          result.sourceEntry?.id ??
          result.reminderConfirmation?.entry.id ??
          result.noteId ??
          newlyPersisted?.id ??
          'capture:${text.hashCode}';
      final trace = InboxCaptureTraceService.build(
        sourceText: text,
        result: result,
        entries: captureContainer.read(allEntriesProvider),
        todos: captureContainer.read(todoListProvider),
        notes: captureContainer.read(notebookListProvider),
        rules: captureContainer.read(reminderRuleProvider),
      );
      try {
        await captureContainer
            .read(chatControllerProvider.notifier)
            .recordCapture(
              sourceId: sourceId,
              sourceText: text,
              reply: trace.reply,
              items: trace.items,
              pendingAction: result.pendingActionPreview?.toJson(),
              activate: trace.activate,
            );
      } catch (_) {}
      if (!mounted) return;
      if (trace.activate) {
        captureContainer.read(navIndexProvider.notifier).setIndex(navIndexChat);
      }
      if (!mounted) return;

      if (_controller.text.trim() == text) _controller.clear();
      final pendingPreview = result.pendingActionPreview;
      setState(() {
        _submitting = false;
        if (pendingPreview != null && !pendingPreview.isEmpty) {
          _pendingActions.removeWhere(_samePendingAction(pendingPreview));
          _pendingActions.add(pendingPreview);
        }
        if (result.reminderConfirmation != null) {
          _pendingReminders.removeWhere(
            (item) => item.entry.id == result.reminderConfirmation!.entry.id,
          );
          _pendingReminders.add(result.reminderConfirmation!);
        }
      });
      final message = switch (result.outcome) {
        DiaryAddOutcome.todoCreated => '已整理到待办',
        DiaryAddOutcome.noteCreated => '已整理到笔记',
        DiaryAddOutcome.aiUpdated => '已自动整理',
        DiaryAddOutcome.reminderNeedsConfirmation => '识别到提醒，请确认',
        DiaryAddOutcome.localUpdated => '已整理',
        DiaryAddOutcome.localTodoCreated => '已整理到待办',
        DiaryAddOutcome.localReminderNeedsConfirmation => '识别到提醒，请确认',
        DiaryAddOutcome.pendingActionNeedsConfirmation => '有一项操作待确认',
        DiaryAddOutcome.aiDisabled => '已保存，先保留原文',
        DiaryAddOutcome.aiNotConfigured => '已保存，先保留原文（整理功能未设置）',
        DiaryAddOutcome.aiFailed => '已保存，整理暂时不可用',
        DiaryAddOutcome.savedOnly => '已保存到收件箱',
      };
      final id = result.entryId;
      final noteId = result.noteId;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(message),
          action: id == null && noteId == null
              ? null
              : SnackBarAction(
                  label: '撤销',
                  onPressed: () {
                    if (id != null) {
                      ref.read(allEntriesProvider.notifier).deleteEntry(id);
                      PendingConfirmationService.clear(id);
                      if (pendingPreview != null) {
                        PendingActionService.clear(pendingPreview);
                      }
                      if (mounted) {
                        setState(() {
                          _pendingReminders.removeWhere(
                            (item) => item.entry.id == id,
                          );
                          if (pendingPreview != null) {
                            _pendingActions.removeWhere(
                              _samePendingAction(pendingPreview),
                            );
                          }
                        });
                      }
                    } else if (noteId != null) {
                      ref
                          .read(notebookListProvider.notifier)
                          .deleteNote(noteId);
                      final sourceEntry = result.sourceEntry;
                      if (sourceEntry != null) {
                        ref
                            .read(allEntriesProvider.notifier)
                            .restoreEntry(sourceEntry);
                      }
                    }
                  },
                ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      final persisted = ref
          .read(allEntriesProvider)
          .any(
            (entry) =>
                !existingEntryIds.contains(entry.id) && entry.content == text,
          );
      final currentText = _controller.text.trim();
      final inputChanged = currentText.isNotEmpty && currentText != text;
      if (!persisted && (currentText.isEmpty || inputChanged)) {
        final retainedText = inputChanged
            ? '$text\n\n${_controller.text}'
            : text;
        _controller.value = TextEditingValue(
          text: retainedText,
          selection: TextSelection.collapsed(offset: retainedText.length),
        );
      }
      setState(() => _submitting = false);
      messenger.hideCurrentSnackBar();
      if (persisted) {
        if (!inputChanged && currentText == text) _controller.clear();
        messenger.showSnackBar(
          const SnackBar(
            content: Text('原文已保存，整理还没完成，已留在收件箱'),
            duration: Duration(seconds: 3),
          ),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              inputChanged ? '原内容未保存，已和新输入一起保留在输入框里' : '这条内容还没有保存，仍在输入框里，请稍后重试',
            ),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  Future<void> _confirmReminder(AiReminderConfirmation reminder) async {
    final needsExplicitTime = _reminderNeedsScheduleFor(ref, reminder);
    DateTime? explicitReminderAt;
    if (needsExplicitTime) {
      explicitReminderAt = await pickExplicitReminderTime(context);
      if (explicitReminderAt == null || !mounted) return;
    }
    final confirmed = ref
        .read(allEntriesProvider.notifier)
        .confirmAiReminder(reminder, explicitReminderAt: explicitReminderAt);
    if (!confirmed) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('提醒还没有确认成功，请先选择明确的提醒时刻。')));
      return;
    }
    setState(() {
      _pendingReminders.removeWhere(
        (item) => item.entry.id == reminder.entry.id,
      );
    });
  }

  void _dismissReminder(AiReminderConfirmation reminder) {
    PendingConfirmationService.clear(reminder.entry.id);
    setState(() {
      _pendingReminders.removeWhere(
        (item) => item.entry.id == reminder.entry.id,
      );
    });
  }

  Future<void> _batchConvert(_InboxBatchAction action) async {
    final entries = ref
        .read(allEntriesProvider)
        .where((entry) => _selectedDraftIds.contains(entry.id))
        .toList();
    if (entries.isEmpty) return;

    TimelineEventFormData? eventData;
    if (action == _InboxBatchAction.event) {
      eventData = await showDialog<TimelineEventFormData>(
        context: context,
        builder: (_) => TimelineEventDialog(
          initialContent: entries.first.content,
          initialTime: suggestedTodoScheduleTime(DateTime.now()),
          initialReminder: ReminderFormData.defaults(),
        ),
      );
      if (eventData == null || !mounted) return;
    }

    final todoNotifier = ref.read(todoListProvider.notifier);
    final noteNotifier = ref.read(notebookListProvider.notifier);
    final entryNotifier = ref.read(allEntriesProvider.notifier);
    final createdTodoIds = <String>[];
    final createdNotes = <NotebookEntry>[];
    final previousEntries = <DiaryEntry>[];
    final previousEventRules = <String, ReminderRule?>{};
    final createdEventRuleIds = <String, String?>{};
    for (var index = 0; index < entries.length; index++) {
      final entry = entries[index];
      final tags = entry.tags;
      switch (action) {
        case _InboxBatchAction.todo:
          final todo = todoNotifier.addTodo(
            entry.content,
            category: tags.isEmpty ? 'general' : tags.first,
            tags: tags,
          );
          createdTodoIds.add(todo.id);
          previousEntries.add(entry);
          entryNotifier.deleteEntry(entry.id);
        case _InboxBatchAction.note:
          final title = entry.content.trim().split('\n').first.trim();
          final note = NotebookEntry(
            title: title.isEmpty ? '无标题' : title,
            content: entry.content,
            tags: tags,
          );
          noteNotifier.addNote(note);
          createdNotes.add(note);
          previousEntries.add(entry);
          entryNotifier.deleteEntry(entry.id);
        case _InboxBatchAction.event:
          final data = eventData!;
          final previousRule = ref
              .read(reminderRuleProvider)
              .cast<ReminderRule?>()
              .firstWhere(
                (value) =>
                    value?.targetType == 'event' &&
                    value?.targetId == entry.id &&
                    value != null &&
                    !value.isCustomReminder,
                orElse: () => null,
              );
          previousEntries.add(entry);
          previousEventRules[entry.id] = previousRule;
          final startAt = data.eventTime.add(Duration(minutes: index * 15));
          entryNotifier.convertToEvent(
            entry.id,
            startAt,
            location: data.location,
            durationMinutes: data.durationMinutes,
          );
          final updated = ref
              .read(allEntriesProvider)
              .cast<DiaryEntry?>()
              .firstWhere((value) => value?.id == entry.id, orElse: () => null);
          if (updated != null) {
            syncEventReminderRule(ref, updated, data.reminder);
            final updatedRule = ref
                .read(reminderRuleProvider)
                .cast<ReminderRule?>()
                .firstWhere(
                  (value) =>
                      value?.targetType == 'event' &&
                      value?.targetId == entry.id &&
                      value != null &&
                      !value.isCustomReminder,
                  orElse: () => null,
                );
            createdEventRuleIds[entry.id] = previousRule == null
                ? updatedRule?.id
                : null;
          }
      }
    }
    final count = entries.length;
    setState(() => _selectedDraftIds.clear());
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已批量整理 $count 项'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            for (final id in createdTodoIds) {
              todoNotifier.removeTodoWithoutCascade(id);
            }
            for (final note in createdNotes) {
              noteNotifier.deleteNote(note.id);
            }
            for (final entry in previousEntries) {
              if (action == _InboxBatchAction.event) {
                entryNotifier.editEntryFull(entry);
                final previousRule = previousEventRules[entry.id];
                final createdRuleId = createdEventRuleIds[entry.id];
                final notifier = ref.read(reminderRuleProvider.notifier);
                if (previousRule != null) {
                  notifier.upsertRuleForTarget(previousRule);
                } else if (createdRuleId != null) {
                  notifier.removeRuleWithoutCascade(createdRuleId);
                }
              } else {
                entryNotifier.restoreEntry(entry);
              }
            }
            if (mounted) {
              setState(() => _selectedDraftIds.clear());
            }
          },
        ),
      ),
    );
  }

  void _applyPendingAction(PendingActionPreview preview) {
    _applyPendingActionFor(ref, preview);
    setState(() => _pendingActions.removeWhere(_samePendingAction(preview)));
  }

  void _dismissPendingAction(PendingActionPreview preview) {
    PendingActionService.clear(preview);
    setState(() => _pendingActions.removeWhere(_samePendingAction(preview)));
  }

  bool Function(PendingActionPreview) _samePendingAction(
    PendingActionPreview expected,
  ) {
    return (actual) =>
        actual.type == expected.type &&
        actual.createdAt == expected.createdAt &&
        actual.reason == expected.reason;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(pendingInboxRevisionProvider, (_, _) {
      _reloadPendingQueues();
    });
    final entries = ref.watch(allEntriesProvider);
    final drafts = ref.watch(draftEntriesProvider);
    final todos = ref.watch(todoListProvider);
    final notebookNotes = ref.watch(notebookListProvider);
    final recent = buildRecentCaptureItems(
      entries: entries,
      todos: todos,
      notes: notebookNotes,
      now: DateTime.now(),
    );
    String? originalTextFor(UnifiedItem item) {
      final text = switch (item.source) {
        UnifiedItemSource.todo => () {
          final todo = todos.cast<dynamic>().firstWhere(
            (value) => value?.id == item.id,
            orElse: () => null,
          );
          final sourceId = todo?.sourceEntryId;
          if (sourceId == null) return null;
          return entries
              .cast<DiaryEntry?>()
              .firstWhere((value) => value?.id == sourceId, orElse: () => null)
              ?.content;
        }(),
        UnifiedItemSource.note =>
          entries
                  .cast<DiaryEntry?>()
                  .firstWhere(
                    (value) =>
                        value?.id == item.id && value?.category == 'note',
                    orElse: () => null,
                  )
                  ?.content ??
              notebookNotes
                  .cast<NotebookEntry?>()
                  .firstWhere(
                    (value) => value?.id == item.id,
                    orElse: () => null,
                  )
                  ?.content,
        UnifiedItemSource.event || UnifiedItemSource.draft =>
          entries
              .cast<DiaryEntry?>()
              .firstWhere((value) => value?.id == item.id, orElse: () => null)
              ?.content,
        UnifiedItemSource.reminder => null,
      };
      final trimmed = text?.trim();
      if (trimmed == null || trimmed.isEmpty || trimmed == item.title.trim()) {
        return null;
      }
      return trimmed;
    }

    final density = ref.watch(uiDensityProvider);
    final pagePadding = switch (density) {
      UiDensity.comfortable => 20.0,
      UiDensity.standard => 16.0,
      UiDensity.compact => 10.0,
    };
    return Column(
      children: [
        WorkspaceHeader(
          title: '随手记录',
          subtitle: drafts.isEmpty
              ? '想法、任务和安排，都可以先记在这里'
              : '${drafts.length} 条待整理',
          actions: [
            if (_selectedDraftIds.isNotEmpty)
              PopupMenuButton<_InboxBatchAction>(
                tooltip: '批量整理',
                onSelected: _batchConvert,
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: _InboxBatchAction.todo,
                    child: Text('批量转为待办'),
                  ),
                  PopupMenuItem(
                    value: _InboxBatchAction.event,
                    child: Text('批量转为事件'),
                  ),
                  PopupMenuItem(
                    value: _InboxBatchAction.note,
                    child: Text('批量转为笔记'),
                  ),
                ],
                child: Chip(
                  label: Text('已选 ${_selectedDraftIds.length}'),
                  visualDensity: VisualDensity.compact,
                ),
              ),
          ],
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            pagePadding,
            pagePadding,
            pagePadding,
            0,
          ),
          child: _CaptureBox(
            controller: _controller,
            submitting: _submitting,
            onSubmit: _submit,
          ),
        ),
        Expanded(
          child: ListView(
            key: const PageStorageKey('inbox-records'),
            primary: false,
            padding: EdgeInsets.fromLTRB(
              pagePadding,
              pagePadding,
              pagePadding,
              pagePadding + 12,
            ),
            children: [
              if (_pendingReminders.isNotEmpty) ...[
                const SizedBox(height: 12),
                _InboxSection(
                  title: '待确认提醒',
                  count: _pendingReminders.length,
                  children: _pendingReminders
                      .map(
                        (confirmation) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Builder(
                            builder: (context) {
                              final needsSchedule = _reminderNeedsScheduleFor(
                                ref,
                                confirmation,
                              );
                              return _PendingReminderCard(
                                confirmation: confirmation,
                                needsSchedule: needsSchedule,
                                onConfirm: () =>
                                    unawaited(_confirmReminder(confirmation)),
                                onDismiss: () => _dismissReminder(confirmation),
                              );
                            },
                          ),
                        ),
                      )
                      .toList(),
                ),
              ],
              if (_pendingActions.isNotEmpty) ...[
                const SizedBox(height: 12),
                _InboxSection(
                  title: '待确认操作',
                  count: _pendingActions.length,
                  children: _pendingActions
                      .map(
                        (preview) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _PendingActionCard(
                            preview: preview,
                            onConfirm: () => _applyPendingAction(preview),
                            onDismiss: () => _dismissPendingAction(preview),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ],
              const SizedBox(height: 18),
              if (drafts.isEmpty &&
                  recent.isEmpty &&
                  _pendingReminders.isEmpty &&
                  _pendingActions.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text('还没有记录', style: ZenTheme.emptyStateSub),
                )
              else ...[
                if (drafts.isNotEmpty)
                  _InboxSection(
                    title: '未分类',
                    count: drafts.length,
                    children: drafts
                        .map(
                          (draft) => _InboxItem(
                            item: unifiedDraftItem(draft),
                            showSourceLabel: false,
                            selected: _selectedDraftIds.contains(draft.id),
                            onToggleSelect: (selected) => setState(() {
                              if (selected) {
                                _selectedDraftIds.add(draft.id);
                              } else {
                                _selectedDraftIds.remove(draft.id);
                              }
                            }),
                            onTap: () => showUnifiedItemDetails(
                              context,
                              ref,
                              unifiedDraftItem(draft),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                if (drafts.isNotEmpty && recent.isNotEmpty)
                  const SizedBox(height: 12),
                if (recent.isNotEmpty)
                  _InboxSection(
                    title: '最近捕捉',
                    count: recent.length,
                    children: recent
                        .map(
                          (item) => _InboxItem(
                            item: item,
                            originalText: originalTextFor(item),
                            onTap: () =>
                                showUnifiedItemDetails(context, ref, item),
                          ),
                        )
                        .toList(),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _CaptureBox extends StatelessWidget {
  final TextEditingController controller;
  final bool submitting;
  final VoidCallback onSubmit;

  const _CaptureBox({
    required this.controller,
    required this.submitting,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: ZenTheme.backgroundMuted,
        border: Border.all(color: ZenTheme.borderSubtle),
        borderRadius: BorderRadius.circular(ZenTheme.radiusLg),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Focus(
              onKeyEvent: (_, event) {
                final isEnter =
                    event.logicalKey == LogicalKeyboardKey.enter ||
                    event.logicalKey == LogicalKeyboardKey.numpadEnter;
                if (!isEnter) {
                  return KeyEventResult.ignored;
                }
                if (!controller.value.composing.isCollapsed) {
                  return KeyEventResult.ignored;
                }
                if (event is KeyRepeatEvent) return KeyEventResult.handled;
                if (event is KeyDownEvent) {
                  if (HardwareKeyboard.instance.isShiftPressed) {
                    final value = controller.value;
                    final selection = value.selection;
                    final start = selection.isValid
                        ? selection.start
                        : value.text.length;
                    final end = selection.isValid ? selection.end : start;
                    controller.value = TextEditingValue(
                      text: value.text.replaceRange(start, end, '\n'),
                      selection: TextSelection.collapsed(offset: start + 1),
                    );
                    return KeyEventResult.handled;
                  }
                  if (!submitting) onSubmit();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: TextField(
                controller: controller,
                focusNode: draftInputFocusNode,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.newline,
                onSubmitted: (_) => onSubmit(),
                decoration: const InputDecoration(
                  hintText: '记下想法、任务或安排……',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: '整理（Enter 提交，Shift + Enter 换行）',
            onPressed: submitting ? null : onSubmit,
            icon: submitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.arrow_upward_rounded),
          ),
        ],
      ),
    );
  }
}

class _InboxSection extends StatelessWidget {
  final String title;
  final int count;
  final List<Widget> children;

  const _InboxSection({
    required this.title,
    required this.count,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
          child: Row(
            children: [
              Text(title, style: ZenTheme.headingSection),
              const SizedBox(width: 6),
              Text('$count', style: ZenTheme.labelSmall),
            ],
          ),
        ),
        if (children.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Text('暂无内容', style: ZenTheme.emptyStateSub),
          )
        else
          ...children,
      ],
    );
  }
}

class _InboxItem extends StatelessWidget {
  final UnifiedItem item;
  final String? originalText;
  final VoidCallback onTap;
  final bool selected;
  final ValueChanged<bool>? onToggleSelect;
  final bool showSourceLabel;

  const _InboxItem({
    required this.item,
    this.originalText,
    required this.onTap,
    this.selected = false,
    this.onToggleSelect,
    this.showSourceLabel = true,
  });

  @override
  Widget build(BuildContext context) {
    final subtitleChildren = <Widget>[
      if (showSourceLabel)
        Text(workspaceSourceLabel(item.source), style: ZenTheme.labelSmall),
      if (originalText != null)
        Text(
          '原文：$originalText',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: ZenTheme.labelSmall.copyWith(color: ZenTheme.textCompleted),
        ),
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 1),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: ZenTheme.borderSubtle)),
      ),
      child: ListTile(
        dense: true,
        hoverColor: ZenTheme.backgroundMuted,
        onTap: onTap,
        leading: onToggleSelect == null
            ? Icon(
                workspaceSourceIcon(item.source),
                size: 18,
                color: ZenTheme.textMuted,
              )
            : WorkspaceCheckbox(
                value: selected,
                onChanged: () => onToggleSelect!(!selected),
              ),
        title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: subtitleChildren.isEmpty
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: subtitleChildren,
              ),
        trailing: const Icon(Icons.chevron_right, size: 18),
      ),
    );
  }
}

enum _InboxBatchAction { todo, event, note }

class _PendingReminderCard extends StatelessWidget {
  final AiReminderConfirmation confirmation;
  final bool needsSchedule;
  final VoidCallback onConfirm;
  final VoidCallback onDismiss;

  const _PendingReminderCard({
    required this.confirmation,
    this.needsSchedule = false,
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
      if (needsSchedule) '尚未指定提醒时刻',
      scheduleLabel,
      intent.reminder.advanceMinutes.isEmpty
          ? '到点'
          : intent.reminder.advanceMinutes
                .map((m) => m == 0 ? '到点' : '提前$m分钟')
                .join('、'),
    ].join(' · ');
    return _PendingCard(
      icon: Icons.notifications_active_outlined,
      title: needsSchedule
          ? '待指定时间的待办提醒'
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

class _PendingActionCard extends StatelessWidget {
  final PendingActionPreview preview;
  final VoidCallback onConfirm;
  final VoidCallback onDismiss;

  const _PendingActionCard({
    required this.preview,
    required this.onConfirm,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return _PendingCard(
      icon: Icons.auto_awesome_outlined,
      title: preview.title,
      detail: '${preview.reason} · 将影响 ${preview.affectedCount} 项',
      onConfirm: onConfirm,
      onDismiss: onDismiss,
    );
  }
}

class _PendingCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onConfirm;
  final VoidCallback onDismiss;
  final String confirmLabel;

  const _PendingCard({
    required this.icon,
    required this.title,
    required this.detail,
    required this.onConfirm,
    required this.onDismiss,
    this.confirmLabel = '确认',
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
      decoration: BoxDecoration(
        color: ZenTheme.backgroundPale,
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
                onPressed: onDismiss,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text('忽略'),
              ),
              FilledButton(
                onPressed: onConfirm,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: Text(confirmLabel),
              ),
            ],
          );
          final detailBlock = Column(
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
          );
          final summary = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: ZenTheme.statusUpcoming),
              const SizedBox(width: 10),
              Expanded(child: detailBlock),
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
