import 'dart:convert';
import 'dart:io';
import 'package:hive/hive.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';

const stamp = '2026-11-11 Canvas / Pearson / CS2310 复核';
const completionUpdates = {
  'canvas-2026a-cb2100-case-part1',
  'canvas-2026a-cb2100-weekly-ch12',
};

Map<String, dynamic> row(Box box, String id) {
  final value = box.get(id);
  if (value is! Map) throw StateError('缺少记录 $id');
  return value.map((k, v) => MapEntry(k.toString(), v));
}

Future<void> updateTodo(
  Box box,
  String id,
  Map<String, dynamic> fields,
  List<String> additions,
) async {
  final value = row(box, id);
  value.addAll(fields);
  final notes = List<String>.from(value['subNotes'] as List? ?? []);
  for (final note in additions) {
    if (!notes.contains(note)) notes.add(note);
  }
  value['subNotes'] = notes;
  if (TodoTask.fromJson(value).validationMessage != null) {
    throw StateError('待办校验失败 $id');
  }
  await box.put(id, value);
}

Future<void> addTodo(Box box, TodoTask todo) async {
  if (box.containsKey(todo.id)) return;
  if (todo.validationMessage != null) throw StateError(todo.validationMessage!);
  await box.put(todo.id, todo.toJson());
}

Future<void> note(
  Box box,
  String id,
  Map<String, String> replacements,
  String addition,
) async {
  final value = row(box, id);
  var content = value['content'] as String;
  for (final entry in replacements.entries) {
    content = content.replaceAll(entry.key, entry.value);
  }
  if (!content.contains('$stamp\n$addition')) {
    content += '\n\n$stamp\n$addition';
  }
  value['content'] = content;
  value['updatedAt'] = DateTime.now().toIso8601String();
  await box.put(id, value);
}

