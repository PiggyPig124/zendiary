import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';

import '../core/database/db_service.dart';
import '../models/change_record.dart';
import '../models/diary_entry.dart';
import '../models/notebook_entry.dart';
import '../models/reminder_rule.dart';
import '../models/todo_task.dart';
import 'change_log_service.dart';

final workspaceRepositoryProvider = Provider<WorkspaceRepository>(
  (ref) => WorkspaceRepository(ref),
);
final lastWriteErrorProvider =
    NotifierProvider<LastWriteErrorNotifier, String?>(
      LastWriteErrorNotifier.new,
    );

class LastWriteErrorNotifier extends Notifier<String?> {
  @override
  String? build() => null;
  void report(String message) => state = message;
}

/// One logical edit may write several boxes (or the same key more than once).
/// Keep its original values until both the data and its history are durable.
class _WriteBatch {
  final records = <(String, String), ChangeRecordItem>{};
  // An optimistic edit can see a predecessor that has not committed. If
  // both fail, restore the durable value rather than the first failed edit.
  final predecessors = <(String,String),_WriteBatch>{};
  bool aborted = false;

  ChangeRecordItem resolved((String,String) key) {
    final record = records[key]!;
    var base = this;
    while (base.predecessors[key]?.aborted == true) {
      base = base.predecessors[key]!;
    }
    return identical(this,base) ? record : workspaceRecord(key.$1,key.$2,base.records[key]!.before,record.after);
  }

  final writes = <Future<void>>[];
  final rollbacks = <void Function()>[];
  Future<void> wait() => Future.wait(writes.toList());
}

class WorkspaceRepository {
  final Ref ref;
  final Map<String, Box?> _injected;
  final _restoreKey = Object();
  bool get isRestoring => Zone.current[_restoreKey] == true;
  Future<T> restoreSnapshots<T>(Future<T> Function() action) => runZoned(
    () => runInActionScope(ChangeSource.manual, action),
    zoneValues: {_restoreKey: true},
  );

  final _sourceKey = Object();
  final _batchKey = Object();
  ChangeSource? _syncSource;
  int _syncDepth = 0;
  final _latest = <(String,String),_WriteBatch>{};
  final _pending = <Future<void>>{};
  Future<void>? _manualTail;

  WorkspaceRepository(
    this.ref, {
    Box? todoBox,
    Box? diaryBox,
    Box? noteBox,
    Box? reminderBox,
    Box? settingsBox,
  }) : _injected = {
         DBService.todoBoxName: todoBox,
         DBService.diaryBoxName: diaryBox,
         DBService.noteBoxName: noteBox,
         DBService.reminderRuleBoxName: reminderBox,
         DBService.settingsBoxName: settingsBox,
       };

  Box _box(String name) => _injected[name] ?? Hive.box(name);
  Box get todoBox => _box(DBService.todoBoxName);
  Box get diaryBox => _box(DBService.diaryBoxName);
  Box get noteBox => _box(DBService.noteBoxName);
  Box get reminderBox => _box(DBService.reminderRuleBoxName);
  Box get settingsBox => _box(DBService.settingsBoxName);

  ChangeSource? get currentActionSource =>
      Zone.current[_sourceKey] as ChangeSource? ??
      (_syncDepth > 0 ? _syncSource : null);
  bool get isInActionScope => currentActionSource != null;
  _WriteBatch? get _batch => Zone.current[_batchKey] as _WriteBatch?;

  /// Register before publishing optimistic state. Newer unrelated changes are
  /// retained by the notifier's restore callback.
  void onRollback(void Function() restore) => _batch?.rollbacks.add(restore);

  T _scope<T>(ChangeSource source, _WriteBatch batch, T Function() action) {
    final previous = _syncSource;
    _syncDepth++;
    _syncSource = source;
    try {
      return runZoned(
        action,
        zoneValues: {_sourceKey: source, _batchKey: batch},
      );
    } finally {
      _syncDepth--;
      _syncSource = previous;
    }
  }

  Future<T> runInActionScope<T>(
    ChangeSource source,
    Future<T> Function() action,
  ) => _runAwaited(source, action, null);

  Future<T> manualWrite<T>(String operation, Future<T> Function() action) =>
      _runAwaited(
        currentActionSource ?? ChangeSource.manual,
        action,
        operation,
      );

