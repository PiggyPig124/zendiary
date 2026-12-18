import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import '../tool/archive/clear_unrequested_meal_schedule.dart' as repair;

void main() {
  test(
    'one-time correction preserves every field except reported schedule',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'zen-meal-repair-',
      );
      addTearDown(() async {
        await Hive.close();
        await directory.delete(recursive: true);
      });
      Hive.init(directory.path);
      var box = await Hive.openBox('todo_box_v2');
      const id = 'fbe113cb-6df4-43cc-a9b8-c952c713a8d8';
      final original = <String, dynamic>{
        'id': id,
        'title': '吃饭',
        'scheduledAt': '2026-09-21T11:00:00.000',
        'estimatedMinutes': null,
        'isCompleted': false,
        'tags': ['保留'],
      };
      await box.put(id, original);
      await box.put('other', {
        'title': '另一个待办',
        'scheduledAt': '2026-09-21T12:00:00.000',
      });
      await Hive.close();
      await repair.main([directory.path]);
      Hive.init(directory.path);
      box = await Hive.openBox('todo_box_v2');
      expect(box.get(id), {...original, 'scheduledAt': null});
      expect(box.get('other'), {
        'title': '另一个待办',
        'scheduledAt': '2026-09-21T12:00:00.000',
      });
      await Hive.close();
      await repair.main([directory.path]);
    },
  );
}
