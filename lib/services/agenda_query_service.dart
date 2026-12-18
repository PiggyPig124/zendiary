import '../models/diary_entry.dart';
import '../models/recurrence_override.dart';
import '../models/reminder_rule.dart';
import '../models/todo_task.dart';
import 'recurrence_service.dart';
import 'reminder_timing_policy.dart';

/// Read-only projection used by the assistant's date-range agenda query.
///
/// This deliberately works from the same source models as the timeline. It
/// does not write, mutate, or cache any source record. The public map is kept
/// small so a long agenda can safely be returned to a chat model.
class AgendaQueryService {
  const AgendaQueryService._();

  static const List<String> _todoFields = [
    'deadline',
    'opensAt',
    'scheduledAt',
    'attentionDate',
  ];

  static const Set<String> _recurringSchedules = {
    'daily',
    'weekly',
    'every_n_days',
    'monthly',
  };

  /// Builds a sorted, paged agenda for the half-open interval
  /// `[startDate, endDate)`.
  static Map<String, dynamic> query({
    required DateTime startDate,
    required DateTime endDate,
    required List<DiaryEntry> events,
    required List<TodoTask> todos,
    required List<ReminderRule> rules,
    int offset = 0,
    int limit = 15,
  }) {
    if (!endDate.isAfter(startDate)) {
      throw ArgumentError('endDate 必须晚于 startDate');
    }
    if (endDate.difference(startDate) > const Duration(days: 62)) {
      throw ArgumentError('日期范围不能超过 62 天');
    }
    if (offset < 0) throw ArgumentError('offset 不能小于 0');
    if (limit < 1 || limit > 30) {
      throw ArgumentError('limit 必须是 1 到 30 之间的整数');
    }

    final records = <_AgendaRecord>[];
    final activeEvents = events
        .where((event) => event.category == 'event' && !event.isArchived)
        .toList();
    final activeTodos = todos.where((todo) => !todo.isArchived).toList();
    final eventById = <String, DiaryEntry>{
      for (final event in activeEvents) event.id: event,
    };
    final todoById = <String, TodoTask>{
      for (final todo in activeTodos) todo.id: todo,
    };

    _addTodoRecords(records, activeTodos, rules, startDate, endDate);
    _addEventRecords(records, activeEvents, rules, startDate, endDate);
    _addReminderRecords(
      records,
      rules,
      eventById,
      todoById,
      startDate,
      endDate,
    );

    // The same source and instant can be produced by a native event and an
    // old duplicate rule row. Keep the first deterministic projection.
    final deduped = <String, _AgendaRecord>{};
    for (final record in records) {
      deduped.putIfAbsent(record.identityKey, () => record);
    }
    final all = deduped.values.toList()..sort(_compareRecords);
    final page = all
        .skip(offset)
        .take(limit)
        .map((item) => item.toJson())
        .toList();
    final nextOffset = offset + page.length < all.length
        ? offset + page.length
        : null;
    final undatedTodoCount = activeTodos.where((todo) {
      return todo.deadline == null &&
          todo.opensAt == null &&
          todo.scheduledAt == null &&
          todo.attentionDate == null &&
          !todo.isCompleted;
    }).length;

    return {
      'startDate': startDate.toIso8601String(),
      'endDate': endDate.toIso8601String(),
      'endExclusive': true,
      'items': page,
      'total': all.length,
      'offset': offset,
      'limit': limit,
      'hasMore': nextOffset != null,
      'nextOffset': nextOffset,
      'undatedTodoCount': undatedTodoCount,
    };
  }

