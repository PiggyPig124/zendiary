import '../models/diary_entry.dart';
import '../models/notebook_entry.dart';
import '../models/pending_action_preview.dart';
import '../models/reminder_rule.dart';
import '../models/todo_task.dart';
import '../models/unified_item.dart';
import '../providers/app_providers.dart';
import 'planner_service.dart';
import '../views/timeline/timeline_data.dart';

/// The durable context attached to one Inbox capture conversation.
///
/// This is deliberately a projection of workspace state. It does not create
/// or mutate any workspace item, so recording a capture in Chat can never
/// repeat the organizer's work.
class InboxCaptureTrace {
  final String reply;
  final List<Map<String, dynamic>> items;
  final bool activate;
  final bool hasReminder;
  final bool hasPendingConfirmation;
  final List<InboxCaptureOverlap> overlaps;

  const InboxCaptureTrace({
    required this.reply,
    required this.items,
    required this.activate,
    required this.hasReminder,
    required this.hasPendingConfirmation,
    required this.overlaps,
  });
}

/// A conflict involving the event created by the current capture. Keeping
/// this small and serializable lets the caller show the warning once without
/// putting transient conflict state into the Plan page.
class InboxCaptureOverlap {
  final String firstId;
  final String firstTitle;
  final String secondId;
  final String secondTitle;

  const InboxCaptureOverlap({
    required this.firstId,
    required this.firstTitle,
    required this.secondId,
    required this.secondTitle,
  });
}

/// Builds the trace for a capture after the normal organizer has finished.
///
/// The provider result is the source of truth for the capture ID. The lists
/// are read after organization so this service can attach the actual todo,
/// note, event, and reminder IDs that the next chat turn can edit.
class InboxCaptureTraceService {
  static InboxCaptureTrace build({
    required String sourceText,
    required DiaryAddResult result,
    required Iterable<DiaryEntry> entries,
    required Iterable<TodoTask> todos,
    required Iterable<NotebookEntry> notes,
    required Iterable<ReminderRule> rules,
  }) {
    final sourceEntryId =
        result.entryId ??
        result.sourceEntry?.id ??
        result.reminderConfirmation?.entry.id ??
        result.noteId;
    final sourceEntry =
        _findEntry(entries, sourceEntryId) ??
        result.sourceEntry ??
        result.reminderConfirmation?.entry;
    final itemMap = <String, Map<String, dynamic>>{};

    void addItem({
      required String type,
      required String? id,
      required String? title,
    }) {
      final cleanId = id?.trim() ?? '';
      if (cleanId.isEmpty) return;
      final cleanTitle = title?.trim();
      itemMap.putIfAbsent('$type:$cleanId', () {
        return <String, dynamic>{
          'type': type,
          'id': cleanId,
          'title': cleanTitle == null || cleanTitle.isEmpty
              ? '未命名事项'
              : cleanTitle,
        };
      });
    }

    final sourceCategory = sourceEntry?.category;
    final createdTodos = sourceEntryId == null
        ? const <TodoTask>[]
        : todos.where((todo) => todo.sourceEntryId == sourceEntryId).toList();
    final createdTodoIds = createdTodos.map((todo) => todo.id).toSet();

    // The source diary row remains visible for events and drafts. Notes are
    // promoted out of the diary box, so use sourceEntry as their fallback.
    if (sourceEntry != null) {
      switch (sourceCategory) {
        case 'event':
          addItem(
            type: 'event',
            id: sourceEntry.id,
            title: eventDisplayTitle(sourceEntry),
          );
        case 'draft':
          addItem(
            type: 'draft',
            id: sourceEntry.id,
            title: sourceEntry.content,
          );
        case 'note':
          addItem(
            type: 'note',
            id: result.noteId ?? sourceEntry.id,
            title: sourceEntry.aiSummary ?? sourceEntry.content,
          );
        case 'todo':
          // The source row is useful context only when no concrete todo was
          // produced. A created todo is the editable public result.
          if (createdTodos.isEmpty) {
            addItem(
              type: 'draft',
              id: sourceEntry.id,
              title: sourceEntry.content,
            );
          }
      }
    }

    for (final todo in createdTodos) {
      addItem(type: 'todo', id: todo.id, title: todo.title);
    }

    if (result.noteId != null) {
      final note = _findNote(notes, result.noteId!);
      addItem(
        type: 'note',
        id: result.noteId,
        title: note?.title ?? sourceEntry?.aiSummary ?? sourceEntry?.content,
      );
    }

    final targetTodoIds = createdTodoIds;
    final generatedReminders = rules.where((rule) {
      if (!rule.isActive || rule.targetId == null) return false;
      final sourceEventId = sourceEntry?.category == 'event'
          ? sourceEntry?.id
          : null;
      if (rule.targetType == 'event' && sourceEventId != null) {
        return rule.targetId == sourceEventId;
      }
      return rule.targetType == 'todo' && targetTodoIds.contains(rule.targetId);
    }).toList();
    for (final rule in generatedReminders) {
      addItem(type: 'reminder', id: rule.id, title: rule.title);
    }

    final pendingReminder = result.reminderConfirmation;
    final pendingAction = result.pendingActionPreview;
    final visibleEvents = <String, DiaryEntry>{};
    for (final entry in entries) {
      if (entry.isTimelineVisible) visibleEvents[entry.id] = entry;
    }
    if (sourceEntry?.isTimelineVisible == true) {
      visibleEvents[sourceEntry!.id] = sourceEntry;
    }
    final createdEventId = sourceEntry?.category == 'event'
        ? sourceEntry!.id
        : null;
    final overlaps = _overlapsForNewEvent(
      createdEventId: createdEventId,
      sourceEntry: sourceEntry,
      entries: visibleEvents.values,
      rules: rules,
    );

    final hasReminder =
        generatedReminders.isNotEmpty || pendingReminder != null;
    final hasPending =
        pendingAction != null && !pendingAction.isEmpty ||
        pendingReminder != null;
    final reply = _reply(
      result: result,
      sourceText: sourceText,
      items: itemMap.values.toList(growable: false),
      pendingReminder: pendingReminder,
      pendingAction: pendingAction,
      overlaps: overlaps,
      hasReminder: hasReminder,
    );
    return InboxCaptureTrace(
      reply: reply,
      items: itemMap.values.toList(growable: false),
      activate:
          hasReminder ||
          hasPending ||
          overlaps.isNotEmpty ||
          result.outcome == DiaryAddOutcome.aiFailed,
      hasReminder: hasReminder,
      hasPendingConfirmation: hasPending,
      overlaps: overlaps,
    );
  }

