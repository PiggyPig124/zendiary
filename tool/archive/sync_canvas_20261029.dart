import 'dart:io';

import 'package:hive/hive.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/services/today_list_service.dart';

Map<String, dynamic> record(Box box, String id) {
  final raw = box.get(id);
  if (raw is! Map) throw StateError('缺少预期记录：$id');
  return raw.map((key, value) => MapEntry(key.toString(), value));
}

Future<void> editNote(Box notes, String id, Map<String, String> replacements,
    String update) async {
  final value = record(notes, id);
  var text = value['content'] as String;
  for (final replacement in replacements.entries) {
    text = text.replaceAll(replacement.key, replacement.value);
  }
  if (!text.contains(update)) text = '$text\n\n$update';
  if (text == value['content']) return;
  value['content'] = text;
  value['updatedAt'] = DateTime.now().toIso8601String();
  await notes.put(id, value);
}

Future<void> main(List<String> args) async {
  if (args.isEmpty) throw ArgumentError('需要 ZenDiary 数据目录');
  final verifyOnly = args.contains('--verify');
  Hive.init(Directory(args.first).absolute.path);
  final todos = await Hive.openBox('todo_box_v2');
  final notes = await Hive.openBox('note_box_v2');
  final rules = await Hive.openBox('reminder_rule_box_v2');
  try {
    const caseId = 'canvas-2026a-cb2100-case-part1';
    const reportId = 'canvas-2026a-cs2613-seminar-report3';
    if (!verifyOnly) {
      final caseStudy = record(todos, caseId);
      caseStudy.addAll({
        'title': '[CB2100] Individual Case Study — Part I',
        // This is a preparation assignment: preserve visibility before the
        // submission portal opens. The exact portal opening is in its linked
        // reminder and notes, rather than using opensAt to hide the preparation.
        'taskKind': 'preparation',
        'opensAt': null,
        'attentionDate': '2026-10-24',
        'attentionConfirmed': true,
        'deadline': '2026-11-13T23:59:00',
        'tags': ['CB2100', '案例分析', 'Canvas'],
        'subNotes': [
          'Part I 为 Ratios Calculation（比率计算）；课程占比 5%，Canvas 提交入口显示满分 20 分。',
          '正式提交窗口：2026-10-31 09:00 至 2026-11-13 23:59；Canvas Quiz，无限时，允许 3 次尝试。',
          '按你的偏好在开放前一周（10 月 24 日）开始关注；这条准备型待办持续保留至勾选完成，开放时另作一次普通提醒。',
          '来源：https://canvas.cityu.edu.hk/courses/70379/quizzes/100772',
        ],
      });
      await todos.put(caseId, caseStudy);

      final weekly6 = record(todos, 'canvas-2026a-cb2100-weekly-ch6');
      weekly6['deadline'] = '2026-10-31T23:59:00';
      weekly6['isCompleted'] = true;
      // Pearson shows the score, but this page does not expose a completion
      // timestamp. Preserve an existing timestamp rather than inventing one.
      weekly6['subNotes'] = [
        '2026-10-29 Pearson MyLab 实际作业列表核对：第 6 次周作业（10 月 25 日开始）截止 10 月 31 日 23:59。',
        'Gradebook Score 显示 100%，已按课程要求完成；实际完成时刻本次未核对。',
        '来源：https://mylab.pearson.com/Student/DoAssignments.aspx?view=all',
      ];
      await todos.put('canvas-2026a-cb2100-weekly-ch6', weekly6);
      for (final entry in rules.toMap().entries) {
        if (entry.value is! Map) continue;
        final raw = entry.value as Map;
        if (raw['targetType'] != 'todo' ||
            raw['targetId'] != 'canvas-2026a-cb2100-weekly-ch6') {
          continue;
        }
        final rule = raw.map((key, value) => MapEntry(key.toString(), value));
        rule['status'] = 'archived';
        rule['archivedByCompletion'] = true;
        rule['updatedAt'] = DateTime.now().toIso8601String();
        await rules.put(entry.key, rule);
      }

      final reminderId = 'todo-opening-$caseId';
      if (!rules.containsKey(reminderId)) {
        final opening = record(rules, 'todo-opening-canvas-2026a-cb2100-weekly-ch6');
        opening.addAll({
          'id': reminderId,
          'title': '[CB2100] Case Study Part I 提交入口已开放',
          'targetType': 'todo',
          'targetId': caseId,
          'anchorTime': '2026-10-31T09:00:00',
          'advanceMinutes': [0],
          'status': caseStudy['isCompleted'] == true ? 'archived' : 'active',
          'archivedByCompletion': caseStudy['isCompleted'] == true,
          'requiresConfirmation': false,
          'createdAt': DateTime.now().toIso8601String(),
          'updatedAt': DateTime.now().toIso8601String(),
          'note': '开放提醒',
        });
        await rules.put(reminderId, opening);
      }

      if (!todos.containsKey(reportId)) {
        final report = record(todos, 'canvas-2026a-cs2613-seminar-report2');
        report.addAll({
          'id': reportId,
          'title': '[CS2613] Seminar 3 反思报告 · 数字取证',
          'createdAt': DateTime.now().toIso8601String(),
          'isCompleted': false,
          'completedAt': null,
          'isArchived': false,
          'opensAt': '2026-11-20T00:00:00',
          'taskKind': 'timed',
          'attentionDate': '2026-11-20',
          'attentionConfirmed': true,
          'deadline': '2026-12-24T23:59:00',
          'scheduledAt': null,
          'sourceEntryId': null,
          'subNotes': [
            '主题：Digital Forensic Investigation and Response。Canvas 作业满分 100 分。',
            '2026-11-20 00:00 开放，2026-12-24 23:59 正式截止；入口开放至 12 月 31 日 23:59，后者不等同正式截止。',
            '第三场 Seminar 的准确上课日期和时段尚未在本次检查的公告中公布；不要把报告开放日期当作上课日期。',
            '来源：https://canvas.cityu.edu.hk/courses/70547/assignments/324873',
          ],
        });
        await todos.put(reportId, report);
      }

      final report2 = record(todos, 'canvas-2026a-cs2613-seminar-report2');
      final report2Notes = List<dynamic>.from(report2['subNotes'] as List? ?? []);
      const report2Requirement = '已开放的作业页要求：至少 400 词，提交 docx 或 pdf；说明学到的内容、最受启发之处及原因、企业 AI 的未来趋势与挑战。扩展阅读为选做；须有现场签到记录。';
      if (!report2Notes.contains(report2Requirement)) report2Notes.add(report2Requirement);
      report2['subNotes'] = report2Notes;
      await todos.put('canvas-2026a-cs2613-seminar-report2', report2);

      await editNote(notes, 'canvas-2026a-note-cb2100', {
        '- Individual Case Study：Week 9 或之前发布；Part I 在 Week 11 前、Part II 在 Week 13 前提交，精确时间待公布。':
            '- Individual Case Study Part I：Canvas Quiz 于 10 月 31 日 09:00 开放、11 月 13 日 23:59 截止；允许 3 次尝试，无限时。Part II 精确开放及截止时间仍待发布。',
      }, '2026-10-29 Canvas 与 Pearson 复核\n- Part I：Ratios Calculation，提交窗口已确认；提前一周开始关注，10 月 31 日 09:00 普通开放提醒。\n- Part II 本次未见提交入口；保留待确认标记。\n- Pearson 第 6 次周作业：10 月 31 日 23:59 截止，当前 Gradebook Score 为 100%，已同步完成状态。Pearson 本次只列出第 1–6 次周作业，后续尚未发布。\n来源：https://canvas.cityu.edu.hk/courses/70379/quizzes/100772\nhttps://mylab.pearson.com/Student/DoAssignments.aspx?view=all');
      await editNote(notes, 'canvas-2026a-note-cs2613', {
        '- Semester A 第三场研讨会尚未公布。':
            '- Semester A 第三场报告主题与截止时间已公布：Digital Forensic Investigation and Response，11 月 20 日开放、12 月 24 日 23:59 截止；Seminar 的准确上课时段仍待公布。',
      }, '2026-10-29 Canvas 复核\n- 第三场反思报告已单独录入待办，11 月 20 日开放、12 月 24 日 23:59 截止。未推定 Seminar 上课日期。\n- 第二场报告要求至少 400 词、docx/pdf；11 月 22 日 23:59 截止未变。\n来源：https://canvas.cityu.edu.hk/courses/70547/assignments/324873');
      await editNote(notes, '66ae11c1-8d80-49ae-ad34-7976f1f8cb40', {
        '- **Individual Case Study**：Week 9 或之前发布；Part I 预计 Week 11 前、Part II 预计 Week 13 前提交，准确发布时间及截止时间待 Canvas 公布。':
            '- **Individual Case Study Part II**：精确开放与截止时间仍待 Canvas 公布；Part I 提交窗口已确认并移出待确认项（10 月 31 日 09:00–11 月 13 日 23:59）。',
        '- 作业、测验及期中/期末考试的日期和时间尚未发布；Canvas 表示其余安排在 Lecture 说明。':
            '- **Quiz 3、Group Project 进一步安排及期末考试**：本次未见新的具体日期公告；期中已确认在 10 月 12 日举行。',
        '- **9 月 25 日研讨会**：当前按个人课表预留的周五 17:00–18:50 记录；若 Canvas 公布不同的准确时段，以 Canvas 为准。\n- **其余两场 Semester A 研讨会**：日期、时间、主题和地点待公布。':
            '- **Semester A 第三场 Seminar**：报告主题已确定为 Digital Forensic Investigation and Response；准确上课日期、时间和地点仍待公布。对应报告开放与截止日期已录入待办。',
      }, '2026-10-29 复核：已确认的日期同步至课程笔记和待办；未把作业入口开放日推定为 Seminar 上课日。');
    }

    final caseStudy = TodoTask.fromJson(record(todos, caseId));
    final report = TodoTask.fromJson(record(todos, reportId));
    if (caseStudy.validationMessage != null || report.validationMessage != null ||
        caseStudy.attentionDate != DateTime(2026, 10, 24) ||
        caseStudy.deadline != DateTime(2026, 11, 13, 23, 59) ||
        report.opensAt != DateTime(2026, 11, 20) ||
        report.deadline != DateTime(2026, 12, 24, 23, 59)) {
      throw StateError('日期或待办字段核对失败');
    }
    final projected = TodayListService.build(todos: [caseStudy.copyWith(isCompleted: false)], now: DateTime(2026, 10, 29, 12));
    if (!projected.actionable.any((todo) => todo.id == caseId)) {
      throw StateError('Case Study 准备待办未在开放前显示');
    }
    final opening = ReminderRule.fromJson(record(rules, 'todo-opening-$caseId'));
    if (opening.anchorTime != DateTime(2026, 10, 31, 9) ||
        opening.advanceMinutes.single != 0 || opening.requiresConfirmation) {
      throw StateError('Case Study 开放提醒核对失败');
    }
    final weekly6 = record(todos, 'canvas-2026a-cb2100-weekly-ch6');
    if (weekly6['isCompleted'] != true ||
        DateTime.parse(weekly6['deadline'] as String) != DateTime(2026, 10, 31, 23, 59)) {
      throw StateError('Pearson 第 6 次周作业状态核对失败');
    }
    for (final box in [todos, notes, rules]) { await box.flush(); }
    stdout.writeln(verifyOnly ? '正式数据核对通过' : '2026-10-29 Canvas 更新写入并核对通过');
  } finally {
    await Hive.close();
  }
}