  /// Returns the next class that starts later today.
  ///
  /// A class is always projected from an event source. Reminder rules are
  /// consulted only when they are non-custom recurring rules linked to that
  /// event; a reminder by itself can therefore never become a class. The
  /// result intentionally stops at today's earliest start. If more than one
  /// class starts at that instant all of them are returned and [ambiguous] is
  /// set, so callers do not have to guess which course the student meant.
  static Map<String, dynamic> queryNextClass({
    required List<DiaryEntry> events,
    required List<ReminderRule> rules,
    DateTime? now,
  }) {
    final current = (now ?? DateTime.now()).toLocal();
    final today = DateTime(current.year, current.month, current.day);
    final tomorrow = today.add(const Duration(days: 1));
    final queryEnd = tomorrow.subtract(const Duration(microseconds: 1));
    final candidates = <_NextClassRecord>[];
    final seen = <String>{};

    final activeEvents =
        events
            .where((event) => event.category == 'event' && !event.isArchived)
            .toList()
          ..sort((a, b) => a.id.compareTo(b.id));

    for (final event in activeEvents) {
      final recurringRules =
          rules
              .where(
                (rule) =>
                    rule.isActive &&
                    !rule.isCustomReminder &&
                    rule.targetType == 'event' &&
                    rule.targetId == event.id &&
                    _recurringSchedules.contains(rule.scheduleType),
              )
              .toList()
            ..sort((a, b) => a.id.compareTo(b.id));

      if (recurringRules.isEmpty) {
        final eventTime = event.eventTime?.toLocal();
        if (eventTime == null ||
            !eventTime.isAfter(current) ||
            !_sameDate(eventTime, today) ||
            event.isCompleted) {
          continue;
        }
        final candidate = _nextClassRecord(
          event: event,
          scheduledTime: eventTime,
          originalTime: eventTime,
        );
        if (candidate != null && seen.add(candidate.identityKey)) {
          candidates.add(candidate);
        }
        continue;
      }

      for (final rule in recurringRules) {
        final occurrences = RecurrenceService.occurrencesBetween(
          rule,
          today,
          queryEnd,
          includeCompleted: true,
        );
        for (final occurrence in occurrences) {
          final scheduled = occurrence.scheduledTime;
          if (!scheduled.isAfter(current) || !_sameDate(scheduled, today)) {
            continue;
          }
          // Completion belongs to this occurrence only. Keeping the source
          // event itself out of this check is what lets the next weekly
          // occurrence remain visible after today's class is completed.
          if (occurrence.override?.isCompleted == true) continue;
          final candidate = _nextClassRecord(
            event: event,
            ruleTitle: rule.title,
            ruleId: rule.id,
            scheduledTime: scheduled,
            originalTime: occurrence.originalTime,
            override: occurrence.override,
          );
          if (candidate != null && seen.add(candidate.identityKey)) {
            candidates.add(candidate);
          }
        }
      }
    }

    candidates.sort((left, right) {
      final time = left.scheduledTime.compareTo(right.scheduledTime);
      if (time != 0) return time;
      return left.identityKey.compareTo(right.identityKey);
    });

    final earliest = candidates.isEmpty ? null : candidates.first.scheduledTime;
    final earliestItems = earliest == null
        ? const <_NextClassRecord>[]
        : candidates
              .where(
                (candidate) =>
                    candidate.scheduledTime.isAtSameMomentAs(earliest),
              )
              .toList();
    final ambiguous = earliestItems.length > 1;
    return {
      'date': _dateString(today),
      'now': current.toIso8601String(),
      'items': earliestItems.map((candidate) => candidate.toJson()).toList(),
      'total': earliestItems.length,
      'ambiguous': ambiguous,
      'status': earliestItems.isEmpty
          ? 'empty'
          : ambiguous
          ? 'ambiguous'
          : 'found',
    };
  }

  static _NextClassRecord? _nextClassRecord({
    required DiaryEntry event,
    required DateTime scheduledTime,
    required DateTime originalTime,
    RecurrenceOverride? override,
    String? ruleId,
    String? ruleTitle,
  }) {
    final title = override?.newContent?.trim().isNotEmpty == true
        ? override!.newContent!.trim()
        : _eventTitle(event) == '未命名日程' && ruleTitle?.trim().isNotEmpty == true
        ? ruleTitle!.trim()
        : _eventTitle(event);
    final identity = _courseIdentity([title, event.content, ruleTitle]);
    if (identity == null) return null;
    final duration = override?.clearDurationMinutes == true
        ? null
        : override?.newDurationMinutes ?? event.durationMinutes;
    final location = override?.clearLocation == true
        ? null
        : override?.newLocation ?? event.location;
    return _NextClassRecord(
      identityKey: '${event.id}:${scheduledTime.toIso8601String()}',
      sourceId: event.id,
      scheduledTime: scheduledTime,
      originalTime: originalTime,
      title: title,
      location: location,
      endTime: duration == null
          ? null
          : scheduledTime.add(Duration(minutes: duration)),
      courseCode: identity.courseCode,
      classType: identity.classType,
      recurrenceRuleId: ruleId,
      completionScope: ruleId == null ? 'item' : 'occurrence',
    );
  }

