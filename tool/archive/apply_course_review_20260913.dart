import 'dart:io';

import 'package:hive/hive.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/recurrence_override.dart';
import 'package:zendiary/models/reminder_rule.dart';

const _diaryBoxName = 'diary_box_v2';
const _noteBoxName = 'note_box_v2';
const _reminderRuleBoxName = 'reminder_rule_box_v2';
const _todoBoxName = 'todo_box_v2';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stderr.writeln(
      '用法: dart run tool/apply_course_review_20260913.dart <数据目录>',
    );
    exitCode = 64;
    return;
  }

  final dataDirectory = Directory(arguments.single).absolute;
  if (!await dataDirectory.exists()) {
    throw FileSystemException('数据目录不存在', dataDirectory.path);
  }

  Hive.init(dataDirectory.path);
  final diaryBox = await Hive.openBox(_diaryBoxName);
  final noteBox = await Hive.openBox(_noteBoxName);
  final ruleBox = await Hive.openBox(_reminderRuleBoxName);
  final todoBox = await Hive.openBox(_todoBoxName);
  try {
    await _updateNotes(noteBox);
    await _updateCs2613Seminar(diaryBox, todoBox, ruleBox);
    await _mergeCs2115LectureOverrides(ruleBox);
    for (final id in const [
      'canvas-2026a-cs2115-quiz1',
      'canvas-2026a-cs2115-quiz2-tentative',
      'canvas-2026a-cs2115-midterm',
    ]) {
      await diaryBox.delete(id);
      await ruleBox.delete('$id-reminder');
    }
    await _putEvent(
      diaryBox,
      const _EventSeed(
        id: 'canvas-2026a-cs2310-midterm',
        content: '[CS2310] Midterm Quiz',
        eventTime: '2026-10-31T18:30:00',
        durationMinutes: 60,
        location: '校内，具体考场待公布',
        summary: '周六 18:30–19:30，线下进行；地点稍后公布。',
        tags: ['CS2310', 'Midterm', 'E-Quiz'],
      ),
    );

    await _putReminder(
      ruleBox,
      ruleId: 'canvas-2026a-cs2115-midterm-reminder',
      eventId: 'aims-2026a-cs2115-c01',
      title: '[CS2115] Midterm（课堂内）',
      anchorTime: DateTime(2026, 10, 12, 12),
      advanceMinutes: const [20160],
      disturbanceLevel: 'strong',
      note: '大考试；提前 14 天强提醒',
    );
    await _putReminder(
      ruleBox,
      eventId: 'canvas-2026a-cs2310-midterm',
      title: '[CS2310] Midterm Quiz',
      anchorTime: DateTime(2026, 10, 31, 18, 30),
      advanceMinutes: const [20160],
      disturbanceLevel: 'strong',
      note: '大考试；提前 14 天强提醒',
    );

    stdout.writeln('已更新 5 门课的成绩构成与 CS2115/CS2310 考试安排。');
  } finally {
    await diaryBox.close();
    await noteBox.close();
    await ruleBox.close();
    await todoBox.close();
    await Hive.close();
  }
}

