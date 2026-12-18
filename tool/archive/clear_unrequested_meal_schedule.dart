import 'dart:convert';
import 'dart:io';

import 'package:hive/hive.dart';

/// One-time correction requested on 2026-09-21. Run only after exiting the app
/// and backing up its boxes. Never infer which other plans the user intended.
Future<void> main(List<String> args) async {
  if (args.length != 1 || !Directory(args.single).existsSync()) {
    throw ArgumentError(
      'Expected the backed-up, closed application data directory',
    );
  }
  const id = 'fbe113cb-6df4-43cc-a9b8-c952c713a8d8';
  Hive.init(args.single);
  final box = await Hive.openBox('todo_box_v2');
  try {
    final raw = box.get(id);
    if (raw == null || (raw is Map && raw['scheduledAt'] == null)) {
      stdout.writeln('No unrequested schedule remains; nothing changed.');
      return;
    }
    if (raw is! Map ||
        raw['title'] != '吃饭' ||
        raw['scheduledAt'] != '2026-09-21T11:00:00.000' ||
        raw['estimatedMinutes'] != null) {
      throw StateError(
        'The item changed since inspection; refusing to overwrite it',
      );
    }
    final before = {for (final key in box.keys) key: jsonEncode(box.get(key))};
    final updated = Map<String, dynamic>.from(raw)..['scheduledAt'] = null;
    await box.put(id, updated);
    await box.flush();
    if (box.length != before.length) {
      throw StateError('Unexpected record count');
    }
    for (final key in box.keys) {
      if (key != id && jsonEncode(box.get(key)) != before[key]) {
        throw StateError('Unexpected change to another todo');
      }
    }
    if (jsonEncode(box.get(id)) != jsonEncode(updated)) {
      throw StateError('Schedule correction did not persist');
    }
    stdout.writeln(
      'Cleared only the reported todo scheduledAt; other todo fields and records preserved. Reminder box was not opened.',
    );
  } finally {
    await Hive.close();
  }
}
