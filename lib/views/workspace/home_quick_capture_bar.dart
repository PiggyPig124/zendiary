import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/zen_theme.dart';
import '../../models/diary_entry.dart';
import '../../providers/app_providers.dart';
import '../../providers/chat_provider.dart';
import '../../providers/notebook_provider.dart';
import '../../providers/reminder_rule_provider.dart';
import '../../services/inbox_capture_trace_service.dart';
import '../navigation_state.dart';

/// Compact inline capture bar mounted directly on the Workbench Home view.
class HomeQuickCaptureBar extends ConsumerStatefulWidget {
  const HomeQuickCaptureBar({super.key});

  @override
  ConsumerState<HomeQuickCaptureBar> createState() =>
      _HomeQuickCaptureBarState();
}

class _HomeQuickCaptureBarState extends ConsumerState<HomeQuickCaptureBar> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  bool _focused = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (_focused != _focusNode.hasFocus) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _submitting) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final existingIds = container
        .read(allEntriesProvider)
        .map((entry) => entry.id)
        .toSet();
    setState(() => _submitting = true);
    try {
      final result = await container
          .read(allEntriesProvider.notifier)
          .addEntry(text);
      final newlyPersisted = container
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
      setState(() => _submitting = false);

      final needsConfirm =
          result.reminderConfirmation != null ||
          result.pendingActionPreview != null;
      final message = switch (result.outcome) {
        DiaryAddOutcome.todoCreated ||
        DiaryAddOutcome.localTodoCreated => '已整理到待办',
        DiaryAddOutcome.noteCreated => '已整理到笔记',
        DiaryAddOutcome.aiUpdated || DiaryAddOutcome.localUpdated => '已自动整理',
        DiaryAddOutcome.reminderNeedsConfirmation ||
        DiaryAddOutcome.localReminderNeedsConfirmation => '识别到提醒，请到收件箱确认',
        DiaryAddOutcome.pendingActionNeedsConfirmation => '有一项操作待确认',
        DiaryAddOutcome.aiDisabled ||
        DiaryAddOutcome.aiNotConfigured ||
        DiaryAddOutcome.aiFailed => '原文已保存到收件箱，可稍后再整理',
        DiaryAddOutcome.savedOnly => '已保存到收件箱',
      };
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          action: needsConfirm
              ? SnackBarAction(
                  label: '去确认',
                  onPressed: () =>
                      container.read(navIndexProvider.notifier).setIndex(
                        navIndexInbox,
                      ),
                )
              : null,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _submitting = false);
      final persisted = container
          .read(allEntriesProvider)
          .any(
            (entry) =>
                !existingIds.contains(entry.id) && entry.content == text,
          );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            persisted
                ? '原文已保存到收件箱，整理还没完成'
                : '记录失败，输入内容已保留，请重试',
          ),
          backgroundColor: persisted
              ? ZenTheme.warningOrange
              : ZenTheme.statusError,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ZenTheme.backgroundCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: _focused ? ZenTheme.accentMatcha : ZenTheme.borderCard,
          width: _focused ? 1.3 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 8, 4),
        child: Row(
          children: [
            Icon(
              Icons.edit_note_rounded,
              size: 20,
              color: _focused ? ZenTheme.accentGreen : ZenTheme.textMuted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                enabled: !_submitting,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _submit(),
                style: ZenTheme.bodyMain,
                decoration: InputDecoration(
                  hintText: '随手记一件事、截止时间或想法，回车保存…',
                  hintStyle: ZenTheme.bodyMain.copyWith(
                    color: ZenTheme.textMuted,
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  fillColor: Colors.transparent,
                  filled: false,
                ),
              ),
            ),
            const SizedBox(width: 6),
            _submitting
                ? const Padding(
                    padding: EdgeInsets.all(10),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    tooltip: '快速记录',
                    onPressed: _submit,
                    icon: const Icon(
                      Icons.arrow_upward_rounded,
                      size: 19,
                      color: ZenTheme.accentGreen,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: ZenTheme.backgroundMuted,
                      minimumSize: const Size(34, 34),
                      padding: EdgeInsets.zero,
                    ),
                  ),
          ],
        ),
      ),
    );
  }
}
