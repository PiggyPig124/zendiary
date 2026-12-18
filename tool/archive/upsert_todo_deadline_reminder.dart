import 'dart:io';

import 'package:hive/hive.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';

const _todoBoxName = 'todo_box_v2';
const _reminderRuleBoxName = 'reminder_rule_box_v2';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 3) {
    stderr.writeln(
      '用法: dart run tool/upsert_todo_deadline_reminder.dart '
      '<数据目录> <待办 ID> <提前分钟数>',
    );
    exitCode = 64;
    return;
  }

  final dataDirectory = Directory(arguments[0]).absolute;
  final todoId = arguments[1].trim();
  final advance = int.tryParse(arguments[2]);
  if (!await dataDirectory.exists() ||
      todoId.isEmpty ||
      advance == null ||
      advance < 0) {
    throw const FormatException('数据目录、待办 ID 或提前分钟数无效');
  }

  Hive.init(dataDirectory.path);
  final todoBox = await Hive.openBox(_todoBoxName);
  final ruleBox = await Hive.openBox(_reminderRuleBoxName);
  try {
    final rawTodo = todoBox.get(todoId);
    if (rawTodo is! Map) throw StateError('找不到待办：$todoId');
    final todo = TodoTask.fromJson(rawTodo);
    if (todo.deadline == null) throw StateError('待办没有截止时间：$todoId');

    ReminderRule? existing;
    for (final value in ruleBox.values) {
      if (value is! Map) continue;
      final candidate = ReminderRule.fromJson(value);
      final isDeadlineRole =
          candidate.targetType == 'todo' &&
          candidate.targetId == todoId &&
          candidate.note != '事项提醒' &&
          candidate.note != '开放提醒' &&
          candidate.scheduleType == 'once';
      if (isDeadlineRole) {
        existing = candidate;
        break;
      }
    }

    final rule = existing == null
        ? ReminderRule(
            id: 'todo-deadline-$todoId',
            title: todo.title,
            targetType: 'todo',
            targetId: todo.id,
            category: todo.category,
            importance: todo.priority == 'A' ? 'important' : 'normal',
            anchorTime: todo.deadline,
            advanceMinutes: [advance],
            status: 'active',
            note: '截止提醒',
          )
        : existing.copyWith(
            title: todo.title,
            anchorTime: todo.deadline,
            advanceMinutes: [advance],
            status: 'active',
            requiresConfirmation: false,
            archivedByCompletion: false,
            note: '截止提醒',
          );
    await ruleBox.put(rule.id, rule.toJson());
    stdout.writeln('${todo.title}：截止前 ${advance ~/ 1440} 天提醒');
  } finally {
    await todoBox.close();
    await ruleBox.close();
    await Hive.close();
  }
}