Future<void> _updateCs2613Seminar(
  Box diaryBox,
  Box todoBox,
  Box ruleBox,
) async {
  const eventId = 'aims-2026a-cs2613-seminar-20260925';
  final rawEvent = diaryBox.get(eventId);
  if (rawEvent is! Map) throw StateError('找不到 CS2613 第一场研讨会事件');
  final event = DiaryEntry.fromJson(rawEvent).copyWith(
    content: '[CS2613] Seminar 1 · AI 与软件工程师',
    eventTime: DateTime(2026, 9, 25, 17),
    durationMinutes: 110,
    location: 'YEUNG LT-1',
    aiSummary: '9 月 25 日 17:00–18:50；须现场刷学生证签到。',
  );
  await diaryBox.put(eventId, event.toJson());

  const reportId = 'canvas-2026a-cs2613-seminar-report1';
  final rawReport = todoBox.get(reportId);
  if (rawReport is! Map) throw StateError('找不到 CS2613 第一场研讨会报告');
  final report = Map<String, dynamic>.from(rawReport);
  report['title'] = '[CS2613] Seminar 1 反思报告';
  report['subNotes'] = const [
    '主题：How AI Is Rewriting the Value of Software Engineers。',
    '只有现场刷学生证并出现在签到记录中的学生，其报告才有效。',
    '正常截止：2026-10-25 23:59；之后迟交会扣分，2026-11-01 之后不再接受。',
    '课程要求包含研讨会反思与扩展阅读。',
  ];
  await todoBox.put(reportId, report);

  const attendanceId = 'canvas-2026a-cs2613-seminar1';
  final rawAttendance = todoBox.get(attendanceId);
  if (rawAttendance is Map) {
    final attendance = Map<String, dynamic>.from(rawAttendance);
    attendance['title'] = '[CS2613] 参加 Seminar 1';
    attendance['subNotes'] = const [
      '2026-09-25 17:00–18:50，YEUNG LT-1。',
      '必须现场刷学生证签到；没有签到记录，对应反思报告无效。',
    ];
    await todoBox.put(attendanceId, attendance);
  }

  const reminderId = '$eventId-reminder';
  final rawReminder = ruleBox.get(reminderId);
  if (rawReminder is! Map) throw StateError('找不到 CS2613 研讨会提醒');
  final reminder = ReminderRule.fromJson(rawReminder).copyWith(
    title: '[CS2613] Seminar 1 · AI 与软件工程师',
    anchorTime: DateTime(2026, 9, 25, 17),
    advanceMinutes: const [10],
    status: 'active',
    requiresConfirmation: false,
    archivedByCompletion: false,
    note: '课前 10 分钟提醒；须刷学生证签到',
  );
  await ruleBox.put(reminderId, reminder.toJson());
}

Future<void> _mergeCs2115LectureOverrides(Box ruleBox) async {
  const ruleId = 'aims-2026a-rule-cs2115-c01';
  final raw = ruleBox.get(ruleId);
  if (raw is! Map) throw StateError('找不到 CS2115 Lecture 重复规则');
  final rule = ReminderRule.fromJson(raw);
  final replacements = <String, RecurrenceOverride>{
    '2026-09-21': RecurrenceOverride(
      originalDate: DateTime(2026, 9, 21),
      newContent: '[CS2115-C01] Computer Organization · Lecture + Quiz 1',
      note: 'Quiz 1 由 Week 3 顺延至 Week 4；具体开始时刻待老师公布。',
    ),
    '2026-09-28': RecurrenceOverride(
      originalDate: DateTime(2026, 9, 28),
      newContent: '[CS2115-C01] Computer Organization · Lecture + Quiz 2（暂定）',
      note: 'Lecture 1 课件暂定 Week 5；具体开始时刻待老师确认。',
    ),
    '2026-10-12': RecurrenceOverride(
      originalDate: DateTime(2026, 10, 12),
      newContent: '[CS2115-C01] Computer Organization · Midterm（课堂内）',
      note: 'Lecture 1 课件排在 Week 7；具体开始时刻待老师确认。',
    ),
  };
  final merged = <RecurrenceOverride>[];
  for (final override in rule.overrides) {
    final key = override.originalDate.toIso8601String().split('T').first;
    merged.add(replacements.remove(key) ?? override);
  }
  merged.addAll(replacements.values);
  merged.sort((a, b) => a.originalDate.compareTo(b.originalDate));
  await ruleBox.put(ruleId, rule.copyWith(overrides: merged).toJson());
}

