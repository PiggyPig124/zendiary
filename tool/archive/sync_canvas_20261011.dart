import 'dart:io';

import 'package:hive/hive.dart';

const _eventBox = 'diary_box_v2';
const _todoBox = 'todo_box_v2';
const _noteBox = 'note_box_v2';
const _ruleBox = 'reminder_rule_box_v2';

Map<String, dynamic> _existing(Box box, String id) {
  final value = box.get(id);
  if (value is! Map) throw StateError('缺少预期记录：$id');
  return value.map((key, value) => MapEntry(key.toString(), value));
}

Future<void> _updateNote(
  Box box,
  String id,
  String oldText,
  String newText,
) async {
  final note = _existing(box, id);
  final content = note['content'] as String;
  if (content.contains(newText)) return;
  if (!content.contains(oldText)) throw StateError('笔记原文已变化：$id');
  note['content'] = content.replaceFirst(oldText, newText);
  note['updatedAt'] = DateTime.now().toIso8601String();
  await box.put(id, note);
}

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('用法: dart tool/sync_canvas_20261011.dart <ZenDiary 数据目录>');
    exitCode = 64;
    return;
  }
  final directory = Directory(args.single).absolute;
  if (!await directory.exists()) {
    throw FileSystemException('数据目录不存在', directory.path);
  }
  Hive.init(directory.path);
  final events = await Hive.openBox(_eventBox);
  final todos = await Hive.openBox(_todoBox);
  final notes = await Hive.openBox(_noteBox);
  final rules = await Hive.openBox(_ruleBox);
  try {
    final now = DateTime.now().toIso8601String();

    // The second seminar has a confirmed start and venue, but no published end.
    const seminarId = 'canvas-2026a-cs2613-seminar-20261023';
    if (!events.containsKey(seminarId)) {
      final seminar = _existing(events, 'aims-2026a-cs2613-seminar-20260925');
      seminar.addAll({
        'id': seminarId,
        'content': '[CS2613] Seminar 2 · 亚洲企业 Agentic AI',
        'timestamp': now,
        'eventTime': '2026-10-23T17:00:00',
        'durationMinutes': null,
        'location': 'YEUNG LT-1',
        'aiSummary': '17:00 开始，结束时间尚未公布；带学生证现场签到，否则对应报告无效。',
        'tags': ['CS2613', 'Canvas', 'Seminar'],
        'isCompleted': false,
        'isArchived': false,
      });
      await events.put(seminarId, seminar);
    }

    const seminarReminderId = '$seminarId-reminder';
    if (!rules.containsKey(seminarReminderId)) {
      final reminder = _existing(
        rules,
        'aims-2026a-cs2613-seminar-20260925-reminder',
      );
      reminder.addAll({
        'id': seminarReminderId,
        'title': '[CS2613] Seminar 2 · 亚洲企业 Agentic AI',
        'targetType': 'event',
        'targetId': seminarId,
        'anchorTime': '2026-10-23T17:00:00',
        'advanceMinutes': [10],
        'status': 'active',
        'createdAt': now,
        'updatedAt': now,
        'note': '开始前 10 分钟提醒；带学生证签到',
      });
      await rules.put(seminarReminderId, reminder);
    }

    const reportId = 'canvas-2026a-cs2613-seminar-report2';
    if (!todos.containsKey(reportId)) {
      final report = _existing(todos, 'canvas-2026a-cs2613-seminar-report1');
      report.addAll({
        'id': reportId,
        'title': '[CS2613] Seminar 2 反思报告',
        'createdAt': now,
        'isCompleted': false,
        'subNotes': [
          '主题：From Strategy to Agents: How Enterprises in Asia Are Really Adopting AI。',
          '10 月 23 日 17:00 在 YEUNG LT-1 参加 Seminar；必须刷学生证签到，否则报告无效。',
          'Canvas 作业页：10 月 23 日 00:00 开放，11 月 22 日 23:59 截止。',
          '公告中的「11 月 1 日后不接受」与正式截止日期矛盾，迟交规则待老师澄清。',
        ],
        'opensAt': '2026-10-23T00:00:00',
        'attentionDate': '2026-10-23',
        'deadline': '2026-11-22T23:59:00',
        'isArchived': false,
      });
      await todos.put(reportId, report);
    }

    final midterm = _existing(events, 'canvas-2026a-cs2310-midterm');
    midterm['durationMinutes'] = 75;
    midterm['location'] = 'YEUNG B7520';
    midterm['aiSummary'] =
        '10 月 31 日 18:30–19:45；校内机房闭卷，使用机房电脑和 Safe Exam Browser。';
    await events.put('canvas-2026a-cs2310-midterm', midterm);

    final quiz6 = _existing(todos, 'canvas-2026a-cs2310-equiz6');
    quiz6['opensAt'] = '2026-10-09T12:00:00';
    quiz6['taskKind'] = 'timed';
    quiz6['subNotes'] = [
      '课程 E-Quiz 系统：10 月 9 日 12:00 开放，10 月 15 日 23:59 截止。',
      'CE-Quiz 6 则在 10 月 16 日 Lab 内完成，不另设独立提醒。',
    ];
    await todos.put('canvas-2026a-cs2310-equiz6', quiz6);

    final weekly5 = _existing(todos, 'canvas-2026a-cb2100-weekly-ch5');
    weekly5['deadline'] = '2026-10-17T23:59:00';
    weekly5['subNotes'] = [
      'Canvas 的 Online Weekly Assignment 5（10 月 11 日开始）显示 10 月 17 日 23:59 截止。',
      '早期课程安排表曾写 Chapter 5 截止 10 月 24 日，与本次 Canvas 作业页不一致；按较早日期安排，最终以 Pearson 作业页为准。',
      'MyLab 周作业需完成至 100%；系统记录最近一次成绩。',
    ];
    await todos.put('canvas-2026a-cb2100-weekly-ch5', weekly5);

    final geAssignment = _existing(todos, 'canvas-2026a-ge2262-assignment1');
    geAssignment['isCompleted'] = true;
    geAssignment['subNotes'] = [
      'Canvas 显示已于 2026-10-10 15:04 提交 PDF；正式截止 10 月 11 日 21:00。',
      '如重新提交，Canvas 只按最后一次提交版本评分。',
    ];
    await todos.put('canvas-2026a-ge2262-assignment1', geAssignment);

    final cs2115Rule = _existing(rules, 'aims-2026a-rule-cs2115-c01');
    final overrides = (cs2115Rule['overrides'] as List).map((value) {
      if (value is! Map || value['originalDate'] != '2026-10-12') return value;
      return {
        ...value.map((key, value) => MapEntry(key.toString(), value)),
        'newDurationMinutes': 120,
        'newLocation': 'BOC R4057',
        'note': 'Canvas 10 月 9 日公告确认：12:00–14:00，BOC R4057；闭卷，范围 Chapters 2–4 和 Chapter 5「Clock」之前。',
      };
    }).toList();
    cs2115Rule['overrides'] = overrides;
    await rules.put('aims-2026a-rule-cs2115-c01', cs2115Rule);

    await _updateNote(
      notes,
      'canvas-2026a-note-cs2613',
      '- 另外两场 Semester A 研讨会尚未公布。',
      '- 2026-10-23 17:00：第二场「From Strategy to Agents: How Enterprises in Asia Are Really Adopting AI」，YEUNG LT-1；须刷学生证签到，结束时间未公布。对应报告 10 月 23 日开放、11 月 22 日 23:59 截止。公告的迟交日期有矛盾，待老师澄清。\n- Semester A 第三场研讨会尚未公布。',
    );
    await _updateNote(
      notes,
      'canvas-2026a-note-cs2310',
      '- Midterm Quiz：2026-10-31（周六）18:30–19:30，校内线下进行，具体考场待公布。',
      '- Midterm Quiz：2026-10-31（周六）18:30–19:45，YEUNG B7520；须使用机房电脑与 Safe Exam Browser。\n- E-Quiz 6：10 月 9 日 12:00 开放，10 月 15 日 23:59 截止；CE-Quiz 6 于 10 月 16 日 Lab 内完成。',
    );
    await _updateNote(
      notes,
      'canvas-2026a-note-cs2115',
      '- Midterm：Lecture 1 课件排在 Week 7，即 2026-10-12 周一 Lecture 内；具体开始时刻待确认。',
      '- Midterm：2026-10-12 12:00–14:00，BOC R4057，闭卷；范围 Chapters 2–4 及 Chapter 5「Clock」之前。',
    );
    await _updateNote(
      notes,
      'canvas-2026a-note-cb2100',
      '- Pearson MyLab 周作业共 10 轮，开放/截止时间已录入；每轮可不限次数尝试，须做到 100% 才取得该章分数，系统取最近一次成绩。',
      '- Pearson MyLab 周作业共 10 轮，开放/截止时间已录入；每轮可不限次数尝试，须做到 100% 才取得该章分数，系统取最近一次成绩。\n- 第 5 次周作业：Canvas 页面写 10 月 11 日开放、10 月 17 日 23:59 截止；早期课程安排表写 Chapter 5 截止 10 月 24 日，两处不一致，先按较早日期安排并等待 Pearson 确认。',
    );

    for (final box in [events, todos, notes, rules]) {
      await box.flush();
    }
    stdout.writeln('Canvas 2026-10-11 更新已写入：$directory');
  } finally {
    await events.close();
    await todos.close();
    await notes.close();
    await rules.close();
    await Hive.close();
  }
}
