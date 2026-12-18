import '../models/diary_entry.dart';
import '../models/reminder_rule.dart';
import '../models/todo_task.dart';
import 'recurrence_service.dart';
import 'reminder_timing_policy.dart';

class RuntimeReminderHit {
  final ReminderRule rule;
  final DateTime occurrenceTime;

  /// The original recurrence slot, when this occurrence was moved by an
  /// override.  It keeps the runtime idempotency key stable while the
  /// displayed/fired time remains [occurrenceTime].
  final DateTime? originalOccurrenceTime;
  final DateTime fireTime;
  final int advanceMinutes;

  const RuntimeReminderHit({
    required this.rule,
    required this.occurrenceTime,
    this.originalOccurrenceTime,
    required this.fireTime,
    required this.advanceMinutes,
  });

  String get key =>
      '${rule.id}:${(originalOccurrenceTime ?? occurrenceTime).toIso8601String()}:$advanceMinutes';
}

class RuntimeReminderService {
  static const Duration defaultGraceWindow = Duration(minutes: 30);
  // Opening reminders are useful even when the student was asleep or the
  // portable tray was not running at the exact opening time.  Keep this
  // recovery window local to the opening role; execution/deadline reminders
  // retain the short grace period below.
  static const Duration openingRecoveryWindow = Duration(hours: 24);

  /// Returns whether a recurring-todo refresh should run for [now].
  ///
  /// The app invokes refresh on startup, midnight, and every resume. Keeping
  /// this date-only gate in the service prevents a daily task that was just
  /// completed from being reopened by a same-day resume callback.
  static bool shouldRefreshRecurringTodos(
    DateTime? lastRefreshDay,
    DateTime now,
  ) {
    if (lastRefreshDay == null) return true;
    return lastRefreshDay.year != now.year ||
        lastRefreshDay.month != now.month ||
        lastRefreshDay.day != now.day;
  }

  static List<ReminderRule> timelineFallbackRules(
    List<DiaryEntry> entries, {
    Set<String> ignoredEntryIds = const {},
  }) {
    return entries
        .where(
          (entry) =>
              entry.category == 'event' &&
              !entry.isArchived &&
              !entry.isCompleted &&
              entry.eventTime != null &&
              !ignoredEntryIds.contains(entry.id),
        )
        .map(
          (entry) => ReminderRule(
            id: 'timeline:${entry.id}',
            title: entry.content,
            targetType: 'event',
            targetId: entry.id,
            category: entry.tags.isEmpty ? 'timeline' : entry.tags.first,
            importance: 'important',
            disturbanceLevel: 'normal',
            scheduleType: 'once',
            anchorTime: entry.eventTime,
            advanceMinutes: [ReminderTimingPolicy.eventAdvanceMinutes],
            note: entry.location,
            createdAt: entry.timestamp,
            updatedAt: entry.timestamp,
          ),
        )
        .toList();
  }