Future<void> _updateNotes(Box noteBox) async {
  const updates = <String, String>{
    'canvas-2026a-note-ge2262': '''课程：Business Statistics
Canvas section：T01

成绩构成
- 4 次 Online Quiz：20%（每次 5%）
- 2 次 Individual Assignment：30%（每次 15%）
- 2 小时期末笔试：50%
- 期末笔试至少取得该项满分的 20%，并同时达到课程总分及格线。

已确认时间
- Quiz 1：9 月 18 日 21:00–9 月 20 日 21:00
- Assignment 1：10 月 9 日 21:00–10 月 11 日 21:00
- Quiz 2：10 月 16 日 21:00–10 月 18 日 21:00
- Quiz 3：10 月 30 日 21:00–11 月 1 日 21:00
- Assignment 2：11 月 13 日 21:00–11 月 15 日 21:00
- Quiz 4：11 月 20 日 21:00–11 月 22 日 21:00
- 期末考试日期与时间待公布。

Quiz 为普通在线 Quiz：10 题、限时 30 分钟、仅一次作答；当前未见 Safe Exam Browser、LockDown Browser、访问码或固定机房要求。

来源：Canvas Course Outline、Continuous Assessments 与 AIMS（复核于 2026-09-13）。''',
    'canvas-2026a-note-cs2115': '''课程：Computer Organization
Canvas section：C01 / T01

成绩构成
- 期末闭卷考试：70%
- 期中闭卷考试：10%
- 3 次课堂 Quiz：12%（每次 4%）
- 小组项目：8%

Quiz / 考试时间
- Quiz 1：2026-09-21 周一 Lecture 内（12:00–14:50，BOC R4057）。原定 Week 3，9 月 11 日公告顺延一周；具体开始时刻待老师公布。
- Quiz 2：Lecture 1 课件暂定 Week 5，即 2026-09-28 周一 Lecture 内；具体开始时刻待确认。
- Midterm：Lecture 1 课件排在 Week 7，即 2026-10-12 周一 Lecture 内；具体开始时刻待确认。
- Quiz 3：TBD。
- Group Project：2026-11-29 截止。
- 期末考试日期与时间待公布。

Quiz 和所有考试均为闭卷，只允许使用 CityU 批准的计算器。Tutorial 从 Week 4 开始。

来源：Canvas Lecture 1（chapter-1.pptx）、9 月 11 日公告与 AIMS（复核于 2026-09-13）。''',
    'canvas-2026a-note-cs2310': '''课程：Computer Programming
Canvas section：C01 / L01

成绩构成
- Assignments：30%，其中 E-Quizzes 20%、CE-Quizzes 5%、Group Project 5%
- Midterm Quiz：20%
- Final Examination：50%

考试与作业安排
- Midterm Quiz：2026-10-31（周六）18:30–19:30，校内线下进行，具体考场待公布。
- E-Quiz 1–X：开放/截止时间已录入待办；E-Quiz 1、2 已完成。
- CE-Quiz：使用 Safe Exam Browser，在对应 Lab 内完成，不另设一组重复提醒。
- Project：2026-11-01 开放，2026-11-24 23:59 截止；3–6 人小组，公开 Git 仓库，最后一节 Lecture 演示。
- Final Examination 日期与时间待公布。

来源：Canvas、CS2310 E-Quiz 系统首页与 AIMS（复核于 2026-09-13）。''',
    'canvas-2026a-note-cs2613': '''课程：Seminars on Contemporary Technology

成绩构成
- 持续评核：100%
- 官方 Course Outline 的组成：研讨会出席 50%；反思与扩展阅读报告 50%。
- Canvas 当前成绩页未启用加权分组；本学期已发布的课堂报告、IT Survey 视频演示、IT Survey 书面报告各显示 100 分。最终换算以课程教师公布为准。

课程要求与当前安排
- 学年共 6 场研讨会，每学期 3 场；至少出席 5/6，且出席是报告计分前提。
- 2026-09-25 17:00–18:50：How AI Is Rewriting the Value of Software Engineers；地点 YEUNG LT-1。须现场刷学生证签到，否则对应反思报告无效。
- 相关课堂报告正常截止 2026-10-25 23:59；迟交会扣分，2026-11-01 之后不再接受。
- IT Survey：书面报告至少 1400 字；视频演示至少 5 分钟并配幻灯片；两项均于 2026-11-22 23:59 截止。
- 另外两场 Semester A 研讨会尚未公布。

来源：Canvas Syllabus、Assignments、Grades、Announcements 与 CityU Course Outline（复核于 2026-09-13）。''',
    'canvas-2026a-note-cb2100': '''课程：Introduction to Financial Accounting
Canvas section：CB1 / TB1

成绩构成
- Online Weekly Assignments：10%
- Tutorial performance / in-class activities：5%
- Individual Case Study：10%（Part I 5%、Part II 5%）
- 闭卷 Mid-term Test：25%
- 闭卷 Final Examination：50%
- Coursework 与 Final Examination 两部分均须及格，才能保证通过课程。

关键安排
- Pearson MyLab 周作业共 10 轮，开放/截止时间已录入；每轮可不限次数尝试，须做到 100% 才取得该章分数，系统取最近一次成绩。
- 2026-10-11 10:00–12:00 闭卷期中考试（校内纸笔，具体考场待公布）。
- Individual Case Study：Week 9 或之前发布；Part I 在 Week 11 前、Part II 在 Week 13 前提交，精确时间待公布。
- 期末考试日期、时间和形式待公布。
- 所有评核均禁止使用生成式 AI。

来源：Canvas 更新版 Course Outline、9 月 11 日公告与 AIMS（复核于 2026-09-13）。''',
  };

  final now = DateTime.now().toIso8601String();
  for (final entry in updates.entries) {
    final raw = noteBox.get(entry.key);
    if (raw is! Map) throw StateError('找不到课程笔记：${entry.key}');
    final updated = Map<String, dynamic>.from(raw);
    updated['content'] = entry.value;
    updated['updatedAt'] = now;
    await noteBox.put(entry.key, updated);
  }
}