  Future<T> _runAwaited<T>(
    ChangeSource source,
    Future<T> Function() action,
    String? operation,
  ) async {
    final parent = _batch;
    if (parent != null) return _scope(source, parent, action);
    final batch = _WriteBatch();
    final result = Future<T>.sync(() => _scope(source, batch, action));
    result.ignore(); // A previous commit may still be flushing.
    Future<T> finish() async {
      try {
        final value = await result;
        await _finish(batch, operation);
        return value;
      } catch (error) {
        if (batch.writes.isNotEmpty || batch.rollbacks.isNotEmpty) {
          await _rollback(batch, error);
        }
        rethrow;
      }
    }

    return operation == null ? finish() : _queueManual(finish);
  }

  Future<T> _queueManual<T>(Future<T> Function() commit) {
    final previous = _manualTail;
    final result = previous == null ? Future<T>.sync(commit) : previous.then((_) => commit());
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _manualTail = tail;
    _track(tail.whenComplete(() { if(identical(_manualTail,tail)) _manualTail=null; }));
    return result;
  }

  T runSyncInActionScope<T>(ChangeSource source, T Function() action) =>
      _runSync(source, action, null);

  T runGuardedWrite<T>(String operation, T Function() action) =>
      _runSync(currentActionSource ?? ChangeSource.manual, action, operation);

  T _runSync<T>(ChangeSource source, T Function() action, String? operation) {
    final parent = _batch;
    if (parent != null) return _scope(source, parent, action);
    final batch = _WriteBatch();
    late T result;
    try {
      result = _scope(source, batch, action);
    } catch (error) {
      if (batch.writes.isNotEmpty || batch.rollbacks.isNotEmpty) {
        _track(_rollback(batch, error));
      }
      rethrow;
    }
    if (batch.writes.isNotEmpty) {
      // Publish to Hive synchronously for legacy callers, but commit their
      // history in invocation order, including across different boxes.
      unawaited(
        _queueManual(() async {
          try {
            await _finish(batch, operation);
          } catch (error) {
            await _rollback(batch, error);
          }
        }),
      );
    }
    return result;
  }

  void _track(Future<void> write) {
    _pending.add(write);
    unawaited(write.whenComplete(() => _pending.remove(write)));
  }

  Future<void> drainPendingWrites() async {
    while (_pending.isNotEmpty) {
      await Future.wait(_pending.toList());
    }
  }

  Future<void> flushPending() => drainPendingWrites();

  Future<void> _finish(_WriteBatch batch, String? operation) async {
    await batch.wait();
    if(operation != null) await _appendManual(batch,operation);
    _release(batch);
  }

  void _release(_WriteBatch batch) {
    for(final key in batch.records.keys) {
      if(identical(_latest[key],batch)) _latest.remove(key);
    }
  }

  Future<void> _appendManual(_WriteBatch batch,String operation) async {
    final records = batch.records.keys.map(batch.resolved)
        .where((r) => !ChangeLogService.sameJson(r.before, r.after))
        .toList();
    if (records.isEmpty) return;
    final first = records.first;
    final snapshot = first.after ?? first.before!;
    final title = snapshot['title'] ?? snapshot['content'] ?? first.id;
    final verb = first.before == null
        ? '新建'
        : first.after == null
        ? '删除'
        : '修改';
    await ChangeLogService.append(
      settingsBox: settingsBox,
      source: ChangeSource.manual,
      operation: operation,
      type: first.type,
      id: first.id,
      before: first.before,
      after: first.after,
      records: records.map((r) => r.toJson()).toList(),
      summary: '$verb：$title',
    );
  }

  Future<void> _rollback(_WriteBatch batch, Object error) async {
    batch.aborted = true;
    try {
      await batch.wait();
    } catch (_) {
      /* Inspect all rows after writes settle. */
    }
    Object? recoveryError;
    for (final entry in batch.records.entries.toList().reversed) {
      try {
        final box = _box(entry.key.$1), record = batch.resolved(entry.key);
        final current = box.get(record.id);
        if (ChangeLogService.sameJson(current, record.before) ||
            !ChangeLogService.sameJson(current, record.after)) {
          continue;
        }
        if (record.before == null) {
          await box.delete(record.id);
        } else {
          await box.put(record.id, record.before);
        }
        await box.flush();
      } catch (failure) {
        recoveryError = failure;
      }
    }
    _release(batch);
    if (ref.mounted) {
      for (final restore in batch.rollbacks.reversed) {
        restore();
      }
      _report(
        recoveryError == null
            ? '未能保存本地数据，已恢复原状态：$error'
            : '未能恢复本地数据：$recoveryError',
      );
    }
  }