  static _CourseIdentity? _courseIdentity(Iterable<String?> values) {
    final combined = values
        .whereType<String>()
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .join(' ');
    if (combined.isEmpty) return null;

    final modality = RegExp(
      r'(?<![a-z])((?:lecture|tutorial|lab(?:oratory)?))(?![a-z])',
      caseSensitive: false,
    ).firstMatch(combined);
    final course = RegExp(
      r'(?<![A-Za-z0-9])([A-Za-z]{2,6}\d{3,4})(?:[-_]([A-Za-z])\d{1,3})?(?![A-Za-z0-9])',
      caseSensitive: false,
    ).firstMatch(combined);
    final numericCourse = RegExp(
      r'(?<![A-Za-z0-9])(\d{4})(?=\s*(?:lecture|tutorial|lab(?:oratory)?)(?![a-z]))',
      caseSensitive: false,
    ).firstMatch(combined);
    if (modality == null && course == null && numericCourse == null) {
      return null;
    }

    final sectionType = course?.group(2)?.toUpperCase();
    final classType = modality?.group(1)?.toLowerCase() == 'laboratory'
        ? 'lab'
        : modality?.group(1)?.toLowerCase() ??
              switch (sectionType) {
                'T' => 'tutorial',
                'L' => 'lab',
                _ => null,
              };
    return _CourseIdentity(
      courseCode: course?.group(1)?.toUpperCase() ?? numericCourse?.group(1),
      classType: classType,
    );
  }

  static bool _sameDate(DateTime left, DateTime right) =>
      left.toLocal().year == right.toLocal().year &&
      left.toLocal().month == right.toLocal().month &&
      left.toLocal().day == right.toLocal().day;

  static void _addTodoRecords(
    List<_AgendaRecord> records,
    List<TodoTask> todos,
    List<ReminderRule> rules,
    DateTime start,
    DateTime end,
  ) {
    for (final todo in todos) {
      final recurring = _hasRecurringTodoRule(todo.id, rules);
      final byInstant = <String, _TodoDateMatch>{};
      for (final field in _todoFields) {
        final value = _todoDate(todo, field);
        if (value == null || !_inHalfOpen(value, start, end)) continue;
        final key = value.toIso8601String();
        final match = byInstant.putIfAbsent(
          key,
          () => _TodoDateMatch(time: value),
        );
        match.fields.add(field);
      }
      for (final match in byInstant.values) {
        final fields = List<String>.from(match.fields);
        final completion = _todoCompletion(
          todo,
          match.time,
          recurring: recurring,
        );
        final status = recurring
            ? completion.isCompleted == true
                  ? 'completed'
                  : _todoStatus(todo, isCompleted: false)
            : _todoStatus(todo, isCompleted: completion.isCompleted);
        records.add(
          _AgendaRecord(
            sourceType: 'todo',
            sourceId: todo.id,
            occurrenceTime: match.time,
            title: todo.title,
            location: null,
            matchedField: fields.first,
            matchedFields: fields,
            status: status,
            identityKey: 'todo:${todo.id}:${match.time.toIso8601String()}',
            isCompleted: completion.isCompleted,
            completedAt: completion.completedAt,
            completionScope: recurring ? 'occurrence' : 'item',
            scopeDate: _dateString(match.time),
          ),
        );
      }
    }
  }

  static bool _hasRecurringTodoRule(String todoId, List<ReminderRule> rules) {
    return rules.any(
      (rule) =>
          rule.isActive &&
          !rule.isCustomReminder &&
          rule.targetType == 'todo' &&
          rule.targetId == todoId &&
          _recurringSchedules.contains(rule.scheduleType),
    );
  }

