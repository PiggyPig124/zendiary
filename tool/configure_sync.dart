import 'dart:convert';
import 'dart:io';
import 'package:hive/hive.dart';
import 'package:zendiary/services/sync_models.dart';
import 'package:zendiary/services/sync_service.dart';

Future<void> main(List<String> args) async {
  if (args.length < 3) {
    throw ArgumentError(
      'Usage: configure_sync <data-dir> <connection-json> <configure|once|code> [code-output-file]',
    );
  }
  final connection = SyncConnection.fromJson(
    jsonDecode((await File(args[1]).readAsString()).replaceFirst('\uFEFF', ''))
        as Map,
  );
  if (args[2] == 'code') {
    if (args.length != 4) {
      throw ArgumentError(
        'Provide an output file for the private pairing code',
      );
    }
    await File(args[3]).writeAsString(connection.code);
    stdout.writeln('Private pairing code file written.');
    return;
  }
  Hive.init(args[0]);
  final boxes = <String, Box>{};
  for (final name in syncBoxes) {
    boxes[name] = await Hive.openBox(name);
  }
  final state = await Hive.openBox(syncStateBoxName);
  final engine = SyncService(boxes: boxes, stateBox: state);
  try {
    if ((args[2] == 'configure' || engine.connection == null) &&
        !syncEqual(engine.connection?.toJson(), connection.toJson())) {
      await engine.connect(connection);
    }
    if (args[2] == 'once') {
      await engine.syncNow();
      if (engine.status.error != null || engine.status.conflicts != 0) {
        stdout.writeln(
          engine.status.error ?? 'Conflicting records require review',
        );
        exitCode = 1;
      } else {
        stdout.writeln('Sync succeeded.');
      }
    }
    for (final box in boxes.entries) {
      stdout.writeln('${box.key}: ${box.value.length}');
    }
  } finally {
    await engine.dispose();
    await Hive.close();
  }
}
