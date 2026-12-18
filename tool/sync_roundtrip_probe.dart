import 'dart:convert';
import 'dart:io';
import 'package:hive/hive.dart';
import 'package:zendiary/services/sync_models.dart';
import 'package:zendiary/services/sync_service.dart';

// Operates only on the explicitly named, temporary validation note. Never
// creates or selects a real note, and requires the desktop app to be stopped.
Future<void> main(List<String> args) async {
  if (args.length != 1) {
    throw ArgumentError('Provide the offline desktop data directory');
  }
  Hive.init(args.single);
  final boxes = <String, Box>{};
  for (final box in syncBoxes) {
    boxes[box] = await Hive.openBox(box);
  }
  final state = await Hive.openBox(syncStateBoxName);
  final engine = SyncService(boxes: boxes, stateBox: state);
  try {
    await engine.recover();
    final notes = boxes['note_box_v2']!;
    final matches = notes
        .toMap()
        .entries
        .where(
          (entry) =>
              entry.value is Map &&
              entry.value['title'] == 'SYNC_CHECK_REMOVE_ME',
        )
        .toList();
    if (matches.length != 1) {
      throw StateError('Exactly one temporary validation note is required');
    }
    final entry = matches.single;
    final note = jsonMap(entry.value);
    if (note['content'] != 'phone_to_pc' && !(note['content'] == '' && (note['tags'] as List).contains('phone_to_pc'))) {
      throw StateError('Unexpected validation content; nothing changed');
    }
    note['content'] = 'desktop_to_phone';
    note['updatedAt'] = DateTime.now().toIso8601String();
    await notes.put(entry.key, note);
    await notes.flush();
    await engine.syncNow();
    if (engine.status.error != null || engine.status.conflicts != 0) {
      throw StateError(engine.status.error ?? 'Validation conflict');
    }
    stdout.writeln(
      jsonEncode({
        'validationId': entry.key,
        'body': 'desktop_to_phone',
        'synced': true,
      }),
    );
  } finally {
    await engine.dispose();
    await Hive.close();
  }
}