  static _Completion _todoCompletion(
    TodoTask todo,
    DateTime scopeTime, {
    required bool recurring,
  }) {
    if (!recurring) {
      return _Completion(
        isCompleted: todo.isCompleted,
        completedAt: todo.completedAt,
      );
    }

    // A recurring todo stores one completion bit for the currently active
    // occurrence. Once the next occurrence is projected, only a completion
    // timestamp on that local calendar date can carry over to it. Legacy rows
    // may have no timestamp; never invent a completion date.
    final completedAt = todo.completedAt;
    if (completedAt == null) {
      // Legacy recurring rows have no way to identify which occurrence the
      // stored completion bit belongs to. Report the occurrence as unknown
      // instead of leaking today's (or an old) completion into every date.
      return _Completion(
        isCompleted: todo.isCompleted ? null : false,
        completedAt: null,
      );
    }
    final sameDate = _sameDate(completedAt, scopeTime);
    return _Completion(
      isCompleted: todo.isCompleted && sameDate,
      completedAt: todo.isCompleted && sameDate ? completedAt : null,
    );
  }

  static void _addEventRecords(
    List<_AgendaRecord> records,
    List<DiaryEntry> events,
    List<ReminderRule> rules,
    DateTime start,
    DateTime end,
  ) {
    // Durations are capped at 1440 minutes in DiaryEntry and
    // RecurrenceOverride. Looking back one day lets an overnight event that
    // intersects the query start remain visible without scanning history.
    final eventSearchStart = start.subtract(const Duration(days: 1));
    for (final event in events) {
      final recurringRules = rules.where((rule) {
        return rule.isActive &&
            !rule.isCustomReminder &&
            rule.targetType == 'event' &&
            rule.targetId == event.id &&
            _recurringSchedules.contains(rule.scheduleType);
      }).toList()..sort((a, b) => a.id.compareTo(b.id));

      if (recurringRules.isEmpty ||
          recurringRules.every((rule) => rule.anchorTime == null)) {
        final eventTime = event.eventTime;
        if (eventTime != null &&
            _eventIntersectsRange(
              eventTime,
              event.durationMinutes,
              start,
              end,
            )) {
          records.add(
            _eventRecord(
              event,
              eventTime: eventTime,
              completionScope: recurringRules.isEmpty ? 'item' : 'template',
              requiresOccurrenceQuery: recurringRules.isNotEmpty,
              isCompleted: recurringRules.isEmpty ? event.isCompleted : null,
              status: recurringRules.isEmpty ? null : 'active',
              scopeDate: recurringRules.isEmpty ? _dateString(eventTime) : null,
            ),
          );
        }
        continue;
      }

      final emitted = <String>{};
      for (final rule in recurringRules) {
        final occurrences = RecurrenceService.occurrencesBetween(
          rule,
          eventSearchStart,
          _inclusiveEnd(end),
          includeCompleted: true,
        );
        for (final occurrence in occurrences) {
          final duration = occurrence.override?.clearDurationMinutes == true
              ? null
              : occurrence.override?.newDurationMinutes ??
                    event.durationMinutes;
          if (!_eventIntersectsRange(
            occurrence.scheduledTime,
            duration,
            start,
            end,
          )) {
            continue;
          }
          final key = occurrence.scheduledTime.toIso8601String();
          if (!emitted.add(key)) continue;
          records.add(
            _eventRecord(
              event,
              eventTime: occurrence.scheduledTime,
              override: occurrence.override,
              status: occurrence.override?.isCompleted == true
                  ? 'completed'
                  : 'active',
              isCompleted: occurrence.override?.isCompleted == true,
              completedAt: occurrence.override?.completedAt,
              completionScope: 'occurrence',
              scopeDate: _dateString(occurrence.scheduledTime),
            ),
          );
        }
      }
    }
  }