Future<void> _putEvent(Box diaryBox, _EventSeed seed) async {
  final raw = diaryBox.get(seed.id);
  final createdAt = raw is Map
      ? DateTime.tryParse(raw['timestamp']?.toString() ?? '') ?? DateTime.now()
      : DateTime.now();
  final existing = raw is Map ? DiaryEntry.fromJson(raw) : null;
  final event = DiaryEntry(
    id: seed.id,
    content: seed.content,
    timestamp: createdAt,
    category: 'event',
    eventTime: DateTime.parse(seed.eventTime),
    durationMinutes: seed.durationMinutes,
    location: seed.location,
    aiSummary: seed.summary,
    tags: seed.tags,
    isCompleted: existing?.isCompleted ?? false,
    isArchived: existing?.isArchived ?? false,
  );
  await diaryBox.put(seed.id, event.toJson());
}

Future<void> _putReminder(
  Box ruleBox, {
  String? ruleId,
  required String eventId,
  required String title,
  required DateTime anchorTime,
  required List<int> advanceMinutes,
  required String disturbanceLevel,
  required String note,
}) async {
  final id = ruleId ?? '$eventId-reminder';
  final raw = ruleBox.get(id);
  final existing = raw is Map ? ReminderRule.fromJson(raw) : null;
  final now = DateTime.now();
  final rule = ReminderRule(
    id: id,
    title: title,
    targetType: 'event',
    targetId: eventId,
    category: 'course',
    importance: disturbanceLevel == 'strong' ? 'important' : 'normal',
    disturbanceLevel: disturbanceLevel,
    scheduleType: 'once',
    anchorTime: anchorTime,
    advanceMinutes: advanceMinutes,
    status: 'active',
    generatedByAi: false,
    requiresConfirmation: false,
    archivedByCompletion: false,
    createdAt: existing?.createdAt ?? now,
    updatedAt: now,
    note: note,
    displayMode: 'punctual',
  );
  await ruleBox.put(id, rule.toJson());
}

class _EventSeed {
  final String id;
  final String content;
  final String eventTime;
  final int durationMinutes;
  final String location;
  final String summary;
  final List<String> tags;

  const _EventSeed({
    required this.id,
    required this.content,
    required this.eventTime,
    required this.durationMinutes,
    required this.location,
    required this.summary,
    required this.tags,
  });
}