Future<void> main(List<String> args) async {
  if (args.length < 2) throw ArgumentError('需要数据目录与同步前导出');
  final verifyOnly = args.contains('--verify');
  final baseline =
      (jsonDecode(File(args[1]).readAsStringSync()) as Map)['boxes'] as Map;
  Hive.init(Directory(args[0]).absolute.path);
  final todos = await Hive.openBox('todo_box_v2');
  final notes = await Hive.openBox('note_box_v2');
  final events = await Hive.openBox('diary_box_v2');
  final rules = await Hive.openBox('reminder_rule_box_v2');
  final now = DateTime.now();
  try {
    if (!verifyOnly) {
      await updateTodo(
        todos,
        'canvas-2026a-cb2100-case-part1',
        {'isCompleted': true},
        [
          '$stamp：本人班别 Michael ZENG 的提交页显示已有一次提交、剩余两次尝试，当前成绩隐藏并待教师评分；据此同步已提交，不推定分数或提交时刻。',
          '截止仍为 2026-11-13 23:59；最多三次，保留最高分。',
          '当前有效来源：https://canvas.cityu.edu.hk/courses/70379/quizzes/100777?module_item_id=685861（旧笔记的 100772 已不适用）。',
        ],
      );
      await updateTodo(
        todos,
        'canvas-2026a-cb2100-case-part2',
        {'deadline': null},
        [
          '$stamp：10 月 31 日公告明确 Part II 详情在 Part I 截止后再公布；本次课程模块仍仅见 Part I。原 11 月 27 日是旧计划，撤去正式截止字段，保留准备待办与关注日，等待确切发布时间。',
          '来源：https://canvas.cityu.edu.hk/courses/70379/discussion_topics/643506',
        ],
      );
      await updateTodo(
        todos,
        'canvas-2026a-cb2100-weekly-ch12',
        {
          'title': '[CB2100] MyLab 周作业 7（11 月 1 日开始）',
          'opensAt': '2026-11-01T00:00:00',
          'attentionDate': '2026-11-01',
          'isCompleted': true,
        },
        [
          '$stamp：按 Pearson 实际作业名称纠正原 Chapter 12 标签；第 7 次作业于 11 月 1 日开始、11 月 7 日 23:59 截止。点击 see score 后 Gradebook Score 为 100%，同步完成；不推定完成时刻。',
          '来源：https://mylab.pearson.com/Student/DoAssignments.aspx?view=all',
        ],
      );
      await updateTodo(
        todos,
        'canvas-2026a-cb2100-weekly-ch7',
        {'title': '[CB2100] MyLab 周作业 8 — Chapter 7 + Chapter 12'},
        [
          '$stamp：11 月 8 日公告把 PPE and Intangibles（Chapter 7）与 Financial Statements Analysis（Chapter 12）合并为第 8 次周作业；总作业数仍为十次。',
          'Canvas 与 Pearson 均显示 11 月 8 日开始，11 月 14 日 23:59 截止；保留未完成状态。',
          '来源：https://canvas.cityu.edu.hk/courses/70379/discussion_topics/644965\nhttps://canvas.cityu.edu.hk/courses/70379/assignments/340060',
        ],
      );
      for (final id in [
        'canvas-2026a-cb2100-weekly-ch9',
        'canvas-2026a-cb2100-weekly-ch10',
      ]) {
        await updateTodo(todos, id, {}, [
          '$stamp：原课程大纲计划日期继续保留；本次 Canvas / Pearson 仅列出到第 8 次作业，后续入口和最终日期尚待发布，勿将本条理解为本次确认的最新入口。',
        ]);
      }

      await addTodo(
        todos,
        TodoTask(
          id: 'canvas-2026a-cs2115-project',
          title: '[CS2115] Final Project — 16-bit processor',
          createdAt: now,
          taskKind: TaskKind.preparation,
          attentionDate: DateTime(2026, 11, 2),
          deadline: DateTime(2026, 12, 1, 23, 59),
          priority: 'A',
          category: 'course',
          tags: ['CS2115', 'Project', 'Canvas'],
          subNotes: [
            '11 月 2 日已发布；当前正式截止为 12 月 1 日 23:59，取代旧课程计划的 11 月 29 日。',
            '最多三人；加入 Canvas 已有组，不新建组；需先确定成员，指令编码依赖成员学号。',
            '提交 Logisim 处理器 .circ、Mem-1 至 Mem-4 四个内存映像及最新版 answer sheet；每组一人提交 Canvas，不接受邮件。',
            '主项目占总评 8%；选做五级流水线 bonus 最多另加 4 个百分点，受 CA 总计 30% 上限约束，不能转入期末成绩。',
            '迟交每 24 小时扣 20/100 分。',
            '来源：https://canvas.cityu.edu.hk/courses/70493/assignments/339580\nhttps://canvas.cityu.edu.hk/courses/70493/discussion_topics/643910',
          ],
        ),
      );
      await updateTodo(todos, 'canvas-2026a-cs2310-project', {}, [
        '$stamp：项目页确认 11 月 24 日 23:59 截止，当前 group08，尚未提交；保留现有未完成状态。',
        '需公开仓库、项目文档、功能演示、创新性及团队规律提交；Project Presentation Page 在截止后对全班共享，最后一节 Lecture 做一分钟演示及简短问答。',
        '来源：https://dive.cs.cityu.edu.hk/cs2310-26a/mod/assign/view.php?id=846\nhttps://dive.cs.cityu.edu.hk/cs2310-26a/mod/wiki/view.php?id=849',
      ]);
      await updateTodo(
        todos,
        'canvas-2026a-cs2310-equiz8',
        {'taskKind': 'timed', 'opensAt': '2026-11-06T12:00:00'},
        [
          '$stamp：课程首页确认 E-Quiz 8 于 11 月 6 日 12:00 开放、11 月 12 日 23:59 截止；原有已完成状态保留。CE-Quiz 8 于 11 月 13 日 Lab 内完成，最迟 16:50。',
          '来源：https://dive.cs.cityu.edu.hk/cs2310-26a/course/view.php?id=9',
        ],
      );
      for (final id in [
        'canvas-2026a-cs2310-equiz9',
        'canvas-2026a-cs2310-equiz10',
        'canvas-2026a-cs2310-cequiz9',
        'canvas-2026a-cs2310-cequiz10',
      ]) {
        await updateTodo(todos, id, {}, [
          '$stamp：课程首页当前只显示到 Encapsulation / Quiz 8；本条原计划日期保留供关注，本次无法核实 Quiz 9 / X 的实际入口及最新日期。',
        ]);
      }
      await addTodo(
        todos,
        TodoTask(
          id: 'canvas-2026a-cs2310-project-presentation-prep',
          title: '[CS2310] 准备项目一分钟演示及 Presentation Page',
          createdAt: now,
          taskKind: TaskKind.preparation,
          attentionDate: DateTime(2026, 11, 20),
          priority: 'A',
          category: 'course',
          tags: ['CS2310', 'Project', '演示'],
          subNotes: [
            '最后一节 Lecture 做一分钟演示及简短问答；按现有课表预计为 11 月 27 日，具体上台时刻未公布，不设置推定的正式截止。',
            '11 月 24 日提交后页面向全班共享；继续完善并在教室电脑检查链接与文件。',
            '来源：https://dive.cs.cityu.edu.hk/cs2310-26a/mod/wiki/view.php?id=849',
          ],
        ),
      );

      const seminarId = 'canvas-2026a-cs2613-seminar-20261120';
      if (!events.containsKey(seminarId)) {
        await events.put(
          seminarId,
          DiaryEntry(
            id: seminarId,
            content:
                '[CS2613] Seminar 3 · Digital Forensics and Incident Response',
            timestamp: now,
            category: 'event',
            eventTime: DateTime(2026, 11, 20, 17),
            location: 'YEUNG LT-1',
            tags: ['CS2613', 'Seminar', 'Canvas'],
            aiSummary:
                '10 月 31 日公告确认 11 月 20 日 17:00 开始；结束时间未公布。必须刷学生证签到，出席是反思报告计分前提。来源：https://canvas.cityu.edu.hk/courses/70547/discussion_topics/643590',
          ).toJson(),
        );
      }
      if (!rules.containsKey('$seminarId-reminder')) {
        await rules.put(
          '$seminarId-reminder',
          ReminderRule(
            id: '$seminarId-reminder',
            title: '[CS2613] Seminar 3 · 数字取证',
            targetType: 'event',
            targetId: seminarId,
            category: 'course',
            importance: 'important',
            disturbanceLevel: 'normal',
            anchorTime: DateTime(2026, 11, 20, 17),
            advanceMinutes: [15],
            note: '研讨会开始前提醒；YEUNG LT-1，携带学生证签到。',
          ).toJson(),
        );
      }
      await updateTodo(todos, 'canvas-2026a-cs2613-seminar-report3', {}, [
        '$stamp：第三场上课时间已由 10 月 31 日公告确认：11 月 20 日 17:00，YEUNG LT-1；旧的“上课日期尚未公布”描述已失效。结束时间未公布。',
        '报告 11 月 20 日 00:00 开放、12 月 24 日 23:59 正式截止；12 月 31 日 23:59 是迟交入口关闭，不是正常截止。',
        '来源：https://canvas.cityu.edu.hk/courses/70547/discussion_topics/643590\nhttps://canvas.cityu.edu.hk/courses/70547/assignments/324873',
      ]);
      await updateTodo(todos, 'canvas-2026a-ge2262-assignment2', {}, [
        '$stamp：首页确认 Topics 1–7；11 月 13 日 21:00 开放、11 月 15 日 21:00 截止。整份答案合成单一 PDF 上传作业入口，首页写姓名学号；多次提交取最后一次；不接受评论区或邮件提交。可迟交 24 小时并扣分。',
        '来源：https://canvas.cityu.edu.hk/courses/70093',
      ]);
      await updateTodo(todos, 'canvas-2026a-ge2262-quiz4', {}, [
        '$stamp：测验封面确认 11 月 20 日 21:00 至 11 月 22 日 21:00，10 题、限时 30 分钟；未开始作答。',
        '来源：https://canvas.cityu.edu.hk/courses/70093/quizzes/96588',
      ]);
      const geFinal = 'canvas-2026a-ge2262-final';
      if (!events.containsKey(geFinal)) {
        await events.put(
          geFinal,
          DiaryEntry(
            id: geFinal,
            content: '[GE2262] Final Examination',
            timestamp: now,
            category: 'event',
            eventTime: DateTime(2026, 12, 9, 14),
            durationMinutes: 120,
            tags: ['GE2262', '考试'],
            aiSummary:
                '12 月 9 日 14:00–16:00，闭卷，全部八个 topics；10 MC 20% + 四道长题 80%。提供公式表、Z 表及 t 表，可带批准计算器；考场和座位须在 AIMS 查看，本次未取得。来源：https://canvas.cityu.edu.hk/courses/70093/discussion_topics/642435',
          ).toJson(),
        );
      }
      await addTodo(
        todos,
        TodoTask(
          id: 'exam-prep-2026a-ge2262-final',
          title: '[GE2262] 复习期末考试并核对 AIMS 考场座位',
          createdAt: now,
          taskKind: TaskKind.preparation,
          attentionDate: DateTime(2026, 11, 25),
          deadline: DateTime(2026, 12, 9, 14),
          priority: 'A',
          category: 'course',
          tags: ['GE2262', '考试', '复习'],
          subNotes: [
            '正式考试：12 月 9 日 14:00–16:00。沿用考前十四天持续显示的复习待办；未新增强考试提醒。',
            '覆盖全部八个 topics；闭卷、10 MC + 四道长题。考场和座位以 AIMS 为准，考前再次核对。',
            '来源：https://canvas.cityu.edu.hk/courses/70093/discussion_topics/642435',
          ],
        ),
      );
      const csFinal = 'canvas-2026a-cs2310-final-window';
      if (!events.containsKey(csFinal)) {
        await events.put(
          csFinal,
          DiaryEntry(
            id: csFinal,
            content: '[CS2310] 期末 Exam 系统开放窗口（正式时段待 AIMS 核对）',
            timestamp: now,
            category: 'event',
            eventTime: DateTime(2026, 12, 16, 9, 30),
            durationMinutes: 135,
            tags: ['CS2310', '考试', '待核对'],
            aiSummary:
                '课程系统显示 12 月 16 日 09:30–11:45 可用，封面限时两小时；不能把 135 分钟开放窗口等同正式考试时长。正式开始结束、考场座位以 AIMS 为准。须用指定机房电脑和 SEB；Topics 1–X。来源：https://dive.cs.cityu.edu.hk/cs2310-26a/course/view.php?id=9',
          ).toJson(),
        );
      }
      await addTodo(
        todos,
        TodoTask(
          id: 'exam-prep-2026a-cs2310-final',
          title: '[CS2310] 复习期末 Exam 并核对 AIMS 正式时段',
          createdAt: now,
          taskKind: TaskKind.preparation,
          attentionDate: DateTime(2026, 12, 2),
          deadline: null,
          priority: 'A',
          category: 'course',
          tags: ['CS2310', '考试', '待核对'],
          subNotes: [
            '系统窗口为 12 月 16 日 09:30–11:45，限时两小时；正式考试时段、考场及座位尚未从 AIMS 核对，暂不把窗口起点设为正式截止。',
            '覆盖 Topics 1–X，指定机房电脑 + SEB，携带学生证；考前十四天开始持续关注。',
            '来源：https://dive.cs.cityu.edu.hk/cs2310-26a/course/view.php?id=9\nhttps://dive.cs.cityu.edu.hk/cs2310-26a/mod/quiz/view.php?id=748',
          ],
        ),
      );
      await addTodo(
        todos,
        TodoTask(
          id: 'canvas-2026a-loq',
          title: '[课程] 完成 Semester A LOQ 问卷',
          createdAt: now,
          attentionDate: DateTime(2026, 11, 11),
          deadline: DateTime(2026, 12, 6, 23, 59),
          category: 'course',
          tags: ['Canvas', 'LOQ'],
          subNotes: [
            'Canvas Dashboard 的 CB2100、CS2115、CS2310、GE2262 均列出 12 月 6 日 23:59 的 LOQ 活动；合并一条关注，避免四条重复提醒。',
            '来源：https://canvas.cityu.edu.hk/',
          ],
        ),
      );

      // Archive only active linked reminders for newly confirmed completions.
      // Preserve paused/disabled rules and all other completion timestamps.
      for (final entry in rules.toMap().entries) {
        if (entry.value is! Map) continue;
        final value = row(rules, entry.key.toString());
        final target = value['targetId'];
        if (value['targetType'] == 'todo' &&
            completionUpdates.contains(target) &&
            value['status'] == 'active') {
          value.addAll({
            'status': 'archived',
            'archivedByCompletion': true,
            'updatedAt': now.toIso8601String(),
          });
          await rules.put(entry.key, value);
        } else if (value['targetType'] == 'todo' &&
            target == 'canvas-2026a-cb2100-weekly-ch7') {
          value['title'] = '[CB2100] MyLab 周作业 8 — Chapter 7 + Chapter 12';
          value['updatedAt'] = now.toIso8601String();
          await rules.put(entry.key, value);
        }
      }

      await note(
        notes,
        'canvas-2026a-note-cb2100',
        {
          '- Individual Case Study Part I：Canvas Quiz 于 10 月 31 日 09:00 开放、11 月 13 日 23:59 截止；允许 3 次尝试，无限时。Part II 精确开放及截止时间仍待发布。':
              '- Individual Case Study Part I：10 月 31 日 09:00–11 月 13 日 23:59；允许三次，取最高分。本人班别当前入口为 Quiz 100777，已提交一次、成绩尚未公布。Part II 在 Part I 截止后另行公布，正式截止待定。',
        },
        '- 第 7 次 MyLab 周作业：11 月 1 日开始、11 月 7 日 23:59 截止，当前 100%，已同步完成。\n- 第 8 次：Chapter 7 + Chapter 12 合并，11 月 8 日开始、11 月 14 日 23:59 截止。修正旧的第 7 / Chapter 12 标记。\n- 第 9 / 10 次仍为旧大纲计划，尚未见新入口；Part II 的旧 11 月 27 日推定截止已移除。\n- 本次未从 Canvas 确认期末日期，AIMS 入口连接失败。\n来源：https://canvas.cityu.edu.hk/courses/70379/discussion_topics/644965\nhttps://canvas.cityu.edu.hk/courses/70379/discussion_topics/643506\nhttps://mylab.pearson.com/Student/DoAssignments.aspx?view=all',
      );
      await note(
        notes,
        'canvas-2026a-note-cs2115',
        {
          '- Group Project：2026-11-29 截止。':
              '- Final Project：12 月 1 日 23:59 正式截止（11 月 2 日新公告，取代旧 11 月 29 日计划）。',
        },
        '- Final Project 已录入准备型待办：16 位 Logisim 处理器，最多三人，每组一人提交；四个内存映像 + 电路 + answer sheet。\n- 当前 Assignments 只有 Quiz1 / Quiz2 / Midterm 成绩及 Final Project；七则公告中未见 Quiz 3 新日期。期末日期也未从所查 Canvas 页面确认，AIMS 连接失败。\n来源：https://canvas.cityu.edu.hk/courses/70493/assignments/339580\nhttps://canvas.cityu.edu.hk/courses/70493/announcements',
      );
      await note(
        notes,
        'canvas-2026a-note-cs2310',
        {
          '- Final Examination 日期与时间待公布。':
              '- Final Exam：系统显示 12 月 16 日 09:30–11:45 开放窗口、封面限时两小时；正式考试时段和考场座位须在 AIMS 核对。',
        },
        '- Project 截止仍为 11 月 24 日 23:59，当前尚未提交；新增演示准备待办，最后一节 Lecture 一分钟演示及问答。\n- E-Quiz 8：11 月 6 日 12:00–11 月 12 日 23:59；CE-Quiz 8：11 月 13 日 Lab 内，最迟 16:50。原有完成状态保持。\n- 首页当前仅显示到 Quiz 8；Quiz 9 / X 旧计划保留并注明本次未复核入口。Open Discussion 仍要求至少三次贡献，未见正式截止。\n- Exam 须用指定机房电脑及 SEB；Topics 1–X。135 分钟系统窗口不是两小时正式考试时长；AIMS 连接失败，仍需核对。\n来源：https://dive.cs.cityu.edu.hk/cs2310-26a/course/view.php?id=9\nhttps://dive.cs.cityu.edu.hk/cs2310-26a/mod/assign/view.php?id=846',
      );
      await note(
        notes,
        'canvas-2026a-note-cs2613',
        {
          '- Semester A 第三场报告主题与截止时间已公布：Digital Forensic Investigation and Response，11 月 20 日开放、12 月 24 日 23:59 截止；Seminar 的准确上课时段仍待公布。':
              '- 第三场 Seminar：11 月 20 日 17:00，YEUNG LT-1；主题 Digital Forensics and Incident Response，结束时间未公布。报告 11 月 20 日开放、12 月 24 日 23:59 截止。',
        },
        '- 已新增第三场 Seminar 事件及提前十五分钟普通提醒；须刷学生证签到，出席是报告计分前提。\n- 11 月 22 日 23:59：第二场反思报告、IT Survey 书面报告与视频演示；本次 Syllabus 仍列出相同截止。\n- 第三场报告正式截止 12 月 24 日 23:59；12 月 31 日 23:59 为迟交入口关闭。\n来源：https://canvas.cityu.edu.hk/courses/70547/discussion_topics/643590\nhttps://canvas.cityu.edu.hk/courses/70547/assignments/324873',
      );
      await note(
        notes,
        'canvas-2026a-note-ge2262',
        {'- 期末考试日期与时间待公布。': '- 期末考试：12 月 9 日 14:00–16:00；考场与座位见 AIMS（本次未取得）。'},
        '- Assignment 2：11 月 13 日 21:00–11 月 15 日 21:00，Topics 1–7，单一 PDF 提交。\n- Quiz 4：11 月 20 日 21:00–11 月 22 日 21:00，10 题、30 分钟。\n- Final：12 月 9 日 14:00–16:00，全部八个 topics；10 MC（20%）+ 四道长题（80%），提供公式表、Z/t 表，允许批准计算器。已新增考试事件和考前十四天复习待办。\n来源：https://canvas.cityu.edu.hk/courses/70093/discussion_topics/642435\nhttps://canvas.cityu.edu.hk/courses/70093/quizzes/96588',
      );
      await note(
        notes,
        'aims-2026a-personal-timetable',
        {},
        '- CS2613 第三场：11 月 20 日 17:00，YEUNG LT-1；结束时间未公布，已建独立事件。\n- GE2262 期末：12 月 9 日 14:00–16:00；考场和座位待 AIMS 核对。\n- CS2310 期末：课程系统窗口 12 月 16 日 09:30–11:45，正式时段与场地仍需 AIMS 核对。\n- 日常周期课表未据作业日期改动；本次 AIMS 连接失败，未声称重新核对个人课表。',
      );
      await note(
        notes,
        '66ae11c1-8d80-49ae-ad34-7976f1f8cb40',
        {
          '- **Quiz 3、Group Project 进一步安排及期末考试**：本次未见新的具体日期公告；期中已确认在 10 月 12 日举行。':
              '- **CS2115 Quiz 3 与期末考试**：本次所查公告仍无具体新日期；Final Project 已确认 12 月 1 日 23:59 截止，移出待确认项。',
          '- **Semester A 第三场 Seminar**：报告主题已确定为 Digital Forensic Investigation and Response；准确上课日期、时间和地点仍待公布。对应报告开放与截止日期已录入待办。':
              '- **Semester A 第三场 Seminar 结束时刻**：开始时间已确认 11 月 20 日 17:00，YEUNG LT-1；结束时刻仍未公布。',
          '- **Final Examination**：2 小时笔试，日期、时间和地点待公布。':
              '- **GE2262 Final 考场与座位**：12 月 9 日 14:00–16:00 已确认，考场与座位须在 AIMS 查看。',
        },
        '- CB2100 Part II：Part I 截止后另行公布；不沿用旧推定截止。\n- CB2100 / CS2115 期末日期、CS2310 正式考试时段及各课个人考场座位，本次未取得 AIMS 验证。CS2310 系统窗口已记录并明确标注。\n- CS2310 Quiz 9 / X、CB2100 第 9 / 10 次周作业仍有旧计划，尚未见本次可核实的新入口。\n- 这些内容保留为待确认，不以推测填入新日期。',
      );
    }

    for (final box in [todos, notes, events, rules]) {
      await box.flush();
    }
    final oldTodos = baseline['todo_box_v2'] as Map;
    for (final entry in oldTodos.entries) {
      if (!todos.containsKey(entry.key)) throw StateError('原待办丢失 ${entry.key}');
      final current = row(todos, entry.key.toString());
      final previous = entry.value as Map;
      if (!completionUpdates.contains(entry.key) &&
          current['isCompleted'] != previous['isCompleted']) {
        throw StateError('意外改变完成状态 ${entry.key}');
      }
      if (current['completedAt'] != previous['completedAt']) {
        throw StateError('意外改变完成时刻 ${entry.key}');
      }
    }
    for (final id in completionUpdates) {
      if (row(todos, id)['isCompleted'] != true) {
        throw StateError('未同步已确认提交 $id');
      }
    }
    if (row(todos, 'canvas-2026a-cb2100-case-part2')['deadline'] != null ||
        row(todos, 'canvas-2026a-cs2115-project')['deadline'] !=
            '2026-12-01T23:59:00.000' ||
        row(events, 'canvas-2026a-ge2262-final')['eventTime'] !=
            '2026-12-09T14:00:00.000') {
      throw StateError('关键日期验证失败');
    }
    for (final value in todos.values) {
      final task = TodoTask.fromJson(value as Map);
      if (task.validationMessage != null) {
        throw StateError('${task.id}: ${task.validationMessage}');
      }
    }
    for (final entry in rules.toMap().entries) {
      final rule = ReminderRule.fromJson(entry.value as Map);
      if (rule.targetType == 'todo' &&
          rule.targetId != null &&
          !todos.containsKey(rule.targetId)) {
        throw StateError('提醒指向不存在待办 ${rule.id}');
      }
    }
    stdout.writeln(
      '${verifyOnly ? '回读验证' : '写入验证'}通过；保留全部 ${oldTodos.length} 条原待办及完成时刻，仅同步两项有页面证据的完成状态。',
    );
    stdout.writeln(
      'events=${events.length}, todos=${todos.length}, notes=${notes.length}, rules=${rules.length}',
    );
  } finally {
    await Hive.close();
  }
}
