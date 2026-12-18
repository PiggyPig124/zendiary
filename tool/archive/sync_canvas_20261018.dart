import 'dart:io';

import 'package:hive/hive.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/services/recurrence_service.dart';

const cancellations = {
  'aims-2026a-rule-cs2115-c01': '2026-10-19',
  'aims-2026a-rule-cs2115-t01': '2026-10-20',
  'aims-2026a-rule-cs2310-c01': '2026-10-23',
  'aims-2026a-rule-cs2310-l01': '2026-10-23',
};

Map<String, dynamic> record(Box box, String id) {
  final raw = box.get(id);
  if (raw is! Map) throw StateError('缺少记录：$id');
  return raw.map((key, value) => MapEntry(key.toString(), value));
}

Future<void> appendNote(Box notes, String id, String text) async {
  final note = record(notes, id);
  final content = note['content'] as String;
  if (content.contains(text)) return;
  note['content'] = '$content\n\n$text';
  note['updatedAt'] = DateTime.now().toIso8601String();
  await notes.put(id, note);
}

Future<void> main(List<String> args) async {
  if (args.length != 1 && args.length != 2) {
    throw ArgumentError('用法：sync_canvas_20261018.dart <数据目录> [--verify]');
  }
  final verifyOnly = args.contains('--verify');
  Hive.init(Directory(args.first).absolute.path);
  final rules = await Hive.openBox('reminder_rule_box_v2');
  final todos = await Hive.openBox('todo_box_v2');
  final notes = await Hive.openBox('note_box_v2');
  final events = await Hive.openBox('diary_box_v2');
  try {
    if (!verifyOnly) {
      for (final cancellation in cancellations.entries) {
        final rule = record(rules, cancellation.key);
        final dates = List<dynamic>.from(rule['skipDates'] as List? ?? []);
        if (!dates.any((value) => value.toString().startsWith(cancellation.value))) {
          dates.add(cancellation.value);
          rule['skipDates'] = dates;
          rule['updatedAt'] = DateTime.now().toIso8601String();
          await rules.put(cancellation.key, rule);
        }
      }

      final quiz7 = record(todos, 'canvas-2026a-cs2310-equiz7');
      quiz7.addAll({
        'opensAt': '2026-10-16T12:00:00',
        'attentionDate': '2026-10-16',
        'attentionConfirmed': true,
        'taskKind': 'timed',
        'deadline': '2026-11-05T23:59:00',
        'subNotes': [
          'E-Quiz 系统已提前开放：2026-10-16 12:00 至 2026-11-05 23:59。主题为 Sequence Containers。',
          '2026-10-18 检查封面时显示 Attempt quiz，尚未开始作答。',
          'CE-Quiz 7 仍在 11 月 6 日 Lab 内完成，不新增独立提醒。',
          '来源：https://dive.cs.cityu.edu.hk/cs2310-26a/mod/quiz/view.php?id=787',
        ],
      });
      await todos.put('canvas-2026a-cs2310-equiz7', quiz7);

      final weekly5 = record(todos, 'canvas-2026a-cb2100-weekly-ch5');
      weekly5['deadline'] = '2026-10-24T23:59:00';
      weekly5['subNotes'] = [
        '2026-10-18 复核：Canvas 的 Online Weekly Assignment 5 截止日期现为 10 月 24 日 23:59，与原课程安排表一致。',
        '开放时间仍为 10 月 11 日 00:00。已保留原有完成状态。',
        'MyLab 周作业需完成至 100%；系统记录最近一次成绩。',
        '来源：https://canvas.cityu.edu.hk/courses/70379/assignments/337486',
      ];
      await todos.put('canvas-2026a-cb2100-weekly-ch5', weekly5);

      final report1 = record(todos, 'canvas-2026a-cs2613-seminar-report1');
      final reportNotes = List<dynamic>.from(report1['subNotes'] as List? ?? []);
      const reportRequirement = 'Canvas 作业要求：至少 400 词；说明学到的内容、最受启发之处及原因、软件工程未来趋势与挑战及如何与 AI 工具共处；扩展阅读为选做。接受 docx 或 pdf。';
      if (!reportNotes.contains(reportRequirement)) reportNotes.add(reportRequirement);
      report1['subNotes'] = reportNotes;
      await todos.put('canvas-2026a-cs2613-seminar-report1', report1);

      final cbNote = record(notes, 'canvas-2026a-note-cb2100');
      cbNote['content'] = (cbNote['content'] as String).replaceAll(
        '- 第 5 次周作业：Canvas 页面写 10 月 11 日开放、10 月 17 日 23:59 截止；早期课程安排表写 Chapter 5 截止 10 月 24 日，两处不一致，先按较早日期安排并等待 Pearson 确认。',
        '- 第 5 次周作业：10 月 11 日开放、10 月 24 日 23:59 截止；2026-10-18 Canvas 已改正为与课程安排表一致的日期。',
      );
      cbNote['updatedAt'] = DateTime.now().toIso8601String();
      await notes.put('canvas-2026a-note-cb2100', cbNote);

      await appendNote(notes, 'canvas-2026a-note-cs2115',
          '2026-10-18 Canvas 复核\n- 10 月 16 日公告确认 Week 8 无 Lecture 和 Tutorial：10 月 19 日 Lecture、10 月 20 日 Tutorial 均取消，Week 9 恢复。\n- 本次未见 Quiz 3、Group Project 或期末考试的新具体日期。\n来源：https://canvas.cityu.edu.hk/courses/70493/discussion_topics/640326');
      await appendNote(notes, 'canvas-2026a-note-cs2310',
          '2026-10-18 E-Quiz 系统复核\n- 10 月 23 日 Lecture 和 Lab 取消；10 月 30 日按原课表恢复，Lab 是复习课。\n- E-Quiz 7 提前到 10 月 16 日 12:00 开放，11 月 5 日 23:59 截止；CE-Quiz 7 仍为 11 月 6 日 Lab 内。\n- E-Quiz 6 封面显示已完成；Midterm 仍为 10 月 31 日 18:30–19:45，YEUNG B7520。\n来源：https://dive.cs.cityu.edu.hk/cs2310-26a/mod/forum/discuss.php?d=43');
      await appendNote(notes, 'canvas-2026a-note-cs2613',
          '2026-10-18 Canvas 复核\n- 10 月 23 日 17:00 的第二场 Seminar（YEUNG LT-1）及报告截止时间未变；第三场日期仍未见公布。\n- 第一场反思报告 10 月 25 日 23:59 截止，至少 400 词，接受 docx/pdf；须有现场签到记录。\n来源：https://canvas.cityu.edu.hk/courses/70547/assignments/324876');
      await appendNote(notes, 'canvas-2026a-note-ge2262',
          '2026-10-18 Canvas 复核\n- Quiz 2 提交页已显示提交详情；ZenDiary 中原有 Quiz 2 及复习待办均已勾选完成，保持原状态。\n- Assignment 1 参考答案已于 10 月 13 日公布，可按需查阅。\n- Quiz 3、Assignment 2、Quiz 4 原公布日期未变；本次未见期末考试具体日期的新公告。\n来源：https://canvas.cityu.edu.hk/courses/70093/announcements');
      await appendNote(notes, 'aims-2026a-personal-timetable',
          '2026-10-18 Canvas 停课更新\n- CS2115：10 月 19 日 Lecture、10 月 20 日 Tutorial 取消，Week 9 恢复。\n- CS2310：10 月 23 日 Lecture、Lab 取消，10 月 30 日恢复，Lab 为复习课。\n- CS2613：10 月 23 日 17:00 第二场 Seminar 仍照常在 YEUNG LT-1 举行。');
    }

    // Verify with the same recurrence calculation used by timelines and toasts.
    for (final cancellation in cancellations.entries) {
      final rule = ReminderRule.fromJson(record(rules, cancellation.key));
      final day = DateTime.parse(cancellation.value);
      final canceled = RecurrenceService.occurrencesBetween(
        rule, day, day.add(const Duration(hours: 23, minutes: 59)),
        includeCompleted: true,
      );
      final next = day.add(const Duration(days: 7));
      final resumed = RecurrenceService.occurrencesBetween(
        rule, next, next.add(const Duration(hours: 23, minutes: 59)),
        includeCompleted: true,
      );
      if (canceled.isNotEmpty || resumed.length != 1) {
        throw StateError('停课或恢复规则核对失败：${cancellation.key}');
      }
      stdout.writeln('已核对停课并保留下一周：${cancellation.key}');
    }
    final quiz7 = record(todos, 'canvas-2026a-cs2310-equiz7');
    if (quiz7['attentionDate'] != '2026-10-16' ||
        DateTime.parse(quiz7['opensAt'] as String) != DateTime(2026, 10, 16, 12)) {
      throw StateError('E-Quiz 7 开放时间核对失败');
    }
    final weekly5 = record(todos, 'canvas-2026a-cb2100-weekly-ch5');
    if (DateTime.parse(weekly5['deadline'] as String) != DateTime(2026, 10, 24, 23, 59)) {
      throw StateError('CB2100 第 5 次周作业截止时间核对失败');
    }
    final seminar = record(events, 'canvas-2026a-cs2613-seminar-20261023');
    final seminarReminder = record(rules, 'canvas-2026a-cs2613-seminar-20261023-reminder');
    if (DateTime.parse(seminar['eventTime'] as String) != DateTime(2026, 10, 23, 17) ||
        seminarReminder['status'] != 'active' ||
        (seminarReminder['advanceMinutes'] as List).single != 10) {
      throw StateError('CS2613 研讨会或提醒核对失败');
    }
    for (final box in [rules, todos, notes, events]) {
      await box.flush();
    }
    stdout.writeln(verifyOnly ? '正式数据核对通过' : '2026-10-18 Canvas 更新写入并核对通过');
  } finally {
    await Hive.close();
  }
}
