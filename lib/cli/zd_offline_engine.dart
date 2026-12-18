import 'dart:convert';
import 'dart:io';

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

import '../models/change_record.dart';
import '../models/diary_entry.dart';
import '../models/notebook_entry.dart';
import '../models/reminder_rule.dart';
import '../models/todo_task.dart';
import '../services/change_log_service.dart';
import '../services/course_update_service.dart';
import 'zd_spec.dart';

class ZdOfflineEngine {
  static const String diaryBoxName = 'diary_box_v2';
  static const String todoBoxName = 'todo_box_v2';
  static const String settingsBoxName = 'settings_box';
  static const String noteBoxName = 'note_box_v2';
  static const String reminderRuleBoxName = 'reminder_rule_box_v2';

  static const _recurringSchedules = {
    'daily',
    'weekly',
    'every_n_days',
    'monthly',
  };
  static const _uuid = Uuid();

  final String dataDir;

  late final Box _settingsBox;
  late final Box _diaryBox;
  late final Box _todoBox;
  late final Box _noteBox;
  late final Box _reminderBox;
  bool _opened = false;

  ZdOfflineEngine(this.dataDir);

  Future<void> open() async {
    if (_opened) return;
    final dir = Directory(dataDir).absolute;
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    Hive.init(dir.path);
    _settingsBox = await Hive.openBox(settingsBoxName);
    _diaryBox = await Hive.openBox(diaryBoxName);
    _todoBox = await Hive.openBox(todoBoxName);
    _noteBox = await Hive.openBox(noteBoxName);
    _reminderBox = await Hive.openBox(reminderRuleBoxName);
    _opened = true;
  }

  Future<void> close() async {
    if (!_opened) return;
    _opened = false;
    for (final box in [
      _settingsBox,
      _diaryBox,
      _todoBox,
      _noteBox,
      _reminderBox,
    ]) {
      if (box.isOpen) {
        await box.flush();
      }
    }
    await Hive.close();
  }

  Future<void> _flushAll() async {
    for (final box in [
      _settingsBox,
      _diaryBox,
      _todoBox,
      _noteBox,
      _reminderBox,
    ]) {
      await box.flush();
    }
  }

  List<TodoTask> _readTodos() {
    final result = <TodoTask>[];
    for (final value in _todoBox.values) {
      if (value is Map) {
        final todo = TodoTask.fromJson(value);
        if (todo.title.trim().isNotEmpty) result.add(todo);
      }
    }
    return result;
  }

  List<DiaryEntry> _readDiaries() {
    final result = <DiaryEntry>[];
    for (final value in _diaryBox.values) {
      if (value is Map) result.add(DiaryEntry.fromJson(value));
    }
    return result;
  }

  List<NotebookEntry> _readNotes() {
    final result = <NotebookEntry>[];
    for (final value in _noteBox.values) {
      if (value is Map) result.add(NotebookEntry.fromJson(value));
    }
    return result;
  }

  List<ReminderRule> _readReminders() {
    final result = <ReminderRule>[];
    for (final value in _reminderBox.values) {
      if (value is Map) {
        final rule = ReminderRule.fromJson(value);
        if (rule.title.trim().isNotEmpty) result.add(rule);
      }
    }
    return result;
  }

  Map<String, dynamic> listItems({
    String? type,
    String? status,
    String? course,
    String? query,
    bool includeArchived = false,
    int limit = 50,
  }) {
    final needle = query?.trim().toLowerCase();
    final courseFilter = course?.trim().toUpperCase();
    if (type == 'reminder') {
      final items = <Map<String, dynamic>>[];
      for (final rule in _readReminders()) {
        if (rule.status == 'disabled') continue;
        if (!includeArchived && status != 'archived' && rule.status == 'archived') {
          continue;
        }
        if (status != null && rule.status != status) continue;
        if (needle != null &&
            needle.isNotEmpty &&
            !rule.title.toLowerCase().contains(needle)) {
          continue;
        }
        items.add(_reminderMap(rule));
      }
      items.sort(
        (a, b) => (a['anchorTime'] ?? a['createdAt'] ?? '').toString().compareTo(
          (b['anchorTime'] ?? b['createdAt'] ?? '').toString(),
        ),
      );
      final page = items.take(limit).toList();
      return {'ok': true, 'data': {'items': page, 'total': items.length}};
    }

    final items = <Map<String, dynamic>>[];
    final rules = _readReminders();
    final now = DateTime.now();

    if (type == null || type == 'todo') {
      for (final todo in _readTodos()) {
        if (courseFilter != null && courseFilter.isNotEmpty) {
          if (todo.courseCode.toUpperCase() != courseFilter &&
              todo.category.toUpperCase() != courseFilter) {
            continue;
          }
        }
        final item = _todoMap(todo, rules, now);
        if (_matchesItem(item, type, needle, status, includeArchived)) {
          items.add(item);
        }
      }
    }
    if (type == null || type == 'event') {
      for (final event in _readDiaries().where((e) => e.category == 'event')) {
        if (courseFilter != null && courseFilter.isNotEmpty) continue;
        final item = _eventMap(event, rules);
        if (_matchesItem(item, type, needle, status, includeArchived)) {
          items.add(item);
        }
      }
    }
    if (type == null || type == 'note') {
      for (final note in _readNotes()) {
        if (courseFilter != null && courseFilter.isNotEmpty) continue;
        final item = _noteMap(note);
        if (_matchesItem(item, type, needle, status, includeArchived)) {
          items.add(item);
        }
      }
      for (final note in _readDiaries().where((e) => e.category == 'note')) {
        if (courseFilter != null && courseFilter.isNotEmpty) continue;
        final item = _diaryNoteMap(note);
        if (_matchesItem(item, type, needle, status, includeArchived)) {
          items.add(item);
        }
      }
    }
    items.sort(
      (a, b) => (b['updatedAt'] ?? b['createdAt'] ?? '').toString().compareTo(
        (a['updatedAt'] ?? a['createdAt'] ?? '').toString(),
      ),
    );
    final page = items.take(limit).toList();
    return {'ok': true, 'data': {'items': page, 'total': items.length}};
  }

  Map<String, dynamic> getItem(String type, String id) {
    if (type == 'reminder') {
      final raw = _reminderBox.get(id);
      if (raw is! Map) {
        return {'ok': false, 'error': '找不到 reminder：$id'};
      }
      return {'ok': true, 'data': _reminderMap(ReminderRule.fromJson(raw))};
    }
    final snapshot = _captureItem(type, id);
    if (snapshot == null) {
      return {'ok': false, 'error': '找不到$type 条目：$id'};
    }
    final data = _publicItemFromSnapshot(type, snapshot);
    if (type == 'todo' || type == 'event') {
      data['reminders'] = _relatedReminders(type, id).map(_reminderMap).toList();
    }
    return {'ok': true, 'data': data};
  }

  Map<String, dynamic> diff(ZdBatchSpec spec) {
    if (spec.mode == ZdBatchMode.courseUpdate) {
      try {
        final updates = CourseUpdateService.preview(
          jsonEncode({'updates': spec.updates}),
          _readTodos(),
        );
        return {
          'ok': true,
          'mode': spec.mode.wireName,
          'summary': {
            'totalUpdates': spec.updates.length,
            'changedCount': updates.length,
            'unchangedCount': spec.updates.length - updates.length,
          },
          'changes': [
            for (final u in updates)
              {
                'type': 'todo',
                'id': u.before.id,
                'title': u.before.title,
                'differences': u.differences,
                'fields': ChangeLogService.safeJson(u.fields),
              },
          ],
          'errors': const <String>[],
        };
      } on FormatException catch (error) {
        return {
          'ok': false,
          'mode': spec.mode.wireName,
          'error': error.message,
          'errors': [error.message],
        };
      }
    }

    final changes = <Map<String, dynamic>>[];
    final errors = <String>[];
    for (var i = 0; i < spec.operations.length; i++) {
      final op = spec.operations[i];
      try {
        changes.add(_previewOperation(op));
      } on FormatException catch (error) {
        errors.add('第 ${i + 1} 条 (${op.action})：${error.message}');
      }
    }
    if (errors.isNotEmpty) {
      return {
        'ok': false,
        'mode': spec.mode.wireName,
        'summary': {
          'totalOperations': spec.operations.length,
          'validCount': changes.length,
          'errorCount': errors.length,
        },
        'changes': changes,
        'errors': errors,
        'error': errors.first,
      };
    }
    return {
      'ok': true,
      'mode': spec.mode.wireName,
      'summary': {
        'totalOperations': spec.operations.length,
        'changedCount': changes.length,
      },
      'changes': changes,
      'errors': const <String>[],
    };
  }

