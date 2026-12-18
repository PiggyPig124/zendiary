import 'dart:io';

import 'package:hive/hive.dart';

const _noteBoxName = 'note_box_v2';
const _noteId = 'canvas-2026a-note-cb2100';
const _sectionHeading = 'Tutorial 每节内容（TB1，每周二 11:00-11:50）';

const _tutorialSection = '''$_sectionHeading
- 09/01 Week 1：课程大纲与 tutorial 安排说明；无指定题目。
- 09/08 Week 2：Conceptual Framework and Financial Statements（Ch. 1）；E1-24A、E1-25A、P1-55A、P1-57A。
- 09/15 Week 3：Recording Business Transactions（Ch. 2）；E2-23A、E2-24A、P2-61A、P2-62A、Ethical Issue 1。
- 09/22 Week 4：Accrual Accounting（Ch. 3）；E3-19A、E3-27A、P3-63A、P3-64A。
- 09/29 Week 5：Presentation of Financial Statements（Ch. 4）；E4-14A、E4-16A、P4-41A、P4-44A、Ethical Issue 1。
- 10/06 Week 6：Internal Control and Cash（Ch. 5）；E5-17A、E5-20A、E5-23A、P5-62A。
- 10/13 Week 7：讲解 Mid-term Test 题目；无另列教材题号。
- 10/20 Week 8：Receivables（Ch. 5）；E5-28A、P5-66A、P5-68A、Ethical Issue 1。
- 10/27 Week 9：Inventory and Merchandising Operations（Ch. 6）；P6-60A、P6-61A、P6-68A、Ethical Issues。
- 11/03 Week 10：Financial Statement Analysis（Ch. 12）；P12-54A、P12-55A、Decision Case 1 & 2、Ethical Issue。
- 11/10 Week 11：PPE and Intangibles（Ch. 7）；E7-15A、E7-17A、E7-24A、P7-64A、P7-65A。
- 11/17 Week 12：Liabilities（Ch. 9）；E9-19A、P9-70A、P9-76A、P9-77A、Ethical Issue 1。
- 11/24 Week 13：Stockholders' Equity（Ch. 10）；E10-28A、E10-30A、P10-76A、P10-78A、P10-79A、Decision Case 2。

说明：题号按对应 tutorial 周重新对齐；E = Exercises，P = Problems。个别班别可能会按课堂进度微调。''';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stderr.writeln(
      '用法: dart run tool/update_cb2100_tutorial_note.dart <数据目录>',
    );
    exitCode = 64;
    return;
  }

  final dataDirectory = Directory(arguments.single).absolute;
  if (!await dataDirectory.exists()) {
    throw FileSystemException('数据目录不存在', dataDirectory.path);
  }

  Hive.init(dataDirectory.path);
  final noteBox = await Hive.openBox(_noteBoxName);
  try {
    final raw = noteBox.get(_noteId);
    if (raw is! Map) {
      throw StateError('找不到 CB2100 课程笔记：$_noteId');
    }

    final updated = Map<String, dynamic>.from(raw);
    var content = updated['content']?.toString() ?? '';
    final sectionStart = content.indexOf('\n\n$_sectionHeading');
    if (sectionStart >= 0) {
      final sourceStart = content.indexOf('\n\n来源：', sectionStart);
      content = sourceStart >= 0
          ? '${content.substring(0, sectionStart)}${content.substring(sourceStart)}'
          : content.substring(0, sectionStart);
    }

    const sourcePrefix = '\n\n来源：';
    final sourceIndex = content.indexOf(sourcePrefix);
    if (sourceIndex >= 0) {
      content = '${content.substring(0, sourceIndex)}\n\n$_tutorialSection'
          '${content.substring(sourceIndex)}';
    } else {
      content = '${content.trimRight()}\n\n$_tutorialSection';
    }

    content = content.replaceFirst(
      '来源：Canvas 更新版 Course Outline、9 月 11 日公告与 AIMS（复核于 2026-09-13）。',
      '来源：Canvas 更新版 Course Outline、9 月 11 日公告与 AIMS（复核于 2026-09-15）。',
    );
    updated['content'] = content;
    updated['updatedAt'] = DateTime.now().toIso8601String();
    await noteBox.put(_noteId, updated);

    stdout.writeln('已把 13 节 CB2100 tutorial 的内容和题号写入课程笔记。');
  } finally {
    await noteBox.close();
    await Hive.close();
  }
}