  /// 返回所有到期的提醒（不过滤 disturbanceLevel）。
  /// 调用方应根据 rule.disturbanceLevel 决定展示方式。
  static List<RuntimeReminderHit> dueReminders(
    List<ReminderRule> rules,
    DateTime now, {
    Duration graceWindow = defaultGraceWindow,
    Set<String> dismissedKeys = const {},
    Set<String> completedTodoIds = const {},
    Set<String> invalidTodoIds = const {},
    Set<String>? knownTodoIds,
    Map<String, DateTime?> todoScheduledAt = const {},
    Map<String, DateTime?> todoOpeningAt = const {},
    Map<String, DateTime?> todoDeadlines = const {},
    Map<String, DateTime?>? eventTimes,
    Set<String>? knownEventIds,
  }) {
    // Several lead times are useful during normal operation, but when the
    // app wakes after sleeping they may all be inside the grace window. Keep
    // only the latest due lead time for one occurrence so recovery produces a
    // single calm cue. Rule ids and original occurrence times stay in the
    // grouping key, so distinct reminder rounds remain independent.
    final dueByOccurrence = <String, RuntimeReminderHit>{};
    final eventInventory = knownEventIds ?? eventTimes?.keys.toSet();
    for (final rule in rules) {
      // A portable process can be alive while its Hive state has changed in
      // another process, or after an imported backup removed a target. Never
      // surface a reminder that cannot be opened. The nullable argument keeps
      // the pure helper backwards compatible for callers that only exercise
      // standalone/event rules.
      if (rule.targetType == 'todo' &&
          (rule.targetId == null ||
              (knownTodoIds != null &&
                  !knownTodoIds.contains(rule.targetId)))) {
        continue;
      }
      // A persisted event rule can outlive its source event after an import
      // or an edit in another process.  Callers that have a current event
      // inventory can opt into this guard without changing the pure helper's
      // legacy behavior for standalone tests.
      if (rule.targetType == 'event' &&
          rule.targetId != null &&
          eventInventory != null &&
          !eventInventory.contains(rule.targetId)) {
        continue;
      }
      // An execution reminder belongs to the task's current plan, not to a
      // copied timestamp on the rule. This matters for the portable tray
      // loop, which may run before the next full notification reconciliation.
      // Keep recurring rules on their own recurrence anchor; their schedule is
      // intentionally independent from a one-off task arrangement.
      final isOneOffExecutionReminder =
          rule.targetType == 'todo' &&
          rule.note == '事项提醒' &&
          rule.scheduleType == 'once' &&
          rule.targetId != null &&
          todoScheduledAt.containsKey(rule.targetId);
      final isOneOffOpeningReminder =
          rule.targetType == 'todo' &&
          rule.note == '开放提醒' &&
          rule.scheduleType == 'once' &&
          rule.targetId != null &&
          todoOpeningAt.containsKey(rule.targetId);
      final isOneOffDeadlineReminder =
          rule.targetType == 'todo' &&
          !rule.isCustomReminder &&
          rule.scheduleType == 'once' &&
          rule.note != '事项提醒' &&
          rule.note != '开放提醒' &&
          rule.targetId != null &&
          todoDeadlines.containsKey(rule.targetId);
      final effectiveRule = isOneOffExecutionReminder
          ? (todoScheduledAt[rule.targetId] == null
                ? rule.copyWith(clearAnchorTime: true)
                : rule.copyWith(anchorTime: todoScheduledAt[rule.targetId]))
          : isOneOffOpeningReminder
          ? (todoOpeningAt[rule.targetId] == null
                ? rule.copyWith(clearAnchorTime: true)
                : rule.copyWith(anchorTime: todoOpeningAt[rule.targetId]))
          : isOneOffDeadlineReminder
          ? (todoDeadlines[rule.targetId] == null
                ? rule.copyWith(clearAnchorTime: true)
                : rule.copyWith(anchorTime: todoDeadlines[rule.targetId]))
          : rule.targetType == 'event' &&
                !rule.isCustomReminder &&
                rule.scheduleType == 'once' &&
                rule.targetId != null &&
                eventTimes?.containsKey(rule.targetId) == true
          ? (eventTimes![rule.targetId] == null
                ? rule.copyWith(clearAnchorTime: true)
                : rule.copyWith(anchorTime: eventTimes[rule.targetId]))
          : rule;
      if (!effectiveRule.isActive || effectiveRule.anchorTime == null) {
        continue;
      }

      final isTodoOpeningReminder =
          effectiveRule.targetType == 'todo' && effectiveRule.note == '开放提醒';
      final reminderGraceWindow = isTodoOpeningReminder
          ? openingRecoveryWindow > graceWindow
                ? openingRecoveryWindow
                : graceWindow
          : graceWindow;
      // An opening reminder is a recovery cue, not an open-ended overdue
      // notification.  Once the task's deadline has passed, or the opening
      // is older than the recovery window, it must not be replayed.
      if (isTodoOpeningReminder) {
        final opening = effectiveRule.anchorTime!;
        final deadline = todoDeadlines[effectiveRule.targetId];
        if (now.isAfter(opening.add(openingRecoveryWindow)) ||
            (deadline != null && !now.isBefore(deadline))) {
          continue;
        }
      }

      // A recurring todo is reset at the next calendar occurrence. While it
      // is completed, suppress runtime hits so finishing today's task does
      // not immediately produce another reminder from the same rule.
      if (rule.targetType == 'todo' && rule.targetId != null) {
        if (completedTodoIds.contains(rule.targetId)) {
          continue;
        }
        // A custom reminder has its own user-chosen time and remains useful
        // for a recoverable todo whose fields still need completion. The
        // source's invalid state only suppresses generated todo cues.
        if (!rule.isCustomReminder && invalidTodoIds.contains(rule.targetId)) {
          continue;
        }
      }

      // silent 级别不触发运行时通知（仅在早报中可见）
      if (effectiveRule.disturbanceLevel == 'silent') continue;
      final advances = ReminderTimingPolicy.advancesFor(effectiveRule);
      final maxAdvance = advances.reduce((a, b) => a > b ? a : b);
      final occurrences = RecurrenceService.occurrencesBetween(
        effectiveRule,
        now.subtract(reminderGraceWindow),
        now.add(Duration(minutes: maxAdvance)),
      );
      for (final value in occurrences) {
        final occurrence = value.scheduledTime;
        for (final advance in advances) {
          final fireTime = occurrence.subtract(Duration(minutes: advance));
          final hit = RuntimeReminderHit(
            rule: rule,
            occurrenceTime: occurrence,
            originalOccurrenceTime: value.originalTime,
            fireTime: fireTime,
            advanceMinutes: advance,
          );
          if (_isDue(fireTime, now, reminderGraceWindow)) {
            final occurrenceKey =
                '${rule.id}:${value.originalTime.toIso8601String()}';
            final previous = dueByOccurrence[occurrenceKey];
            // Duplicate rules or duplicate legacy rows should not produce
            // duplicate runtime notifications for the same stable hit. When
            // several lead times are due together, the most recent one is
            // the actionable recovery cue.
            if (previous == null || hit.fireTime.isAfter(previous.fireTime)) {
              dueByOccurrence[occurrenceKey] = hit;
            }
          }
        }
      }
    }
    final hits = dueByOccurrence.values
        .where((hit) => !dismissedKeys.contains(hit.key))
        .toList();
    hits.sort((a, b) => a.fireTime.compareTo(b.fireTime));
    return hits;
  }

