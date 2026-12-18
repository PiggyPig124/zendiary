import 'dart:convert';
import 'dart:io';
import 'package:hive/hive.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/models/reminder_rule.dart';

/// Synthetic data only. Never opens the installed desktop profile.
Future<void> main(List<String> args) async {
  if (args.length != 1) {
    throw ArgumentError('Provide an isolated fixture directory');
  }
  final directory = Directory(args.single).absolute;
  await directory.create(recursive: true);
  Hive.init(directory.path);
  final now = DateTime.now();
  final todos = await Hive.openBox('todo_box_v2');
  final rules = await Hive.openBox('reminder_rule_box_v2');
  for (var i = 0; i < 10; i++) {
    final course = i.isEven ? 'DEMO101' : 'DEMO102';
    final task = TodoTask(
      id: 'context-trial-$i',
      title: '演示数据 · [$course] ${i == 0 ? '示例作业' : '示例事项 ${i + 1}'}',
      createdAt: now,
      deadline: i == 8
          ? now.subtract(const Duration(days: 1))
          : now.add(Duration(days: i + 1)),
      attentionDate: i == 9 ? now.add(const Duration(days: 10)) : null,
      opensAt: i == 7 ? now.add(const Duration(days: 2)) : null,
      context: TaskContext(
        course: course,
        informationStatus: i.isEven
            ? InformationStatus.tentative
            : InformationStatus.unverified,
        sourceUrl: 'https://example.com/course',
        sourceNote: '仅用于界面测试，不代表真实课程安排。',
        progress: i == 0 ? '已完成第 1–3 题' : '',
        nextStep: i == 0 ? '检查第 3 题的计算' : '',
        resources: i == 0 ? ['https://example.com/lecture.pdf'] : [],
      ),
    );
    await todos.put(task.id, task.toJson());
  }
  final reminder = ReminderRule(
    id: 'android15-trial',
    title: 'ZenDiary Android 15 后台提醒测试',
    targetType: 'standalone',
    anchorTime: now.add(const Duration(minutes: 3)),
    advanceMinutes: [0],
    note: '仅用于独立实例提醒测试',
  );
  await rules.put(reminder.id, reminder.toJson());
  final payload = {
    'app': 'ZenDiary',
    'exportedAt': now.toIso8601String(),
    'boxes': {
      'todo_box_v2': todos.toMap().map((k, v) => MapEntry(k.toString(), v)),
      'reminder_rule_box_v2': rules.toMap().map(
        (k, v) => MapEntry(k.toString(), v),
      ),
      'diary_box_v2': <String, dynamic>{},
      'note_box_v2': <String, dynamic>{},
      'settings_box': <String, dynamic>{},
    },
  };
  await File(
    '${directory.path}/student-context-trial.json',
  ).writeAsString(jsonEncode(payload));
  stdout.writeln(
    'Synthetic fixture saved; notification time ${reminder.anchorTime}',
  );
  await Hive.close();
}
