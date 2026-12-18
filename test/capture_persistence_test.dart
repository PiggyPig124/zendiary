import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/providers/app_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ProviderContainer container;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('zen-capture-write-');
    Hive.init(directory.path);
    await Hive.openBox(DBService.diaryBoxName);
    await Hive.openBox(DBService.settingsBoxName);
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test('failed capture write propagates and leaves no phantom entry', () async {
    final notifier = container.read(allEntriesProvider.notifier);
    final before = container.read(allEntriesProvider);
    await Hive.box(DBService.diaryBoxName).close();

    await expectLater(notifier.addEntry('今天的心情很平静'), throwsA(isA<HiveError>()));
    expect(container.read(allEntriesProvider), before);
  });

  test(
    'capture result retains original text after reopening the store',
    () async {
      const original = '窗外的云很好看';
      final result = await container
          .read(allEntriesProvider.notifier)
          .addEntry(original);
      expect(result.entryId, isNotNull);
      container.dispose();
      await Hive.box(DBService.diaryBoxName).close();
      await Hive.openBox(DBService.diaryBoxName);
      container = ProviderContainer();

      final restored = container.read(allEntriesProvider).single;
      expect(restored.id, result.entryId);
      expect(restored.content, original);
    },
  );
}
