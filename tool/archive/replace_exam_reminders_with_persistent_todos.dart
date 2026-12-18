import 'dart:io';

import 'package:hive/hive.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';

const _todoBoxName = 'todo_box_v2';
const _reminderRuleBoxName = 'reminder_rule_box_v2';

const _exams = [
  _ExamSpec(
    course: 'CB2100',
    eventTitle: 'Mid-term Test',
    eventId: 'canvas-2026a-cb2100-midterm',
    reminderRuleId: 'canvas-2026a-cb2100-midterm-reminder',
    todoId: 'exam-prep-2026a-cb2100-midterm',
    examAt: '2026-10-11T10:00:00',
    detail: '闭卷；覆盖第 1–4 周 / Chapters 1–4。',
  ),
  _ExamSpec(
    course: 'CS2115',
    eventTitle: 'Midterm（课堂内）',
    eventId: 'aims-2026a-cs2115-c01',
    reminderRuleId: 'canvas-2026a-cs2115-midterm-reminder',
    todoId: 'exam-prep-2026a-cs2115-midterm',
    examAt: '2026-10-12T12:00:00',
    detail: '闭卷；仅可使用 CityU 批准型号的计算器。',
  ),
  _ExamSpec(
    course: 'CS2310',
    eventTitle: 'Midterm Quiz',
    eventId: 'canvas-2026a-cs2310-midterm',
    reminderRuleId: 'canvas-2026a-cs2310-midterm-reminder',
    todoId: 'exam-prep-2026a-cs2310-midterm',
    examAt: '2026-10-31T18:30:00',
    detail: '闭卷；使用考场电脑与 Safe Exam Browser。',
  ),
];

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stderr.writeln(
      '用法: dart run tool/replace_exam_reminders_with_persistent_todos.dart '
      '<数据目录>',
    );
    exitCode = 64;
    return;
  }

  final dataDirectory = Directory(arguments.single).absolute;
  if (!await dataDirectory.exists()) {
    throw FileSystemException('数据目录不存在', dataDirectory.path);
  }

  Hive.init(dataDirectory.path);
  final todoBox = await Hive.openBox(_todoBoxName);
  final ruleBox = await Hive.openBox(_reminderRuleBoxName);
  try {
    for (final exam in _exams) {
      final rawRule = ruleBox.get(exam.reminderRuleId);
      if (rawRule is! Map) {
        throw StateError('找不到考试提醒：${exam.reminderRuleId}');
      }
      final existingRule = ReminderRule.fromJson(rawRule);
      if (existingRule.targetType != 'event' ||
          existingRule.targetId != exam.eventId) {
        throw StateError('考试提醒目标不匹配：${exam.reminderRuleId}');
      }

      final examAt = DateTime.parse(exam.examAt);
      final attentionDate = examAt.subtract(const Duration(days: 14));
      final rawTodo = todoBox.get(exam.todoId);
      final existingTodo = rawTodo is Map ? TodoTask.fromJson(rawTodo) : null;
      final todo = TodoTask(
        id: exam.todoId,
        title: '[${exam.course}] 复习 ${exam.eventTitle}',
        createdAt: existingTodo?.createdAt ?? DateTime.now(),
        isCompleted: existingTodo?.isCompleted ?? false,
        completedAt: existingTodo?.completedAt,
        subNotes: [
          '${exam.course} 考试时间：${exam.examAt.replaceFirst('T', ' ')}。',
          exam.detail,
          '从考前 14 天开始持续显示；完成复习后可手动勾选。',
        ],
        priority: 'A',
        category: 'study',
        taskKind: TaskKind.preparation,
        attentionDate: attentionDate,
        attentionConfirmed: true,
        deadline: examAt,
        tags: [exam.course, '考试', '复习'],
        monthVisibility: true,
        isArchived: existingTodo?.isArchived ?? false,
      );
      final issue = todo.validationMessage;
      if (issue != null) throw StateError('${todo.title}：$issue');

      await todoBox.put(todo.id, todo.toJson());
      await ruleBox.put(
        existingRule.id,
        existingRule.copyWith(
          status: 'disabled',
          disturbanceLevel: 'normal',
          note: '已改为考前 14 天持续待办',
        ).toJson(),
      );

      stdout.writeln(
        '${exam.course}：${attentionDate.toIso8601String().split('T').first} '
        '开始显示，持续到 ${exam.examAt}；原强提醒已停用。',
      );
    }
  } finally {
    await todoBox.close();
    await ruleBox.close();
    await Hive.close();
  }
}

class _ExamSpec {
  final String course;
  final String eventTitle;
  final String eventId;
  final String reminderRuleId;
  final String todoId;
  final String examAt;
  final String detail;

  const _ExamSpec({
    required this.course,
    required this.eventTitle,
    required this.eventId,
    required this.reminderRuleId,
    required this.todoId,
    required this.examAt,
    required this.detail,
  });
}
