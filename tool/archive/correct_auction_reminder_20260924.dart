import 'dart:io';

import 'package:hive/hive.dart';
import 'package:zendiary/models/reminder_rule.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) throw const FormatException('需要数据目录');
  Hive.init(Directory(args.single).absolute.path);
  final box = await Hive.openBox('reminder_rule_box_v2');
  try {
    final matches = <ReminderRule>[];
    for (final value in box.values) {
      if (value is! Map) continue;
      final rule = ReminderRule.fromJson(value);
      if (rule.targetType == 'standalone' &&
          rule.title.contains('集合竞价价格') &&
          rule.anchorTime == DateTime(2026, 9, 24, 9, 39)) {
        matches.add(rule);
      }
    }
    if (matches.length != 1) {
      throw StateError('预期找到一条 09:39 的集合竞价提醒，实际找到 ${matches.length} 条');
    }
    final old = matches.single;
    await box.put(
      old.id,
      old.copyWith(
        anchorTime: DateTime(2026, 9, 24, 9, 25),
        advanceMinutes: const [0],
      ).toJson(),
    );
    stdout.writeln('${old.title}: 09:39 → 09:25, id=${old.id}');
  } finally {
    await box.close();
    await Hive.close();
  }
}