  static bool _isDue(DateTime fireTime, DateTime now, Duration graceWindow) {
    return !fireTime.isAfter(now) &&
        fireTime.isAfter(now.subtract(graceWindow));
  }

  /// 计算需要重置的周期性待办。
  ///
  /// 重置日直接复用 [RecurrenceService] 的发生日判断，确保 weekly 的
  /// 多个星期、monthly 的 15/31 号以及 skip/end 边界都和提醒一致。
  static List<TodoTask> computeRecurringTodoResets(
    List<TodoTask> todos,
    List<ReminderRule> rules,
    DateTime now,
  ) {
    final updated = <TodoTask>[];
    final localNow = now.toLocal();
    final today = calendarDate(localNow);
    final recurringRules = rules.where(
      (r) =>
          r.isActive &&
          !r.isCustomReminder &&
          r.targetType == 'todo' &&
          [
            'daily',
            'weekly',
            'every_n_days',
            'monthly',
          ].contains(r.scheduleType),
    );
    final recurringRulesByTodo = <String, List<ReminderRule>>{};
    for (final rule in recurringRules) {
      final targetId = rule.targetId;
      if (targetId == null) continue;
      recurringRulesByTodo
          .putIfAbsent(targetId, () => <ReminderRule>[])
          .add(rule);
    }

    for (final todo in todos) {
      if (!todo.isCompleted) continue;
      if (todo.isArchived) continue;
      final candidateRules = recurringRulesByTodo[todo.id];
      if (candidateRules == null ||
          !candidateRules.any((rule) => _shouldResetForRule(rule, localNow))) {
        continue;
      }
      // A fresh process has no in-memory refresh day, so startup may call
      // this method again on the same calendar day that the student finished
      // the recurring task. Keep that completion for today's occurrence;
      // otherwise a restart can reopen the task and emit the same reminder a
      // second time. Legacy rows without completedAt retain the old date-only
      // behavior because their completion date is unknown.
      final completedAt = todo.completedAt;
      if (completedAt != null &&
          calendarDate(completedAt.toLocal()).isAtSameMomentAs(today)) {
        continue;
      }
      todo.isCompleted = false;
      updated.add(todo);
    }
    return updated;
  }

  static bool _shouldResetForRule(ReminderRule rule, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    // Legacy daily rules may not have persisted an anchor time. Keep those
    // tasks usable while newer rules use the recurrence engine below.
    if (rule.anchorTime == null) {
      return rule.scheduleType == 'daily' ||
          (rule.scheduleType == 'weekly' && now.weekday == DateTime.monday);
    }
    return RecurrenceService.occurrenceOn(rule, today) != null;
  }
}