  Future<Map<String, dynamic>> apply(
    ZdBatchSpec spec, {
    bool backup = true,
  }) async {
    final preview = diff(spec);
    if (preview['ok'] != true) return preview;

    String? backupPath;
    if (backup) {
      final backupFile = await _writeBackup();
      backupPath = backupFile.path;
    }

    if (spec.mode == ZdBatchMode.courseUpdate) {
      final updates = CourseUpdateService.preview(
        jsonEncode({'updates': spec.updates}),
        _readTodos(),
      );
      if (updates.isEmpty) {
        return {
          'ok': true,
          'mode': spec.mode.wireName,
          'appliedCount': 0,
          'changeIds': const <String>[],
          'results': const <Map<String, dynamic>>[],
          'backupPath': ?backupPath,
          'summary': '没有需要更新的内容',
        };
      }
      final now = DateTime.now();
      final changeIds = <String>[];
      final results = <Map<String, dynamic>>[];
      for (final update in updates) {
        final raw = _todoBox.get(update.before.id);
        if (raw is! Map) {
          return {'ok': false, 'error': '待办不存在：${update.before.id}'};
        }
        final current = TodoTask.fromJson(raw);
        if (update.conflictsWith(current)) {
          return {'ok': false, 'error': '待办在更新前已被修改：${current.title}'};
        }
        final before = current.toJson();
        final relatedBefore = _relatedReminders('todo', current.id)
            .map((r) => r.toJson())
            .toList();
        final merged = update.merge(current, now);
        await _todoBox.put(merged.id, merged.toJson());
        await _syncTodoReminders(merged, wasCompleted: current.isCompleted);
        await _flushAll();
        final after = ChangeLogService.nullableMap(_todoBox.get(merged.id));
        final relatedAfter = _relatedReminders('todo', merged.id)
            .map((r) => r.toJson())
            .toList();
        final records = _buildRecords(
          resource: 'item',
          type: 'todo',
          id: merged.id,
          before: before,
          after: after,
          relatedBefore: relatedBefore,
          relatedAfter: relatedAfter,
        );
        if (records.isNotEmpty) {
          final entry = await ChangeLogService.append(
            settingsBox: _settingsBox,
            source: ChangeSource.agentCli,
            operation: 'course_update',
            type: 'todo',
            id: merged.id,
            before: before,
            after: after,
            records: records,
            summary: '课程核对更新：${merged.title}',
          );
          changeIds.add(entry.changeId);
          results.add({
            'id': merged.id,
            'title': merged.title,
            'changeId': entry.changeId,
            'differences': update.differences,
          });
        }
      }
      return {
        'ok': true,
        'mode': spec.mode.wireName,
        'appliedCount': results.length,
        'changeIds': changeIds,
        'results': results,
        'backupPath': ?backupPath,
        'summary': '已应用 ${results.length} 项课程更新',
      };
    }

    final changeIds = <String>[];
    final results = <Map<String, dynamic>>[];
    for (final op in spec.operations) {
      final res = await _executeOp(op.action, op.args);
      if (res['ok'] != true) {
        return {
          'ok': false,
          'mode': spec.mode.wireName,
          'error': res['error']?.toString() ?? '操作失败',
          'appliedCount': results.length,
          'changeIds': changeIds,
          'results': results,
          'backupPath': ?backupPath,
        };
      }
      final cid = res['changeId']?.toString();
      if (cid != null) changeIds.add(cid);
      results.add({'action': op.action, ...res});
    }
    return {
      'ok': true,
      'mode': spec.mode.wireName,
      'appliedCount': results.length,
      'changeIds': changeIds,
      'results': results,
      'backupPath': ?backupPath,
      'summary': '已应用 ${results.length} 项操作',
    };
  }

  Map<String, dynamic> history({String? source, int limit = 20}) {
    final parsedSource = source == null || source == 'all'
        ? null
        : ChangeSource.fromWire(source);
    final entries = ChangeLogService.list(
      settingsBox: _settingsBox,
      source: parsedSource,
      limit: limit,
    );
    return {
      'ok': true,
      'data': [
        for (final entry in entries)
          {
            'changeId': entry.changeId,
            'source': entry.source.wireName,
            'sourceLabel': entry.source.label,
            'operation': entry.operation,
            'type': entry.type,
            'id': entry.id,
            'summary': entry.summary,
            'createdAt': entry.createdAt.toIso8601String(),
            'undone': entry.undone,
          },
      ],
    };
  }

  Future<Map<String, dynamic>> undo(String changeId) async {
    final entries = ChangeLogService.readAll(_settingsBox);
    final index = entries.indexWhere((e) => e.changeId == changeId);
    if (index == -1) {
      return {'ok': false, 'error': '找不到可撤销的改动：$changeId'};
    }
    final entry = entries[index];
    if (entry.undone) {
      return {'ok': false, 'error': '这项改动已经撤销'};
    }
    if (entry.records.isEmpty) {
      return {'ok': false, 'error': '改动记录不完整，无法安全撤销'};
    }

    for (final record in entry.records) {
      final current = _captureRecord(record);
      if (!ChangeLogService.sameJson(current, record.after)) {
        return {'ok': false, 'error': '撤销已停止：相关内容后来被修改了'};
      }
    }

    for (final record in entry.records) {
      await _restoreRecord(record);
    }
    await _flushAll();
    await ChangeLogService.markUndone(
      settingsBox: _settingsBox,
      changeId: changeId,
    );
    return {
      'ok': true,
      'changeId': changeId,
      'summary': '已撤销：${entry.summary}',
    };
  }

  Map<String, dynamic>? _captureRecord(ChangeRecordItem record) {
    final snapshot = record.after ?? record.before;
    final box = switch (record.type) {
      'todo' => _todoBox,
      'reminder' => _reminderBox,
      'note' when snapshot?.containsKey('folder') == true => _noteBox,
      _ => _diaryBox,
    };
    return ChangeLogService.nullableMap(box.get(record.id));
  }

  Future<void> _restoreRecord(ChangeRecordItem record) async {
    final before = record.before;
    if (record.resource == 'reminder') {
      if (before == null) {
        final raw = _reminderBox.get(record.id);
        if (raw is Map) {
          final current = ReminderRule.fromJson(raw);
          await _reminderBox.put(
            current.id,
            current.copyWith(status: 'archived').toJson(),
          );
        }
      } else {
        await _reminderBox.put(record.id, before);
      }
      return;
    }

    if (before == null) {
      if (record.type == 'todo') {
        final raw = _todoBox.get(record.id);
        if (raw is Map) {
          await _todoBox.put(
            record.id,
            TodoTask.fromJson(raw).copyWith(isArchived: true).toJson(),
          );
        }
      } else if (record.type == 'note' &&
          record.after?.containsKey('folder') == true) {
        final raw = _noteBox.get(record.id);
        if (raw is Map) {
          await _noteBox.put(
            record.id,
            NotebookEntry.fromJson(raw).copyWith(isArchived: true).toJson(),
          );
        }
      } else {
        final raw = _diaryBox.get(record.id);
        if (raw is Map) {
          await _diaryBox.put(
            record.id,
            DiaryEntry.fromJson(raw).copyWith(isArchived: true).toJson(),
          );
        }
      }
      return;
    }

    if (record.type == 'todo') {
      await _todoBox.put(record.id, before);
    } else if (record.type == 'note' && before.containsKey('folder')) {
      await _noteBox.put(record.id, before);
    } else {
      await _diaryBox.put(record.id, before);
    }
  }