  static DiaryEntry? _findEntry(Iterable<DiaryEntry> entries, String? id) {
    if (id == null || id.trim().isEmpty) return null;
    for (final entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  static NotebookEntry? _findNote(Iterable<NotebookEntry> notes, String id) {
    for (final note in notes) {
      if (note.id == id) return note;
    }
    return null;
  }

  static List<InboxCaptureOverlap> _overlapsForNewEvent({
    required String? createdEventId,
    required DiaryEntry? sourceEntry,
    required Iterable<DiaryEntry> entries,
    required Iterable<ReminderRule> rules,
  }) {
    if (createdEventId == null || sourceEntry == null) {
      return const <InboxCaptureOverlap>[];
    }
    final allEvents = entries.toList();
    final day = sourceEntry.sortTime;
    final daySummary = buildTimelineDaySummary(
      day: DateTime(day.year, day.month, day.day),
      events: allEvents,
      todos: const [],
      floatingTodoPolicy: TimelineFloatingTodoPolicy.exclude,
      rules: rules.toList(),
    );
    final projected = <String, DiaryEntry>{};
    void addProjected(DiaryEntry event) {
      final key =
          '${event.id}|${event.sortTime.toIso8601String()}|${event.endTime?.toIso8601String()}';
      projected[key] = event;
    }

    for (final event in allEvents) {
      addProjected(event);
    }
    for (final event in daySummary.events) {
      addProjected(event);
    }
    final periodStart = DateTime(day.year, day.month, day.day);
    final periodEnd = periodStart.add(const Duration(days: 1));
    for (final event in eventsOverlappingPeriod(
      allEvents,
      periodStart,
      periodEnd,
    )) {
      addProjected(event);
    }
    return findEventConflicts(projected.values)
        .where(
          (conflict) =>
              conflict.first.id == createdEventId ||
              conflict.second.id == createdEventId,
        )
        .map(
          (conflict) => InboxCaptureOverlap(
            firstId: conflict.first.id,
            firstTitle: eventDisplayTitle(conflict.first),
            secondId: conflict.second.id,
            secondTitle: eventDisplayTitle(conflict.second),
          ),
        )
        .toList(growable: false);
  }

  static String _reply({
    required DiaryAddResult result,
    required String sourceText,
    required List<Map<String, dynamic>> items,
    required AiReminderConfirmation? pendingReminder,
    required PendingActionPreview? pendingAction,
    required List<InboxCaptureOverlap> overlaps,
    required bool hasReminder,
  }) {
    if (result.outcome == DiaryAddOutcome.aiFailed) {
      return '原文已保存，但尚未整理成事项。${result.failureReason ?? '模型整理未完成'}。可以在这里继续说明或编辑原文。';
    }
    final onlyDrafts =
        items.isNotEmpty && items.every((item) => item['type'] == 'draft');
    final parts = <String>[onlyDrafts ? '已保存原文，尚未创建待办或事件。' : '已记下。'];
    final records = items
        .where((item) => item['type'] != 'draft')
        .map(
          (item) => '${_typeLabel(item['type']?.toString())}「${item['title']}」',
        )
        .toList();
    if (records.isNotEmpty) {
      parts.add('已整理：${records.join('、')}。');
    }
    if (hasReminder) {
      if (pendingReminder != null) {
        final needsTime =
            pendingReminder.entry.eventTime == null &&
            pendingReminder.intent.scheduledAt == null &&
            pendingReminder.intent.todoDeadline == null &&
            pendingReminder.intent.reminder.scheduleType == 'once';
        parts.add(needsTime ? '想在什么时候提醒？可以直接在这里告诉我。' : '请确认下面的提醒设置。');
      } else {
        final reminders = items
            .where((item) => item['type'] == 'reminder')
            .map((item) => item['title']?.toString() ?? '提醒')
            .toList();
        if (reminders.isNotEmpty) parts.add('已生成提醒：${reminders.join('、')}。');
      }
    }
    if (pendingAction != null && !pendingAction.isEmpty) {
      parts.add('有一项操作待确认：${pendingAction.title}。');
    }
    if (overlaps.isNotEmpty) {
      final details = overlaps
          .map((overlap) => '${overlap.firstTitle} 与 ${overlap.secondTitle}')
          .join('；');
      parts.add('与$details时间重叠，可以保留或修改。');
    }
    return parts.join(' ');
  }

  static String _typeLabel(String? type) => switch (type) {
    'todo' => '待办',
    'event' => '事件',
    'note' => '笔记',
    'reminder' => '提醒',
    'draft' => '收件箱原文',
    _ => '条目',
  };
}