  static void _addReminderRecords(
    List<_AgendaRecord> records,
    List<ReminderRule> rules,
    Map<String, DiaryEntry> eventById,
    Map<String, TodoTask> todoById,
    DateTime start,
    DateTime end,
  ) {
    for (final rule in rules) {
      if (!rule.isActive) continue;

      final event = rule.targetType == 'event' && rule.targetId != null
          ? eventById[rule.targetId]
          : null;
      final todo = rule.targetType == 'todo' && rule.targetId != null
          ? todoById[rule.targetId]
          : null;
      if (rule.targetType == 'event' && event == null) continue;
      if (rule.targetType == 'todo' && todo == null) continue;

      // Archived sources never have a live reminder. A completed one-off
      // target is similarly inactive; recurring todo rules remain useful for
      // future occurrences and are filtered per occurrence below.
      if (event?.isArchived == true || todo?.isArchived == true) continue;
      final recurring = _recurringSchedules.contains(rule.scheduleType);
      if (!recurring &&
          ((todo?.isCompleted == true) || (event?.isCompleted == true))) {
        continue;
      }

      var effectiveRule = rule;
      if (!recurring && !rule.isCustomReminder) {
        final sourceTime = _automaticSourceTime(rule, todo, event);
        if (sourceTime == null) continue;
        effectiveRule = rule.copyWith(anchorTime: sourceTime);
      }
      if (effectiveRule.anchorTime == null) continue;

      final advances = ReminderTimingPolicy.advancesFor(effectiveRule);
      final emitted = <String>{};
      for (final advance in advances) {
        final occurrences = RecurrenceService.occurrencesBetween(
          effectiveRule,
          start.add(Duration(minutes: advance)),
          _inclusiveEnd(end).add(Duration(minutes: advance)),
          includeCompleted: false,
        );
        for (final occurrence in occurrences) {
          final trigger = occurrence.scheduledTime.subtract(
            Duration(minutes: advance),
          );
          if (!_inHalfOpen(trigger, start, end)) continue;
          // A completed recurring todo suppresses already-past occurrences,
          // matching runtime notification behavior while retaining future
          // planned reminders.
          if (todo?.isCompleted == true && !trigger.isAfter(DateTime.now())) {
            continue;
          }
          final key = '${rule.id}:${trigger.toIso8601String()}';
          if (!emitted.add(key)) continue;
          final override = occurrence.override;
          records.add(
            _AgendaRecord(
              sourceType: 'reminder',
              sourceId: rule.id,
              occurrenceTime: trigger,
              title: _reminderTitle(rule, todo, event, override),
              location: _reminderLocation(event, override),
              matchedField: 'triggerTime',
              matchedFields: const ['triggerTime'],
              status: 'active',
              identityKey: 'reminder:$key',
              reminderOccurrenceTime: occurrence.scheduledTime,
              advanceMinutes: advance,
              targetType: rule.targetType,
              targetId: rule.targetId,
              isCompleted: _reminderIsCompleted(
                todo: todo,
                event: event,
                occurrenceTime: occurrence.scheduledTime,
                override: override,
                recurring: recurring,
              ),
              completedAt: _reminderCompletedAt(
                todo: todo,
                event: event,
                occurrenceTime: occurrence.scheduledTime,
                override: override,
                recurring: recurring,
              ),
              completionScope: recurring ? 'occurrence' : 'item',
              scopeDate: _dateString(occurrence.scheduledTime),
            ),
          );
        }
      }
    }
  }

  static DateTime? _automaticSourceTime(
    ReminderRule rule,
    TodoTask? todo,
    DiaryEntry? event,
  ) {
    if (event != null) return event.eventTime;
    if (todo == null) return rule.anchorTime;
    if (rule.note == '开放提醒') return todo.opensAt;
    if (rule.note == '事项提醒') return todo.scheduledAt;
    return todo.deadline ?? rule.anchorTime;
  }

  static DateTime? _todoDate(TodoTask todo, String field) {
    return switch (field) {
      'deadline' => todo.deadline,
      'opensAt' => todo.opensAt,
      'scheduledAt' => todo.scheduledAt,
      'attentionDate' => todo.attentionDate,
      _ => null,
    };
  }

  static _AgendaRecord _eventRecord(
    DiaryEntry event, {
    required DateTime eventTime,
    RecurrenceOverride? override,
    String? status,
    bool? isCompleted,
    DateTime? completedAt,
    String completionScope = 'item',
    String? scopeDate,
    bool requiresOccurrenceQuery = false,
  }) {
    final effectiveDuration = override?.clearDurationMinutes == true
        ? null
        : override?.newDurationMinutes ?? event.durationMinutes;
    return _AgendaRecord(
      sourceType: 'event',
      sourceId: event.id,
      occurrenceTime: eventTime,
      title: override?.newContent?.trim().isNotEmpty == true
          ? override!.newContent!.trim()
          : _eventTitle(event),
      summary: _boundedSummary(event.aiSummary),
      location: override?.clearLocation == true
          ? null
          : override?.newLocation ?? event.location,
      matchedField: 'eventTime',
      matchedFields: const ['eventTime'],
      status:
          status ??
          ((isCompleted ?? event.isCompleted) ? 'completed' : 'active'),
      identityKey: 'event:${event.id}:${eventTime.toIso8601String()}',
      endTime: effectiveDuration == null
          ? null
          : eventTime.add(Duration(minutes: effectiveDuration)),
      isCompleted: isCompleted ?? event.isCompleted,
      completedAt: completedAt,
      completionScope: completionScope,
      scopeDate: scopeDate,
      requiresOccurrenceQuery: requiresOccurrenceQuery,
    );
  }