  void _report(String message) {
    if (ref.mounted) ref.read(lastWriteErrorProvider.notifier).report(message);
  }

  Future<void> persistWithRollback<T>({
    required T previousState,
    required void Function(T) restoreState,
    required Future<void> Function() write,
    String errorMessage = '未能保存本地数据，已恢复原状态',
  }) async {
    try {
      await write();
    } catch (error) {
      restoreState(previousState);
      _report('$errorMessage：$error');
      rethrow;
    }
  }

  Future<void> _write(
    String name,
    Map<String, Map<String, dynamic>?> rows,
    Future<void> Function(Box) apply,
    bool flush,
  ) {
    final batch = _batch;
    Future<void> persist() async {
      final box = _box(name);
      if (batch != null) {
        for (final entry in rows.entries) {
          final key = (name, entry.key);
          final previous = batch.records[key];
          final before = previous == null
              ? ChangeLogService.nullableMap(box.get(entry.key))
              : previous.before;
          if(previous == null) {
            final prior = _latest[key];
            if(prior != null && ChangeLogService.sameJson(prior.records[key]?.after,before)) {
              batch.predecessors[key] = prior;
            }
            _latest[key] = batch;
          }
          batch.records[key] = workspaceRecord(
            name,
            entry.key,
            before,
            ChangeLogService.nullableMap(entry.value),
          );
        }
      }
      await apply(box);
      if (flush) await box.flush();
    }

    final future = persist();
    if (batch != null) {
      batch.writes.add(future);
      future
          .ignore(); // The scope awaits all writes, including legacy void calls.
    }
    return future;
  }

  Future<void> flushAll() async {
    final batch = _batch;
    if (batch == null) {
      await drainPendingWrites();
    } else {
      await batch.wait();
    }
    for (final name in _injected.keys) {
      if (_injected[name] != null || Hive.isBoxOpen(name)) {
        await _box(name).flush();
      }
    }
  }

  Future<void> putTodo(TodoTask value, {bool flush = false}) {
    final json = value.toJson();
    return _write(
      DBService.todoBoxName,
      {value.id: json},
      (box) => box.put(value.id, json),
      flush,
    );
  }

  Future<void> deleteTodo(String id, {bool flush = false}) =>
      _write(DBService.todoBoxName, {id: null}, (box) => box.delete(id), flush);
  Future<void> putTodos(Iterable<TodoTask> values, {bool flush = false}) {
    final rows = {for (final value in values) value.id: value.toJson()};
    return _write(
      DBService.todoBoxName,
      rows,
      (box) => box.putAll(rows),
      flush,
    );
  }

  Future<void> deleteTodos(Iterable<String> ids, {bool flush = false}) {
    final rows = {for (final id in ids) id: null};
    return _write(
      DBService.todoBoxName,
      rows,
      (box) => box.deleteAll(rows.keys),
      flush,
    );
  }

  Future<void> putDiary(DiaryEntry value, {bool flush = false}) {
    final json = value.toJson();
    return _write(
      DBService.diaryBoxName,
      {value.id: json},
      (box) => box.put(value.id, json),
      flush,
    );
  }

  Future<void> deleteDiary(String id, {bool flush = false}) => _write(
    DBService.diaryBoxName,
    {id: null},
    (box) => box.delete(id),
    flush,
  );
  Future<void> putDiaries(Iterable<DiaryEntry> values, {bool flush = false}) {
    final rows = {for (final value in values) value.id: value.toJson()};
    return _write(
      DBService.diaryBoxName,
      rows,
      (box) => box.putAll(rows),
      flush,
    );
  }

  Future<void> deleteDiaries(Iterable<String> ids, {bool flush = false}) {
    final rows = {for (final id in ids) id: null};
    return _write(
      DBService.diaryBoxName,
      rows,
      (box) => box.deleteAll(rows.keys),
      flush,
    );
  }

