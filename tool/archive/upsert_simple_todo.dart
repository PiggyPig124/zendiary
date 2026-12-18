import 'dart:io';

import 'package:hive/hive.dart';
import 'package:zendiary/models/todo_task.dart';

const _todoBoxName = 'todo_box_v2';

Future<void> main(List<String> arguments) async {
  if (arguments.length < 4 || arguments.length > 5) {
    stderr.writeln(
      '用法: dart run tool/upsert_simple_todo.dart '
      '<数据目录> <待办 ID> <标题> <开始关注日 YYYY-MM-DD> [截止时间 ISO8601]',
    );
    exitCode = 64;
    return;
  }

  final dataDirectory = Directory(arguments[0]).absolute;
  final id = arguments[1].trim();
  final title = arguments[2].trim();
  final attentionDate = DateTime.tryParse(arguments[3]);
  final deadline = arguments.length == 5
      ? DateTime.tryParse(arguments[4])
      : null;
  if (!await dataDirectory.exists() ||
      id.isEmpty ||
      title.isEmpty ||
      attentionDate == null ||
      (arguments.length == 5 && deadline == null)) {
    throw const FormatException('待办参数无效');
  }

  Hive.init(dataDirectory.path);
  final box = await Hive.openBox(_todoBoxName);
  try {
    final raw = box.get(id);
    final existing = raw is Map ? TodoTask.fromJson(raw) : null;
    final todo = TodoTask(
      id: id,
      title: title,
      createdAt: existing?.createdAt ?? DateTime.now(),
      isCompleted: existing?.isCompleted ?? false,
      subNotes: const ['教授回信要求在 2026 年 9 月末发送跟进邮件。'],
      priority: 'A',
      category: 'communication',
      attentionDate: attentionDate,
      attentionConfirmed: true,
      deadline: deadline,
      tags: const ['教授', '邮件', '跟进'],
      monthVisibility: true,
      isArchived: existing?.isArchived ?? false,
    );
    await box.put(id, todo.toJson());
    stdout.writeln('已保存：$title');
    stdout.writeln('开始关注：${attentionDate.toIso8601String()}');
    if (deadline != null) {
      stdout.writeln('截止：${deadline.toIso8601String()}');
    }
  } finally {
    await box.close();
    await Hive.close();
  }
}