  static bool? _reminderIsCompleted({
    required TodoTask? todo,
    required DiaryEntry? event,
    required DateTime occurrenceTime,
    required RecurrenceOverride? override,
    required bool recurring,
  }) {
    if (event != null) return recurring && override?.isCompleted == true;
    if (todo != null) {
      return _todoCompletion(
        todo,
        occurrenceTime,
        recurring: recurring,
      ).isCompleted;
    }
    return false;
  }

  static DateTime? _reminderCompletedAt({
    required TodoTask? todo,
    required DiaryEntry? event,
    required DateTime occurrenceTime,
    required RecurrenceOverride? override,
    required bool recurring,
  }) {
    if (event != null) {
      return recurring && override?.isCompleted == true
          ? override?.completedAt
          : null;
    }
    if (todo == null) return null;
    return _todoCompletion(
      todo,
      occurrenceTime,
      recurring: recurring,
    ).completedAt;
  }

  static String _reminderTitle(
    ReminderRule rule,
    TodoTask? todo,
    DiaryEntry? event,
    RecurrenceOverride? override,
  ) {
    if (event != null) {
      if (override?.newContent?.trim().isNotEmpty == true) {
        return override!.newContent!.trim();
      }
      return _eventTitle(event);
    }
    if (todo != null) return todo.title;
    return rule.title;
  }

  static String? _reminderLocation(
    DiaryEntry? event,
    RecurrenceOverride? override,
  ) {
    if (event == null) return null;
    if (override?.clearLocation == true) return null;
    return override?.newLocation ?? event.location;
  }

  static String _eventTitle(DiaryEntry event) {
    final content = event.content.trim();
    if (content.isEmpty) return '未命名日程';
    final firstLine = content.split(RegExp(r'[\r\n]')).first.trim();
    return firstLine.length <= 200
        ? firstLine
        : '${firstLine.substring(0, 200)}…';
  }

  static String? _boundedSummary(String? summary) {
    final value = summary?.trim();
    if (value == null || value.isEmpty) return null;
    return value.length <= 240 ? value : '${value.substring(0, 240)}…';
  }

  static String _todoStatus(TodoTask todo, {bool? isCompleted}) {
    if (isCompleted ?? todo.isCompleted) return 'completed';
    if (todo.isArchived) return 'archived';
    return switch (todo.lifecycleAt(DateTime.now())) {
      TodoLifecycle.upcoming => 'upcoming',
      TodoLifecycle.overdue => 'overdue',
      _ => 'active',
    };
  }

  static bool _inHalfOpen(DateTime value, DateTime start, DateTime end) {
    return !value.isBefore(start) && value.isBefore(end);
  }

  static bool _eventIntersectsRange(
    DateTime eventStart,
    int? durationMinutes,
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    final eventEnd = durationMinutes == null
        ? eventStart
        : eventStart.add(Duration(minutes: durationMinutes));
    // A punctual event is matched by its start. A duration event is matched
    // by the half-open intersection of its occupied interval and the query.
    if (durationMinutes == null) {
      return _inHalfOpen(eventStart, rangeStart, rangeEnd);
    }
    return eventStart.isBefore(rangeEnd) && eventEnd.isAfter(rangeStart);
  }

  static DateTime _inclusiveEnd(DateTime end) =>
      end.subtract(const Duration(microseconds: 1));

  static int _compareRecords(_AgendaRecord left, _AgendaRecord right) {
    final time = left.occurrenceTime.compareTo(right.occurrenceTime);
    if (time != 0) return time;
    final source = left.sourceType.compareTo(right.sourceType);
    if (source != 0) return source;
    final id = left.sourceId.compareTo(right.sourceId);
    if (id != 0) return id;
    return left.matchedField.compareTo(right.matchedField);
  }
}

class _TodoDateMatch {
  final DateTime time;
  final List<String> fields = <String>[];