  Future<File> _writeBackup() async {
    final backupDir = Directory(
      '$dataDir${Platform.pathSeparator}zendiary_backups${Platform.pathSeparator}before_cli',
    );
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }
    final now = DateTime.now();
    final stamp = now
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    final file = File(
      '${backupDir.path}${Platform.pathSeparator}zendiary_cli_backup_$stamp.json',
    );
    final payload = <String, dynamic>{
      'app': 'ZenDiary',
      'exportedAt': now.toIso8601String(),
      'boxes': {
        diaryBoxName: _jsonSafeBox(_diaryBox.toMap()),
        todoBoxName: _jsonSafeBox(_todoBox.toMap()),
        noteBoxName: _jsonSafeBox(_noteBox.toMap()),
        settingsBoxName: _sanitizeSettingsBox(_settingsBox.toMap()),
        reminderRuleBoxName: _jsonSafeBox(_reminderBox.toMap()),
      },
    };
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
      encoding: utf8,
      flush: true,
    );
    final files = await backupDir
        .list()
        .where((e) => e is File && e.path.endsWith('.json'))
        .cast<File>()
        .toList();
    files.sort((a, b) => b.path.compareTo(a.path));
    for (final old in files.skip(20)) {
      try {
        await old.delete();
      } catch (_) {}
    }
    return file;
  }

  static Map<String, dynamic> _sanitizeSettingsBox(Map<dynamic, dynamic> raw) {
    final safe = <String, dynamic>{};
    for (final entry in raw.entries) {
      final key = entry.key.toString();
      if (key == 'zendiary_auto_backup_attempt_day' ||
          key == 'zendiary_auto_backup_last_success_at' ||
          key == 'zendiary_auto_backup_last_error') {
        continue;
      }
      if (key == 'ai_settings' && entry.value is Map) {
        final ai = Map<String, dynamic>.from(
          ChangeLogService.stringMap(entry.value as Map),
        );
        final apiKey = ai['apiKey']?.toString() ?? '';
        ai.remove('apiKey');
        ai['apiKeyConfigured'] = apiKey.isNotEmpty;
        safe[key] = ai;
      } else {
        safe[key] = ChangeLogService.safeJson(entry.value);
      }
    }
    return safe;
  }

  static Map<String, dynamic> _jsonSafeBox(Map<dynamic, dynamic> raw) =>
      ChangeLogService.stringMap(raw);

  Future<Map<String, dynamic>> _executeOp(
    String action,
    Map<String, dynamic> args,
  ) async {
    try {
      switch (action) {
        case 'create_item':
          return await _opCreateItem(args);
        case 'update_item':
          return await _opUpdateItem(args);
        case 'archive_item':
          return await _opArchiveItem(args);
        case 'create_reminder':
          return await _opCreateReminder(args);
        case 'update_reminder':
          return await _opUpdateReminder(args);
        case 'archive_reminder':
          return await _opArchiveReminder(args);
        default:
          return {'ok': false, 'error': '不支持的操作：$action'};
      }
    } on FormatException catch (error) {
      return {'ok': false, 'error': error.message};
    }
  }

  Future<Map<String, dynamic>> _opCreateItem(Map<String, dynamic> args) async {
    _previewCreateItem(args);
    final type = args['type'].toString();
    late final String id;
    if (type == 'todo') {
      final todo = TodoTask(
        id: _uuid.v4(),
        title: _requiredString(args, 'title'),
        createdAt: DateTime.now(),
        priority: _optionalEnum(args, 'priority', const ['A', 'B', 'C']) ?? 'B',
        category: _optionalString(args, 'category') ?? 'general',
        subNotes: _stringList(args, 'subNotes') ?? const [],
        opensAt: _date(args, 'opensAt'),
        scheduledAt: _date(args, 'scheduledAt'),
        taskKind: _taskKind(args['taskKind']),
        attentionDate: _date(args, 'attentionDate'),
        attentionConfirmed: true,
        deadline: _date(args, 'deadline'),
        tags: _stringList(args, 'tags') ?? const [],
        isCompleted: _optionalBool(args, 'isCompleted') ?? false,
        isArchived: _optionalBool(args, 'isArchived') ?? false,
        context: _progressContext(args, const TaskContext()),
      );
      await _todoBox.put(todo.id, todo.toJson());
      await _syncTodoReminders(todo);
      id = todo.id;
    } else if (type == 'event') {
      final title =
          _optionalString(args, 'title') ?? _optionalString(args, 'content')!;
      final entry = DiaryEntry(
        id: _uuid.v4(),
        content: title,
        timestamp: DateTime.now(),
        category: 'event',
        eventTime: _date(args, 'eventTime'),
        durationMinutes: _optionalInt(
          args,
          'durationMinutes',
          min: 1,
          max: 1440,
        ),
        location: _optionalString(args, 'location'),
        tags: _stringList(args, 'tags') ?? const [],
        isCompleted: _optionalBool(args, 'isCompleted') ?? false,
        isArchived: _optionalBool(args, 'isArchived') ?? false,
      );
      await _diaryBox.put(entry.id, entry.toJson());
      id = entry.id;
    } else {
      final note = NotebookEntry(
        id: _uuid.v4(),
        title: _optionalString(args, 'title') ?? '',
        content: _optionalString(args, 'content') ?? '',
        tags: _stringList(args, 'tags') ?? const [],
        isArchived: _optionalBool(args, 'isArchived') ?? false,
      );
      await _noteBox.put(note.id, note.toJson());
      id = note.id;
    }
    await _flushAll();
    final after = _captureItem(type, id)!;
    final records = _buildRecords(
      resource: 'item',
      type: type,
      id: id,
      before: null,
      after: after,
      relatedBefore: const [],
      relatedAfter: _relatedReminders(type, id).map((r) => r.toJson()).toList(),
    );
    final entry = await ChangeLogService.append(
      settingsBox: _settingsBox,
      source: ChangeSource.agentCli,
      operation: 'create',
      type: type,
      id: id,
      before: null,
      after: after,
      records: records,
      summary: '创建$type：${_titleFromSnapshot(type, after)}',
    );
    return {
      'ok': true,
      'data': _publicItemFromSnapshot(type, after),
      'changeId': entry.changeId,
    };
  }

  Future<Map<String, dynamic>> _opUpdateItem(Map<String, dynamic> args) async {
    _previewUpdateItem(args);
    final type = args['type'].toString();
    final id = _requiredString(args, 'id');
    final before = _captureItem(type, id)!;
    final relatedBefore = _relatedReminders(
      type,
      id,
    ).map((r) => r.toJson()).toList();
    if (type == 'todo') {
      final old = TodoTask.fromJson(before);
      final updated = _buildUpdatedTodo(old, args);
      await _todoBox.put(updated.id, updated.toJson());
      await _syncTodoReminders(updated, wasCompleted: old.isCompleted);
    } else if (type == 'event') {
      final old = DiaryEntry.fromJson(before);
      final updated = _buildUpdatedEvent(old, args);
      await _diaryBox.put(updated.id, updated.toJson());
      if (args.containsKey('eventTime')) {
        for (final rule in _relatedReminders('event', id)) {
          if (rule.scheduleType == 'once' && rule.note != '自定义提醒') {
            final next = updated.eventTime == null
                ? rule.copyWith(clearAnchorTime: true)
                : rule.copyWith(anchorTime: updated.eventTime);
            await _reminderBox.put(next.id, next.toJson());
          }
        }
      }
    } else {
      final rawNotebook = _noteBox.get(id);
      if (rawNotebook is Map) {
        final old = NotebookEntry.fromJson(rawNotebook);
        final updated = old.copyWith(
          title: _stringOrOld(args, 'title', old.title) ?? '',
          content: _stringOrOld(args, 'content', old.content) ?? '',
          tags: _listOrOld(args, 'tags', old.tags),
          isArchived: _boolOrOld(args, 'isArchived', old.isArchived),
        );
        await _noteBox.put(updated.id, updated.toJson());
      } else {
        final old = DiaryEntry.fromJson(before);
        final title = _stringOrOld(args, 'title', old.content) ?? '';
        final updated = old.copyWith(
          content: _stringOrOld(args, 'content', title) ?? '',
          tags: _listOrOld(args, 'tags', old.tags),
          isArchived: _boolOrOld(args, 'isArchived', old.isArchived),
        );
        await _diaryBox.put(updated.id, updated.toJson());
      }
    }
    await _flushAll();
    final after = _captureItem(type, id)!;
    final relatedAfter = _relatedReminders(
      type,
      id,
    ).map((r) => r.toJson()).toList();
    final records = _buildRecords(
      resource: 'item',
      type: type,
      id: id,
      before: before,
      after: after,
      relatedBefore: relatedBefore,
      relatedAfter: relatedAfter,
    );
    if (records.isEmpty) {
      return {'ok': true, 'data': _publicItemFromSnapshot(type, after)};
    }
    final entry = await ChangeLogService.append(
      settingsBox: _settingsBox,
      source: ChangeSource.agentCli,
      operation: 'update',
      type: type,
      id: id,
      before: before,
      after: after,
      records: records,
      summary: '修改$type：${_titleFromSnapshot(type, after)}',
    );
    return {
      'ok': true,
      'data': _publicItemFromSnapshot(type, after),
      'changeId': entry.changeId,
    };
  }

  Future<Map<String, dynamic>> _opArchiveItem(Map<String, dynamic> args) async {
    _previewArchiveItem(args);
    final type = args['type'].toString();
    final id = _requiredString(args, 'id');
    final archived = _optionalBool(args, 'archived') ?? true;
    final before = _captureItem(type, id)!;
    final relatedBefore = _relatedReminders(
      type,
      id,
    ).map((r) => r.toJson()).toList();
    if (type == 'todo') {
      final old = TodoTask.fromJson(before);
      final updated = old.copyWith(isArchived: archived);
      await _todoBox.put(updated.id, updated.toJson());
      await _syncTodoReminders(updated, wasCompleted: old.isCompleted);
    } else if (type == 'event') {
      final old = DiaryEntry.fromJson(before);
      await _diaryBox.put(id, old.copyWith(isArchived: archived).toJson());
    } else if (_noteBox.get(id) is Map) {
      final old = NotebookEntry.fromJson(_noteBox.get(id) as Map);
      await _noteBox.put(id, old.copyWith(isArchived: archived).toJson());
    } else {
      final old = DiaryEntry.fromJson(before);
      await _diaryBox.put(id, old.copyWith(isArchived: archived).toJson());
    }
    await _flushAll();
    final after = _captureItem(type, id)!;
    final relatedAfter = _relatedReminders(
      type,
      id,
    ).map((r) => r.toJson()).toList();
    final records = _buildRecords(
      resource: 'item',
      type: type,
      id: id,
      before: before,
      after: after,
      relatedBefore: relatedBefore,
      relatedAfter: relatedAfter,
    );
    if (records.isEmpty) {
      return {'ok': true, 'data': _publicItemFromSnapshot(type, after)};
    }
    final entry = await ChangeLogService.append(
      settingsBox: _settingsBox,
      source: ChangeSource.agentCli,
      operation: archived ? 'archive' : 'restore',
      type: type,
      id: id,
      before: before,
      after: after,
      records: records,
      summary: archived
          ? '归档$type：${_titleFromSnapshot(type, after)}'
          : '恢复$type：${_titleFromSnapshot(type, after)}',
    );
    return {
      'ok': true,
      'data': _publicItemFromSnapshot(type, after),
      'changeId': entry.changeId,
    };
  }

  Future<Map<String, dynamic>> _opCreateReminder(
    Map<String, dynamic> args,
  ) async {
    _previewCreateReminder(args);
    final targetType = args['targetType'].toString();
    final targetId = _optionalString(args, 'targetId');
    final rule = ReminderRule(
      title: _requiredString(args, 'title'),
      targetType: targetType,
      targetId: targetType == 'standalone' ? null : targetId,
      anchorTime: _date(args, 'anchorTime'),
      advanceMinutes: _advanceList(args, 'advanceMinutes') ?? const [0],
      scheduleType:
          _optionalEnum(args, 'scheduleType', const [
            'once',
            'daily',
            'weekly',
            'monthly',
            'every_n_days',
          ]) ??
          'once',
      scheduleInterval:
          _optionalInt(args, 'scheduleInterval', min: 1, max: 365) ?? 1,
      byDay: _dayList(args, 'byDay'),
      byMonthDay: _monthDayList(args, 'byMonthDay'),
      endDate: _date(args, 'endDate'),
      status:
          _optionalEnum(args, 'status', const [
            'active',
            'paused',
            'archived',
          ]) ??
          'active',
      disturbanceLevel:
          _optionalEnum(args, 'disturbanceLevel', const ['normal', 'silent']) ??
          'normal',
      note: '自定义提醒',
    );
    await _reminderBox.put(rule.id, rule.toJson());
    await _flushAll();
    final after = ChangeLogService.nullableMap(_reminderBox.get(rule.id))!;
    final entry = await ChangeLogService.append(
      settingsBox: _settingsBox,
      source: ChangeSource.agentCli,
      operation: 'create',
      type: 'reminder',
      id: rule.id,
      before: null,
      after: after,
      records: _buildRecords(
        resource: 'reminder',
        type: 'reminder',
        id: rule.id,
        before: null,
        after: after,
      ),
      summary: '创建提醒：${rule.title}',
    );
    return {
      'ok': true,
      'data': _reminderMap(ReminderRule.fromJson(after)),
      'changeId': entry.changeId,
    };
  }

  Future<Map<String, dynamic>> _opUpdateReminder(
    Map<String, dynamic> args,
  ) async {
    _previewUpdateReminder(args);
    final id = _requiredString(args, 'id');
    final old = ReminderRule.fromJson(_reminderBox.get(id) as Map);
    final before = old.toJson();
    final updated = _buildUpdatedReminder(old, args);
    await _reminderBox.put(updated.id, updated.toJson());
    await _flushAll();
    final after = ChangeLogService.nullableMap(_reminderBox.get(id))!;
    final records = _buildRecords(
      resource: 'reminder',
      type: 'reminder',
      id: id,
      before: before,
      after: after,
    );
    if (records.isEmpty) {
      return {'ok': true, 'data': _reminderMap(updated)};
    }
    final entry = await ChangeLogService.append(
      settingsBox: _settingsBox,
      source: ChangeSource.agentCli,
      operation: 'update',
      type: 'reminder',
      id: id,
      before: before,
      after: after,
      records: records,
      summary: '修改提醒：${updated.title}',
    );
    return {
      'ok': true,
      'data': _reminderMap(ReminderRule.fromJson(after)),
      'changeId': entry.changeId,
    };
  }

  Future<Map<String, dynamic>> _opArchiveReminder(
    Map<String, dynamic> args,
  ) async {
    _previewArchiveReminder(args);
    final id = _requiredString(args, 'id');
    final archived = _optionalBool(args, 'archived') ?? true;
    final old = ReminderRule.fromJson(_reminderBox.get(id) as Map);
    final before = old.toJson();
    final updated = old.copyWith(status: archived ? 'archived' : 'active');
    await _reminderBox.put(id, updated.toJson());
    await _flushAll();
    final after = ChangeLogService.nullableMap(_reminderBox.get(id))!;
    final records = _buildRecords(
      resource: 'reminder',
      type: 'reminder',
      id: id,
      before: before,
      after: after,
    );
    if (records.isEmpty) {
      return {'ok': true, 'data': _reminderMap(updated)};
    }
    final entry = await ChangeLogService.append(
      settingsBox: _settingsBox,
      source: ChangeSource.agentCli,
      operation: archived ? 'archive' : 'restore',
      type: 'reminder',
      id: id,
      before: before,
      after: after,
      records: records,
      summary: archived ? '归档提醒：${old.title}' : '恢复提醒：${old.title}',
    );
    return {
      'ok': true,
      'data': _reminderMap(ReminderRule.fromJson(after)),
      'changeId': entry.changeId,
    };
  }

  Future<void> _syncTodoReminders(
    TodoTask todo, {
    bool wasCompleted = false,
  }) async {
    final related = _relatedReminders('todo', todo.id);
    ReminderRule? findByRole(String role) {
      for (final rule in related) {
        if (role == 'opening' &&
            !rule.isCustomReminder &&
            rule.note == '开放提醒') {
          return rule;
        }
        if (role == 'execution' &&
            !rule.isCustomReminder &&
            rule.note == '事项提醒') {
          return rule;
        }
        if (role == 'deadline' &&
            !rule.isCustomReminder &&
            rule.note != '开放提醒' &&
            rule.note != '事项提醒' &&
            !_recurringSchedules.contains(rule.scheduleType)) {
          return rule;
        }
      }
      return null;
    }

    final existingOpening = findByRole('opening');
    if (todo.opensAt == null) {
      if (existingOpening != null) {
        await _reminderBox.put(
          existingOpening.id,
          existingOpening.copyWith(status: 'archived').toJson(),
        );
      }
    } else if (existingOpening != null) {
      final next = existingOpening.copyWith(
        title: todo.title,
        category: todo.category,
        anchorTime: todo.opensAt,
        status: existingOpening.status == 'archived' &&
                !existingOpening.archivedByCompletion
            ? 'active'
            : existingOpening.status,
      );
      await _reminderBox.put(next.id, next.toJson());
    } else {
      final opening = ReminderRule(
        id: 'todo-opening-${todo.id}',
        title: todo.title,
        targetType: 'todo',
        targetId: todo.id,
        category: todo.category,
        scheduleType: 'once',
        anchorTime: todo.opensAt,
        advanceMinutes: const [0],
        status: 'active',
        note: '开放提醒',
      );
      await _reminderBox.put(opening.id, opening.toJson());
    }

    final existingDeadline = findByRole('deadline');
    if (todo.deadline == null) {
      if (existingDeadline != null) {
        await _reminderBox.put(
          existingDeadline.id,
          existingDeadline.copyWith(status: 'archived').toJson(),
        );
      }
    } else if (existingDeadline != null) {
      final next = existingDeadline.copyWith(
        title: todo.title,
        category: todo.category,
        anchorTime: todo.deadline,
        status: existingDeadline.status == 'archived' &&
                !existingDeadline.archivedByCompletion
            ? 'active'
            : existingDeadline.status,
      );
      await _reminderBox.put(next.id, next.toJson());
    } else {
      final execution = findByRole('execution');
      final defaultId = 'todo-deadline-${todo.id}';
      final deadlineId =
          execution?.id == defaultId ? '$defaultId-due' : defaultId;
      final deadlineRule = ReminderRule(
        id: deadlineId,
        title: todo.title,
        targetType: 'todo',
        targetId: todo.id,
        category: todo.category,
        scheduleType: 'once',
        anchorTime: todo.deadline,
        advanceMinutes: const [60],
        status: 'active',
        note: '作业截止前一小时提醒',
      );
      await _reminderBox.put(deadlineRule.id, deadlineRule.toJson());
    }

    final execution = findByRole('execution');
    if (execution != null) {
      if (todo.scheduledAt == null && execution.anchorTime != null) {
        await _reminderBox.put(
          execution.id,
          execution.copyWith(clearAnchorTime: true).toJson(),
        );
      } else if (todo.scheduledAt != null &&
          execution.anchorTime != todo.scheduledAt) {
        await _reminderBox.put(
          execution.id,
          execution
              .copyWith(
                title: todo.title,
                category: todo.category,
                anchorTime: todo.scheduledAt,
              )
              .toJson(),
        );
      }
    }

    if (todo.isCompleted || wasCompleted) {
      for (final rule in _relatedReminders('todo', todo.id)) {
        if (todo.isCompleted &&
            rule.isActive &&
            !_recurringSchedules.contains(rule.scheduleType)) {
          await _reminderBox.put(
            rule.id,
            rule.copyWith(status: 'archived', archivedByCompletion: true).toJson(),
          );
        } else if (!todo.isCompleted &&
            rule.status == 'archived' &&
            rule.archivedByCompletion) {
          await _reminderBox.put(
            rule.id,
            rule.copyWith(status: 'active', archivedByCompletion: false).toJson(),
          );
        }
      }
    }
  }

  Map<String, dynamic> _previewOperation(ZdOperationSpec op) {
    switch (op.action) {
      case 'create_item':
        return _previewCreateItem(op.args);
      case 'update_item':
        return _previewUpdateItem(op.args);
      case 'archive_item':
        return _previewArchiveItem(op.args);
      case 'create_reminder':
        return _previewCreateReminder(op.args);
      case 'update_reminder':
        return _previewUpdateReminder(op.args);
      case 'archive_reminder':
        return _previewArchiveReminder(op.args);
      default:
        throw FormatException('不支持的批量操作：${op.action}');
    }
  }

  Map<String, dynamic> _previewCreateItem(Map<String, dynamic> args) {
    _requireType(args, 'create_item');
    final type = _requiredEnum(args, 'type', const ['todo', 'event', 'note']);
    final allowed = switch (type) {
      'todo' => const {
        'type',
        'title',
        'category',
        'subNotes',
        'progress',
        'nextStep',
        'resources',
        'priority',
        'taskKind',
        'opensAt',
        'scheduledAt',
        'attentionDate',
        'deadline',
        'tags',
        'isCompleted',
        'isArchived',
      },
      'event' => const {
        'type',
        'title',
        'content',
        'eventTime',
        'durationMinutes',
        'location',
        'tags',
        'isCompleted',
        'isArchived',
      },
      _ => const {'type', 'title', 'content', 'tags', 'isArchived'},
    };
    _checkKeys(args, allowed);
    if (type == 'todo') {
      final title = _requiredString(args, 'title');
      final validation = TodoTask(
        id: 'preview',
        title: title,
        createdAt: DateTime.now(),
        taskKind: _taskKind(args['taskKind']),
        opensAt: _date(args, 'opensAt'),
        scheduledAt: _date(args, 'scheduledAt'),
        attentionDate: _date(args, 'attentionDate'),
        deadline: _date(args, 'deadline'),
      ).validationMessage;
      if (validation != null) throw FormatException(validation);
      return {'action': 'create_item', 'type': 'todo', 'title': title};
    }
    if (type == 'event') {
      final title =
          _optionalString(args, 'title') ?? _optionalString(args, 'content');
      if (title == null || title.trim().isEmpty) {
        throw const FormatException('event 需要非空 title');
      }
      if (_date(args, 'eventTime') == null) {
        throw const FormatException('event 需要 eventTime');
      }
      _optionalInt(args, 'durationMinutes', min: 1, max: 1440);
      return {'action': 'create_item', 'type': 'event', 'title': title};
    }
    final title = _optionalString(args, 'title') ?? '';
    final content = _optionalString(args, 'content') ?? '';
    if (title.trim().isEmpty && content.trim().isEmpty) {
      throw const FormatException('note 至少需要 title 或 content');
    }
    return {
      'action': 'create_item',
      'type': 'note',
      'title': title.isNotEmpty ? title : content,
    };
  }

  Map<String, dynamic> _previewUpdateItem(Map<String, dynamic> args) {
    _requireType(args, 'update_item');
    final type = _requiredEnum(args, 'type', const ['todo', 'event', 'note']);
    final id = _requiredString(args, 'id');
    final allowed = <String>{'type', 'id'};
    allowed.addAll(switch (type) {
      'todo' => const {
        'title',
        'category',
        'subNotes',
        'progress',
        'nextStep',
        'resources',
        'priority',
        'taskKind',
        'opensAt',
        'scheduledAt',
        'attentionDate',
        'deadline',
        'tags',
        'isCompleted',
        'isArchived',
      },
      'event' => const {
        'title',
        'content',
        'eventTime',
        'durationMinutes',
        'location',
        'tags',
        'isCompleted',
        'isArchived',
      },
      _ => const {'title', 'content', 'tags', 'isArchived'},
    });
    _checkKeys(args, allowed);
    final before = _captureItem(type, id);
    if (before == null) throw FormatException('找不到$type 条目：$id');
    late final Map<String, dynamic> after;
    if (type == 'todo') {
      after = _buildUpdatedTodo(TodoTask.fromJson(before), args).toJson();
    } else if (type == 'event') {
      after = _buildUpdatedEvent(DiaryEntry.fromJson(before), args).toJson();
    } else {
      final rawNotebook = _noteBox.get(id);
      if (rawNotebook is Map) {
        final old = NotebookEntry.fromJson(rawNotebook);
        final title = _stringOrOld(args, 'title', old.title) ?? '';
        final content = _stringOrOld(args, 'content', old.content) ?? '';
        if (title.trim().isEmpty && content.trim().isEmpty) {
          throw const FormatException('note 至少需要 title 或 content');
        }
        after = old
            .copyWith(
              title: title,
              content: content,
              tags: _listOrOld(args, 'tags', old.tags),
              isArchived: _boolOrOld(args, 'isArchived', old.isArchived),
            )
            .toJson();
      } else {
        final old = DiaryEntry.fromJson(before);
        final title = _stringOrOld(args, 'title', old.content) ?? '';
        after = old
            .copyWith(
              content: _stringOrOld(args, 'content', title) ?? '',
              tags: _listOrOld(args, 'tags', old.tags),
              isArchived: _boolOrOld(args, 'isArchived', old.isArchived),
            )
            .toJson();
      }
    }
    return {
      'action': 'update_item',
      'type': type,
      'id': id,
      'title': _titleFromSnapshot(type, after),
      'changedFields': _diffMaps(before, after),
    };
  }

  Map<String, dynamic> _previewArchiveItem(Map<String, dynamic> args) {
    _checkKeys(args, {'type', 'id', 'archived'});
    final type = _requiredEnum(args, 'type', const ['todo', 'event', 'note']);
    final id = _requiredString(args, 'id');
    final archived = _optionalBool(args, 'archived') ?? true;
    final before = _captureItem(type, id);
    if (before == null) throw FormatException('找不到$type 条目：$id');
    return {
      'action': 'archive_item',
      'type': type,
      'id': id,
      'title': _titleFromSnapshot(type, before),
      'archived': archived,
    };
  }

  Map<String, dynamic> _previewCreateReminder(Map<String, dynamic> args) {
    _checkKeys(args, {
      'title',
      'targetType',
      'targetId',
      'anchorTime',
      'advanceMinutes',
      'scheduleType',
      'scheduleInterval',
      'byDay',
      'byMonthDay',
      'endDate',
      'status',
      'disturbanceLevel',
    });
    final title = _requiredString(args, 'title');
    final targetType = _requiredEnum(args, 'targetType', const [
      'standalone',
      'todo',
      'event',
    ]);
    _validateReminderTarget(targetType, _optionalString(args, 'targetId'));
    final anchorTime = _date(args, 'anchorTime');
    if (anchorTime == null) throw const FormatException('提醒需要 anchorTime');
    final rule = ReminderRule(
      title: title,
      targetType: targetType,
      targetId: targetType == 'standalone' ? null : _optionalString(args, 'targetId'),
      anchorTime: anchorTime,
      advanceMinutes: _advanceList(args, 'advanceMinutes') ?? const [0],
      scheduleType:
          _optionalEnum(args, 'scheduleType', const [
            'once',
            'daily',
            'weekly',
            'monthly',
            'every_n_days',
          ]) ??
          'once',
      scheduleInterval:
          _optionalInt(args, 'scheduleInterval', min: 1, max: 365) ?? 1,
      byDay: _dayList(args, 'byDay'),
      byMonthDay: _monthDayList(args, 'byMonthDay'),
      endDate: _date(args, 'endDate'),
      status:
          _optionalEnum(args, 'status', const [
            'active',
            'paused',
            'archived',
          ]) ??
          'active',
      disturbanceLevel:
          _optionalEnum(args, 'disturbanceLevel', const ['normal', 'silent']) ??
          'normal',
      note: '自定义提醒',
    );
    _validateReminderShape(rule);
    return {'action': 'create_reminder', 'type': 'reminder', 'title': title};
  }

  Map<String, dynamic> _previewUpdateReminder(Map<String, dynamic> args) {
    _checkKeys(args, {
      'id',
      'title',
      'targetType',
      'targetId',
      'anchorTime',
      'advanceMinutes',
      'scheduleType',
      'scheduleInterval',
      'byDay',
      'byMonthDay',
      'endDate',
      'status',
      'disturbanceLevel',
    });
    final id = _requiredString(args, 'id');
    final raw = _reminderBox.get(id);
    if (raw is! Map) throw FormatException('找不到提醒：$id');
    final old = ReminderRule.fromJson(raw);
    final updated = _buildUpdatedReminder(old, args);
    return {
      'action': 'update_reminder',
      'type': 'reminder',
      'id': id,
      'title': updated.title,
      'changedFields': _diffMaps(old.toJson(), updated.toJson()),
    };
  }

  Map<String, dynamic> _previewArchiveReminder(Map<String, dynamic> args) {
    _checkKeys(args, {'id', 'archived'});
    final id = _requiredString(args, 'id');
    final raw = _reminderBox.get(id);
    if (raw is! Map) throw FormatException('找不到提醒：$id');
    final old = ReminderRule.fromJson(raw);
    return {
      'action': 'archive_reminder',
      'type': 'reminder',
      'id': id,
      'title': old.title,
      'archived': _optionalBool(args, 'archived') ?? true,
    };
  }

  TodoTask _buildUpdatedTodo(TodoTask old, Map<String, dynamic> args) {
    final taskKindWasProvided = args.containsKey('taskKind');
    final nextTaskKind = taskKindWasProvided && args['taskKind'] == null
        ? TaskKind.ordinary
        : _optionalTaskKind(args, 'taskKind', old.taskKind);
    final taskKindChanged = taskKindWasProvided && nextTaskKind != old.taskKind;
    final attentionDateWasProvided = args.containsKey('attentionDate');
    final parsedAttentionDate = _dateOrOld(
      args,
      'attentionDate',
      old.attentionDate,
    );
    final clearAttentionDateForKindChange =
        taskKindChanged && !attentionDateWasProvided;
    final nextAttentionDate =
        clearAttentionDateForKindChange ? null : parsedAttentionDate;
    final nextAttentionConfirmed = attentionDateWasProvided
        ? nextAttentionDate != null
        : taskKindChanged
        ? nextTaskKind != TaskKind.preparation
        : old.attentionConfirmed;
    final updated = old.copyWith(
      title: _optionalRequiredString(args, 'title', old.title),
      category: args.containsKey('category')
          ? (_optionalString(args, 'category') ?? 'general')
          : old.category,
      subNotes: _listOrOld(args, 'subNotes', old.subNotes),
      context: _progressContext(args, old.context),
      priority: args.containsKey('priority')
          ? (_optionalEnum(args, 'priority', const ['A', 'B', 'C']) ?? 'B')
          : old.priority,
      taskKind: nextTaskKind,
      opensAt: _dateOrOld(args, 'opensAt', old.opensAt),
      clearOpensAt: args.containsKey('opensAt') && args['opensAt'] == null,
      scheduledAt: _dateOrOld(args, 'scheduledAt', old.scheduledAt),
      clearScheduledAt:
          args.containsKey('scheduledAt') && args['scheduledAt'] == null,
      attentionDate: nextAttentionDate,
      clearAttentionDate:
          clearAttentionDateForKindChange ||
          (attentionDateWasProvided && args['attentionDate'] == null),
      attentionConfirmed: nextAttentionConfirmed,
      deadline: _dateOrOld(args, 'deadline', old.deadline),
      clearDeadline: args.containsKey('deadline') && args['deadline'] == null,
      tags: _listOrOld(args, 'tags', old.tags),
      isCompleted: _boolOrOld(args, 'isCompleted', old.isCompleted),
      isArchived: _boolOrOld(args, 'isArchived', old.isArchived),
    );
    final validation = updated.validationMessage;
    final statusOnly = args.keys.every(
      const {'type', 'id', 'isCompleted', 'isArchived'}.contains,
    );
    if (validation != null && !statusOnly) throw FormatException(validation);
    return updated;
  }

  DiaryEntry _buildUpdatedEvent(DiaryEntry old, Map<String, dynamic> args) {
    if (args.containsKey('eventTime') && args['eventTime'] == null) {
      throw const FormatException('事件 eventTime 不能清空');
    }
    final title = _optionalRequiredString(
      args,
      'title',
      _optionalRequiredString(args, 'content', old.content),
    );
    final duration = _intOrOld(
      args,
      'durationMinutes',
      old.durationMinutes,
      min: 1,
      max: 1440,
    );
    return old.copyWith(
      content: title,
      eventTime: _dateOrOld(args, 'eventTime', old.eventTime),
      durationMinutes: duration,
      clearDurationMinutes:
          args.containsKey('durationMinutes') && args['durationMinutes'] == null,
      location: _stringOrOld(args, 'location', old.location),
      clearLocation: args.containsKey('location') && args['location'] == null,
      tags: _listOrOld(args, 'tags', old.tags),
      isCompleted: _boolOrOld(args, 'isCompleted', old.isCompleted),
      isArchived: _boolOrOld(args, 'isArchived', old.isArchived),
    );
  }

  ReminderRule _buildUpdatedReminder(
    ReminderRule old,
    Map<String, dynamic> args,
  ) {
    final targetType = _enumOrOld(args, 'targetType', old.targetType, const [
      'standalone',
      'todo',
      'event',
    ]);
    final targetId = args.containsKey('targetId')
        ? _optionalString(args, 'targetId')
        : old.targetId;
    final effectiveTargetId = targetType == 'standalone' ? null : targetId;
    _validateReminderTarget(targetType, effectiveTargetId);
    if (args.containsKey('anchorTime') && args['anchorTime'] == null) {
      throw const FormatException('提醒 anchorTime 不能清空');
    }
    final becomesCustom =
        old.scheduleType == 'once' &&
        old.note != '自定义提醒' &&
        (args.containsKey('anchorTime') ||
            args.containsKey('targetType') ||
            args.containsKey('targetId'));
    final updated = old.copyWith(
      title: _optionalRequiredString(args, 'title', old.title),
      targetType: targetType,
      targetId: effectiveTargetId,
      clearTargetId:
          targetType == 'standalone' ||
          (args.containsKey('targetId') && args['targetId'] == null),
      anchorTime: _dateOrOld(args, 'anchorTime', old.anchorTime),
      advanceMinutes: args.containsKey('advanceMinutes')
          ? (_advanceList(args, 'advanceMinutes') ?? const [])
          : old.advanceMinutes,
      scheduleType: _enumOrOld(args, 'scheduleType', old.scheduleType, const [
        'once',
        'daily',
        'weekly',
        'monthly',
        'every_n_days',
      ]),
      scheduleInterval:
          _intOrOld(
            args,
            'scheduleInterval',
            old.scheduleInterval,
            min: 1,
            max: 365,
          ) ??
          1,
      byDay: _dayList(args, 'byDay'),
      clearByDay: args.containsKey('byDay') && args['byDay'] == null,
      byMonthDay: _monthDayList(args, 'byMonthDay'),
      clearByMonthDay:
          args.containsKey('byMonthDay') && args['byMonthDay'] == null,
      endDate: _dateOrOld(args, 'endDate', old.endDate),
      clearEndDate: args.containsKey('endDate') && args['endDate'] == null,
      status: _enumOrOld(args, 'status', old.status, const [
        'active',
        'paused',
        'archived',
      ]),
      disturbanceLevel: args.containsKey('disturbanceLevel')
          ? (_optionalEnum(args, 'disturbanceLevel', const [
                  'normal',
                  'silent',
                ]) ??
                'normal')
          : old.disturbanceLevel,
      note: becomesCustom ? '自定义提醒' : old.note,
    );
    _validateReminderShape(updated, requireAnchor: false);
    return updated;
  }

  Map<String, dynamic> _diffMaps(
    Map<String, dynamic> before,
    Map<String, dynamic> after,
  ) {
    final result = <String, dynamic>{};
    for (final key in {...before.keys, ...after.keys}) {
      if (key == 'updatedAt') continue;
      if (!ChangeLogService.sameJson(before[key], after[key])) {
        result[key] = {'before': before[key], 'after': after[key]};
      }
    }
    return ChangeLogService.stringMap(result);
  }

  List<ReminderRule> _relatedReminders(String type, String id) {
    if (type != 'todo' && type != 'event') return const [];
    return _readReminders()
        .where((r) => r.targetType == type && r.targetId == id)
        .toList();
  }

  Map<String, dynamic>? _captureItem(String type, String id) {
    if (type == 'todo') {
      return ChangeLogService.nullableMap(_todoBox.get(id));
    }
    if (type == 'event') {
      final raw = ChangeLogService.nullableMap(_diaryBox.get(id));
      return raw != null && raw['category'] == 'event' ? raw : null;
    }
    if (type == 'note') {
      final note = ChangeLogService.nullableMap(_noteBox.get(id));
      if (note != null) return note;
      final diary = ChangeLogService.nullableMap(_diaryBox.get(id));
      if (diary != null && diary['category'] == 'note') return diary;
    }
    return null;
  }

  List<Map<String, dynamic>> _buildRecords({
    required String resource,
    required String type,
    required String id,
    required Map<String, dynamic>? before,
    required Map<String, dynamic>? after,
    List<Map<String, dynamic>>? relatedBefore,
    List<Map<String, dynamic>>? relatedAfter,
  }) {
    final records = <Map<String, dynamic>>[];
    if (!ChangeLogService.sameJson(before, after)) {
      records.add({
        'resource': resource,
        'type': type,
        'id': id,
        'before': before,
        'after': after,
      });
    }
    final beforeById = {
      for (final row in relatedBefore ?? const <Map<String, dynamic>>[])
        row['id'].toString(): row,
    };
    final afterById = {
      for (final row in relatedAfter ?? const <Map<String, dynamic>>[])
        row['id'].toString(): row,
    };
    for (final reminderId in {...beforeById.keys, ...afterById.keys}) {
      final old = beforeById[reminderId];
      final current = afterById[reminderId];
      if (ChangeLogService.sameJson(old, current)) continue;
      records.add({
        'resource': 'reminder',
        'type': 'reminder',
        'id': reminderId,
        'before': old,
        'after': current,
      });
    }
    return records;
  }

  Map<String, dynamic> _publicItemFromSnapshot(
    String type,
    Map<String, dynamic> snapshot,
  ) {
    final rules = _readReminders();
    final now = DateTime.now();
    if (type == 'todo') return _todoMap(TodoTask.fromJson(snapshot), rules, now);
    if (type == 'event') return _eventMap(DiaryEntry.fromJson(snapshot), rules);
    if (snapshot.containsKey('folder')) {
      return _noteMap(NotebookEntry.fromJson(snapshot));
    }
    return _diaryNoteMap(DiaryEntry.fromJson(snapshot));
  }

  Map<String, dynamic> _todoMap(
    TodoTask todo,
    List<ReminderRule> rules,
    DateTime now,
  ) {
    final recurring = rules.any(
      (r) =>
          !r.isCustomReminder &&
          r.targetType == 'todo' &&
          r.targetId == todo.id &&
          _recurringSchedules.contains(r.scheduleType),
    );
    final completionKnown =
        !recurring || !todo.isCompleted || todo.completedAt != null;
    return ChangeLogService.stringMap({
      ...todo.toJson(),
      'type': 'todo',
      'courseCode': todo.courseCode,
      'status': todo.isArchived
          ? 'archived'
          : completionKnown && todo.isCompleted
          ? 'completed'
          : switch (todo.lifecycleAt(now)) {
              TodoLifecycle.upcoming => 'upcoming',
              TodoLifecycle.overdue => 'overdue',
              _ => 'active',
            },
      'isCompleted': completionKnown ? todo.isCompleted : null,
    });
  }

  Map<String, dynamic> _eventMap(DiaryEntry event, List<ReminderRule> rules) {
    final recurring = rules.any(
      (r) =>
          !r.isCustomReminder &&
          r.targetType == 'event' &&
          r.targetId == event.id &&
          _recurringSchedules.contains(r.scheduleType),
    );
    return ChangeLogService.stringMap({
      ...event.toJson(),
      'type': 'event',
      'title': event.content,
      'status': event.isArchived
          ? 'archived'
          : recurring
          ? 'active'
          : event.isCompleted
          ? 'completed'
          : 'active',
    });
  }

  Map<String, dynamic> _noteMap(NotebookEntry note) => ChangeLogService.stringMap({
    ...note.toJson(),
    'type': 'note',
    'status': note.isArchived ? 'archived' : 'active',
  });

  Map<String, dynamic> _diaryNoteMap(DiaryEntry note) =>
      ChangeLogService.stringMap({
        ...note.toJson(),
        'type': 'note',
        'title': note.aiSummary?.trim().isNotEmpty == true
            ? note.aiSummary
            : note.content,
        'status': note.isArchived ? 'archived' : 'active',
      });

  Map<String, dynamic> _reminderMap(ReminderRule rule) =>
      ChangeLogService.stringMap({
        'id': rule.id,
        'title': rule.title,
        'targetType': rule.targetType,
        'targetId': rule.targetId,
        'anchorTime': rule.anchorTime?.toIso8601String(),
        'advanceMinutes': rule.advanceMinutes,
        'scheduleType': rule.scheduleType,
        'scheduleInterval': rule.scheduleInterval,
        'byDay': rule.byDay,
        'byMonthDay': rule.byMonthDay,
        'endDate': rule.endDate?.toIso8601String(),
        'status': rule.status,
        'disturbanceLevel': rule.disturbanceLevel,
        'createdAt': rule.createdAt.toIso8601String(),
        'updatedAt': rule.updatedAt.toIso8601String(),
        'type': 'reminder',
        'isCustomReminder': rule.note == '自定义提醒',
      });

  bool _matchesItem(
    Map<String, dynamic> item,
    String? type,
    String? needle,
    String? status,
    bool includeArchived,
  ) {
    if (type != null && item['type'] != type) return false;
    if (!includeArchived &&
        status != 'archived' &&
        item['status'] == 'archived') {
      return false;
    }
    if (status != null && item['status'] != status) return false;
    if (needle != null && needle.isNotEmpty) {
      final text =
          '${item['title'] ?? ''} ${item['content'] ?? ''} ${item['courseCode'] ?? ''}'
              .toLowerCase();
      if (!text.contains(needle)) return false;
    }
    return true;
  }

  String _titleFromSnapshot(String type, Map<String, dynamic> snapshot) {
    if (type == 'todo') return snapshot['title']?.toString() ?? '';
    if (type == 'event') return snapshot['content']?.toString() ?? '';
    return snapshot['title']?.toString() ??
        snapshot['content']?.toString() ??
        '';
  }

  TaskContext _progressContext(Map<String, dynamic> args, TaskContext old) {
    if (!args.keys.any(const ['progress', 'nextStep', 'resources'].contains)) {
      return old;
    }
    return old.copyWith(
      progress: args.containsKey('progress')
          ? (_optionalString(args, 'progress') ?? '')
          : old.progress,
      nextStep: args.containsKey('nextStep')
          ? (_optionalString(args, 'nextStep') ?? '')
          : old.nextStep,
      resources: args.containsKey('resources')
          ? (_stringList(args, 'resources') ?? [])
          : old.resources,
      progressUpdatedAt: DateTime.now(),
    );
  }

  void _validateReminderTarget(String targetType, String? targetId) {
    if (targetType == 'standalone') {
      if (targetId != null && targetId.isNotEmpty) {
        throw const FormatException('standalone 提醒不能有 targetId');
      }
      return;
    }
    if (targetId == null || targetId.trim().isEmpty) {
      throw FormatException('$targetType 提醒需要 targetId');
    }
    if (_captureItem(targetType, targetId) == null) {
      throw FormatException('找不到提醒目标 $targetType：$targetId');
    }
  }

  void _validateReminderShape(ReminderRule rule, {bool requireAnchor = true}) {
    if (rule.title.trim().isEmpty) throw const FormatException('提醒 title 不能为空');
    if (requireAnchor && rule.anchorTime == null) {
      throw const FormatException('提醒 anchorTime 不能为空');
    }
    if (rule.scheduleInterval < 1 || rule.scheduleInterval > 365) {
      throw const FormatException('scheduleInterval 必须在 1 到 365 之间');
    }
    if (rule.anchorTime != null &&
        rule.endDate != null &&
        rule.endDate!.isBefore(rule.anchorTime!)) {
      throw const FormatException('endDate 不能早于 anchorTime');
    }
    if (rule.scheduleType == 'weekly' &&
        rule.byDay != null &&
        rule.byDay!.any((d) => d < 1 || d > 7)) {
      throw const FormatException('byDay 必须是 1 到 7');
    }
    if (rule.scheduleType == 'monthly' &&
        rule.byMonthDay != null &&
        rule.byMonthDay!.any((d) => d < 1 || d > 31)) {
      throw const FormatException('byMonthDay 必须是 1 到 31');
    }
  }

  TaskKind _taskKind(dynamic value) {
    if (value == null) return TaskKind.ordinary;
    if (value is! String || !TaskKind.values.any((k) => k.name == value)) {
      throw const FormatException('taskKind 无效');
    }
    return TaskKind.values.firstWhere((k) => k.name == value);
  }

  TaskKind _optionalTaskKind(
    Map<String, dynamic> args,
    String key,
    TaskKind old,
  ) {
    if (!args.containsKey(key)) return old;
    if (args[key] == null) throw FormatException('$key 不能清空');
    return _taskKind(args[key]);
  }

  DateTime? _date(Map<String, dynamic> args, String key) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value == null) return null;
    if (value is DateTime) return value.toLocal();
    if (value is! String) throw FormatException('$key 必须是 ISO 8601 字符串或 null');
    final parsed = DateTime.tryParse(value);
    if (parsed == null) throw FormatException('$key 不是有效的 ISO 8601 时间');
    return parsed.toLocal();
  }

  DateTime? _dateOrOld(Map<String, dynamic> args, String key, DateTime? old) =>
      args.containsKey(key) ? _date(args, key) : old;

  List<String>? _stringList(Map<String, dynamic> args, String key) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value == null) return null;
    if (value is! List || value.any((item) => item is! String)) {
      throw FormatException('$key 必须是字符串数组或 null');
    }
    return value
        .cast<String>()
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
  }

  List<String> _listOrOld(
    Map<String, dynamic> args,
    String key,
    List<String> old,
  ) => args.containsKey(key) ? (_stringList(args, key) ?? const []) : old;

  List<int>? _advanceList(Map<String, dynamic> args, String key) =>
      _intList(args, key, min: 0, max: 10080);
  List<int>? _dayList(Map<String, dynamic> args, String key) =>
      _intList(args, key, min: 1, max: 7);
  List<int>? _monthDayList(Map<String, dynamic> args, String key) =>
      _intList(args, key, min: 1, max: 31);

  List<int>? _intList(
    Map<String, dynamic> args,
    String key, {
    required int min,
    required int max,
  }) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value == null) return null;
    if (value is! List || value.any((item) => item is! int)) {
      throw FormatException('$key 必须是整数数组或 null');
    }
    final result = value.cast<int>();
    if (result.any((item) => item < min || item > max)) {
      throw FormatException('$key 超出允许范围');
    }
    return result.toSet().toList()..sort();
  }

  int? _optionalInt(
    Map<String, dynamic> args,
    String key, {
    required int min,
    required int max,
  }) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value == null) return null;
    if (value is! int || value < min || value > max) {
      throw FormatException('$key 必须是 $min 到 $max 之间的整数');
    }
    return value;
  }

  int? _intOrOld(
    Map<String, dynamic> args,
    String key,
    int? old, {
    required int min,
    required int max,
  }) => args.containsKey(key) ? _optionalInt(args, key, min: min, max: max) : old;

  bool? _optionalBool(Map<String, dynamic> args, String key) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value != null && value is! bool) {
      throw FormatException('$key 必须是 boolean 或 null');
    }
    return value as bool?;
  }

  bool _boolOrOld(Map<String, dynamic> args, String key, bool old) =>
      args.containsKey(key) ? (_optionalBool(args, key) ?? false) : old;

  String? _optionalString(Map<String, dynamic> args, String key) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value != null && value is! String) {
      throw FormatException('$key 必须是字符串或 null');
    }
    return (value as String?)?.trim();
  }

  String? _stringOrOld(Map<String, dynamic> args, String key, String? old) =>
      args.containsKey(key) ? _optionalString(args, key) : old;

  String _requiredString(Map<String, dynamic> args, String key) {
    final value = _optionalString(args, key);
    if (value == null || value.isEmpty) throw FormatException('$key 不能为空');
    return value;
  }

  String? _optionalRequiredString(
    Map<String, dynamic> args,
    String key,
    String? old,
  ) {
    if (!args.containsKey(key)) return old;
    final value = _optionalString(args, key);
    if (value == null || value.isEmpty) throw FormatException('$key 不能为空');
    return value;
  }

  String _requiredEnum(
    Map<String, dynamic> args,
    String key,
    List<String> values,
  ) {
    final value = _requiredString(args, key);
    if (!values.contains(value)) {
      throw FormatException('$key 无效，可选值：${values.join(', ')}');
    }
    return value;
  }

  String? _optionalEnum(
    Map<String, dynamic> args,
    String key,
    List<String> values,
  ) {
    if (!args.containsKey(key)) return null;
    final value = _optionalString(args, key);
    if (value == null) return null;
    if (!values.contains(value)) {
      throw FormatException('$key 无效，可选值：${values.join(', ')}');
    }
    return value;
  }

  String _enumOrOld(
    Map<String, dynamic> args,
    String key,
    String old,
    List<String> values,
  ) {
    if (!args.containsKey(key)) return old;
    final value = _optionalEnum(args, key, values);
    if (value == null) throw FormatException('$key 不能清空');
    return value;
  }

  void _requireType(Map<String, dynamic> args, String operation) {
    if (!args.containsKey('type')) throw FormatException('$operation 需要 type');
  }

  void _checkKeys(Map<String, dynamic> args, Set<String> allowed) {
    final unknown = args.keys.where((k) => !allowed.contains(k)).toList();
    if (unknown.isNotEmpty) {
      throw FormatException('不支持的字段：${unknown.join(', ')}');
    }
  }
}
