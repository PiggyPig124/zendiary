import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/services/local_data_service.dart';

void main() {
  test('automatic backup day gate is calendar based', () {
    final morning = DateTime(2026, 9, 7, 8);
    expect(LocalDataService.automaticBackupDay(morning), '2026-09-07');
    expect(
      LocalDataService.shouldRunAutomaticBackup(
        lastAttemptDay: '2026-09-07',
        now: DateTime(2026, 9, 7, 23, 59),
      ),
      isFalse,
    );
    expect(
      LocalDataService.shouldRunAutomaticBackup(
        lastAttemptDay: '2026-09-07',
        now: DateTime(2026, 9, 8),
      ),
      isTrue,
    );
  });

  test('automatic retention never removes manual backups', () async {
    final directory = await Directory.systemTemp.createTemp('zendiary-auto-');
    addTearDown(() => directory.delete(recursive: true));
    for (var index = 0; index < 9; index++) {
      await File(
        '${directory.path}${Platform.pathSeparator}${LocalDataService.autoBackupPrefix}$index.json',
      ).writeAsString('{}');
    }
    final manual = File(
      '${directory.path}${Platform.pathSeparator}zendiary_backup_manual.json',
    );
    await manual.writeAsString('{}');

    await LocalDataService.pruneAutomaticBackups(directory, keep: 7);

    final names = directory
        .listSync()
        .whereType<File>()
        .map((file) => file.uri.pathSegments.last)
        .toList();
    expect(
      names.where((name) => name.startsWith(LocalDataService.autoBackupPrefix)),
      hasLength(7),
    );
    expect(manual.existsSync(), isTrue);
  });
}