  _TodoDateMatch({required this.time});
}

class _Completion {
  final bool? isCompleted;
  final DateTime? completedAt;

  const _Completion({required this.isCompleted, required this.completedAt});
}

class _AgendaRecord {
  final String sourceType;
  final String sourceId;
  final DateTime occurrenceTime;
  final DateTime? endTime;
  final String title;
  final String? summary;
  final String? location;
  final String matchedField;
  final List<String> matchedFields;
  final String status;
  final String identityKey;
  final DateTime? reminderOccurrenceTime;
  final int? advanceMinutes;
  final String? targetType;
  final String? targetId;
  final bool? isCompleted;
  final DateTime? completedAt;
  final String completionScope;
  final String? scopeDate;
  final bool requiresOccurrenceQuery;

  const _AgendaRecord({
    required this.sourceType,
    required this.sourceId,
    required this.occurrenceTime,
    required this.title,
    this.summary,
    required this.location,
    required this.matchedField,
    required this.matchedFields,
    required this.status,
    required this.identityKey,
    this.endTime,
    this.reminderOccurrenceTime,
    this.advanceMinutes,
    this.targetType,
    this.targetId,
    required this.isCompleted,
    this.completedAt,
    this.completionScope = 'item',
    this.scopeDate,
    this.requiresOccurrenceQuery = false,
  });

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'source': {'type': sourceType, 'id': sourceId},
      'sourceType': sourceType,
      'sourceId': sourceId,
      'occurrenceTime': occurrenceTime.toIso8601String(),
      'occurrenceDate': _dateString(occurrenceTime),
      'title': title,
      if (summary != null) 'summary': summary,
      'location': location,
      'matchedField': matchedField,
      'matchedFields': matchedFields,
      'status': status,
      'isCompleted': isCompleted,
      'completedAt': completedAt?.toIso8601String(),
      'completionScope': completionScope,
    };
    if (scopeDate != null) map['scopeDate'] = scopeDate;
    if (requiresOccurrenceQuery) map['requiresOccurrenceQuery'] = true;
    if (endTime != null) map['endTime'] = endTime!.toIso8601String();
    if (reminderOccurrenceTime != null) {
      map['reminderOccurrenceTime'] = reminderOccurrenceTime!.toIso8601String();
    }
    if (advanceMinutes != null) map['advanceMinutes'] = advanceMinutes;
    if (advanceMinutes != null) {
      map['triggerTime'] = occurrenceTime.toIso8601String();
    }
    if (targetType != null) map['targetType'] = targetType;
    if (targetId != null) map['targetId'] = targetId;
    return map;
  }
}

class _NextClassRecord {
  final String identityKey;
  final String sourceId;
  final DateTime scheduledTime;
  final DateTime originalTime;
  final String title;
  final String? location;
  final DateTime? endTime;
  final String? courseCode;
  final String? classType;
  final String? recurrenceRuleId;
  final String completionScope;

  const _NextClassRecord({
    required this.identityKey,
    required this.sourceId,
    required this.scheduledTime,
    required this.originalTime,
    required this.title,
    required this.location,
    required this.endTime,
    required this.courseCode,
    required this.classType,
    required this.recurrenceRuleId,
    required this.completionScope,
  });

  Map<String, dynamic> toJson() => {
    'source': {'type': 'event', 'id': sourceId},
    'sourceType': 'event',
    'sourceId': sourceId,
    'occurrenceTime': scheduledTime.toIso8601String(),
    'originalOccurrenceTime': originalTime.toIso8601String(),
    'occurrenceDate': _dateString(scheduledTime),
    'title': title,
    'location': location,
    'status': 'active',
    if (endTime != null) 'endTime': endTime!.toIso8601String(),
    if (courseCode != null) 'courseCode': courseCode,
    if (classType != null) 'classType': classType,
    if (recurrenceRuleId != null) 'recurrenceRuleId': recurrenceRuleId,
    'isCompleted': false,
    'completedAt': null,
    'completionScope': completionScope,
    'scopeDate': _dateString(scheduledTime),
  };
}

class _CourseIdentity {
  final String? courseCode;
  final String? classType;

  const _CourseIdentity({this.courseCode, this.classType});
}

String _dateString(DateTime value) {
  final local = value.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}
