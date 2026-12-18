import 'dart:convert';

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

import '../models/change_record.dart';

class ChangeLogService {
  static const String storageKey = 'workspace_action_change_log_v1';
  static const int maxEntries = 200;

  // Sync recovery and the UI can commit against the same settings box. Hold
  // the queue through flush (and any compensation), not just through put.
  static final _writers = Expando<Future<void>>();

  static Future<T> _serialized<T>(Box box, Future<T> Function() operation) {
    final previous = _writers[box];
    final result = previous == null ? Future<T>.sync(operation) : previous.then((_) => operation());
    final tail = result.then<void>((_) {}, onError:(Object _,StackTrace _) {});
    _writers[box] = tail;
    tail.whenComplete(() { if(identical(_writers[box],tail)) _writers[box]=null; });
    return result;
  }

  static List<ChangeLogEntry> readAll(Box settingsBox) {
    final raw = settingsBox.get(storageKey);
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map((row) => ChangeLogEntry.fromJson(stringMap(row)))
        .toList();
  }

  static List<ChangeLogEntry> list({
    required Box settingsBox,
    ChangeSource? source,
    int limit = 100,
  }) => readAll(settingsBox)
      .where((e) => source == null || e.source == source)
      .take(limit < 0 ? 0 : limit)
      .toList();

  static Future<void> writeAll(Box settingsBox, List<ChangeLogEntry> entries) =>
      _serialized(settingsBox, () => _store(settingsBox, entries));

  static Future<void> _store(
    Box settingsBox,
    List<ChangeLogEntry> entries,
  ) async {
    final previous = settingsBox.get(storageKey);
    final next = entries.map((entry) => entry.toJson()).toList();
    await settingsBox.put(storageKey, next);
    try {
      await settingsBox.flush();
    } catch (_) {
      if (previous == null) {
        await settingsBox.delete(storageKey);
      } else {
        await settingsBox.put(storageKey, previous);
      }
      await settingsBox.flush();
      rethrow;
    }
  }

  static Future<ChangeLogEntry> append({
    required Box settingsBox,
    required ChangeSource source,
    required String operation,
    required String type,
    required String id,
    Map<String, dynamic>? before,
    Map<String, dynamic>? after,
    required List<Map<String, dynamic>> records,
    required String summary,
  }) async {
    final entry = ChangeLogEntry(
      changeId: const Uuid().v4(),
      source: source,
      operation: operation,
      type: type,
      id: id,
      before: nullableMap(before),
      after: nullableMap(after),
      records: records
          .map((r) => ChangeRecordItem.fromJson(stringMap(r)))
          .toList(),
      summary: summary,
      createdAt: DateTime.now(),
    );
    await _serialized(
      settingsBox,
      () => _store(settingsBox, [
        entry,
        ...readAll(settingsBox).take(maxEntries - 1),
      ]),
    );
    return entry;
  }

  static Future<void> markUndone({
    required Box settingsBox,
    required String changeId,
    DateTime? undoneAt,
  }) => _serialized(settingsBox, () async {
    final entries = readAll(settingsBox);
    final index = entries.indexWhere((e) => e.changeId == changeId);
    if (index == -1 || entries[index].undone) return;
    entries[index] = ChangeLogEntry.fromJson({
      ...entries[index].toJson(),
      'undone': true,
      'undoneAt': (undoneAt ?? DateTime.now()).toIso8601String(),
    });
    await _store(settingsBox, entries);
  });

  static bool sameJson(dynamic left, dynamic right) =>
      jsonEncode(canonical(left)) == jsonEncode(canonical(right));

  static dynamic canonical(dynamic value) {
    if (value is Map) {
      final entries = value.entries.toList()
        ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
      return {
        for (final entry in entries)
          entry.key.toString(): canonical(entry.value),
      };
    }
    if (value is Iterable) return value.map(canonical).toList();
    return safeJson(value);
  }

  static dynamic safeJson(dynamic value) {
    if (value == null || value is num || value is String || value is bool) {
      return value;
    }
    if (value is DateTime) return value.toIso8601String();
    if (value is Map) return stringMap(value);
    if (value is Iterable) return value.map(safeJson).toList();
    return value.toString();
  }

  static Map<String, dynamic> stringMap(Map<dynamic, dynamic> value) =>
      value.map((key, item) => MapEntry(key.toString(), safeJson(item)));
  static Map<String, dynamic>? nullableMap(dynamic value) =>
      value is Map ? stringMap(value) : null;
}