  Future<void> putNote(NotebookEntry value, {bool flush = false}) {
    final json = value.toJson();
    return _write(
      DBService.noteBoxName,
      {value.id: json},
      (box) => box.put(value.id, json),
      flush,
    );
  }

  Future<void> deleteNote(String id, {bool flush = false}) =>
      _write(DBService.noteBoxName, {id: null}, (box) => box.delete(id), flush);
  Future<void> putReminder(ReminderRule value, {bool flush = false}) {
    final json = value.toJson();
    return _write(
      DBService.reminderRuleBoxName,
      {value.id: json},
      (box) => box.put(value.id, json),
      flush,
    );
  }

  Future<void> deleteReminder(String id, {bool flush = false}) => _write(
    DBService.reminderRuleBoxName,
    {id: null},
    (box) => box.delete(id),
    flush,
  );
  Future<void> putReminders(
    Iterable<ReminderRule> values, {
    bool flush = false,
  }) {
    final rows = {for (final value in values) value.id: value.toJson()};
    return _write(
      DBService.reminderRuleBoxName,
      rows,
      (box) => box.putAll(rows),
      flush,
    );
  }
}

ChangeRecordItem workspaceRecord(
  String box,
  String id,
  Map<String, dynamic>? before,
  Map<String, dynamic>? after,
) {
  final type = switch (box) {
    DBService.todoBoxName => 'todo',
    DBService.noteBoxName => 'note',
    DBService.reminderRuleBoxName => 'reminder',
    DBService.diaryBoxName => switch ((after ?? before)?['category']) {
      'event' => 'event',
      'note' => 'note',
      _ => 'draft',
    },
    _ => throw ArgumentError.value(box, 'box'),
  };
  return ChangeRecordItem(
    resource: type == 'reminder' ? 'reminder' : 'item',
    type: type,
    id: id,
    before: before,
    after: after,
  );
}

mixin WorkspaceListState<T> on Notifier<List<T>> {
  WorkspaceRepository get repo => ref.read(workspaceRepositoryProvider);
  String recordId(T row);
  List<T> readStoredRows();
  @override
  List<T> build() => readStoredRows();
  int _rollbackVersion = 0;

  set workspaceState(List<T> next) {
    final previous = state;
    final version = _rollbackVersion;
    repo.onRollback(() {
      if (!ref.mounted) return;
      final overlapsFailure = version != _rollbackVersion++;
      if (!overlapsFailure && identical(state, next)) {
        state = previous;
        return;
      }
      // Another operation may already have published a newer list. Reverse
      // only this edit's rows whose optimistic values are still current.
      final old = {for (final row in previous) recordId(row): row};
      var restored = old;
      if(overlapsFailure) {
        try {
          restored = {for(final row in readStoredRows()) recordId(row):row};
        } on HiveError {
          // The box itself can be closed; the previous in-memory state is
          // still available even when the durable snapshot cannot be read.
        }
      }
      final published = {for (final row in next) recordId(row): row};
      final current = {for (final row in state) recordId(row): row};
      for (final id in {...old.keys, ...published.keys}) {
        if (identical(old[id], published[id]) ||
            !identical(current[id], published[id])) {
          continue;
        }
        if (restored.containsKey(id)) {
          current[id] = restored[id] as T;
        } else {
          current.remove(id);
        }
      }
      state = current.values.toList();
    });
    state = next;
  }
}

Future<void> recordSyncChanges(
  Box settingsBox,
  List<Map<String, dynamic>> applied,
) async {
  if (applied.isEmpty) return;
  final records = [
    for (final row in applied)
      workspaceRecord(
        row['box'] as String,
        row['id'] as String,
        ChangeLogService.nullableMap(row['before']),
        ChangeLogService.nullableMap(row['after']),
      ),
  ];
  final first = records.first;
  await ChangeLogService.append(
    settingsBox: settingsBox,
    source: ChangeSource.sync,
    operation: 'sync',
    type: first.type,
    id: first.id,
    before: first.before,
    after: first.after,
    records: records.map((r) => r.toJson()).toList(),
    summary: '同步了 ${records.length} 条记录',
  );
}
