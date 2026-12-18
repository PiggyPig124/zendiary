import 'dart:io';

import 'package:hive/hive.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';

const _diaryBoxName = 'diary_box_v2';
const _reminderRuleBoxName = 'reminder_rule_box_v2';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stderr.writeln('用法: dart run tool/upsert_house_tour_hackathon.dart <数据目录>');
    exitCode = 64;
    return;
  }

  final dataDirectory = Directory(arguments.single).absolute;
  if (!await dataDirectory.exists()) {
    throw FileSystemException('数据目录不存在', dataDirectory.path);
  }

  Hive.init(dataDirectory.path);
  final diaryBox = await Hive.openBox(_diaryBoxName);
  final reminderBox = await Hive.openBox(_reminderRuleBoxName);
  try {
    await _putEvent(
      diaryBox,
      id: 'personal-20260917-house-of-resilience-world-tour',
      title: 'House of Resilience World Tour',
      eventTime: DateTime(2026, 9, 17, 12, 15),
      durationMinutes: 105,
      location: 'YEUNG B5-211',
      summary: '已确认参加；12:15-14:00。',
      tags: const ['校园活动', 'House of Resilience'],
    );
    const houseEventId = 'personal-20260917-house-of-resilience-world-tour';
    final houseReminder = ReminderRule(
      id: '$houseEventId-reminder-15m',
      title: 'House of Resilience World Tour',
      targetType: 'event',
      targetId: houseEventId,
      category: 'activity',
      importance: 'important',
      disturbanceLevel: 'strong',
      scheduleType: 'once',
      anchorTime: DateTime(2026, 9, 17, 12, 15),
      advanceMinutes: const [15],
      status: 'active',
      requiresConfirmation: false,
      note: '自定义提醒',
      createdAt: DateTime.now(),
    );
    await reminderBox.put(houseReminder.id, houseReminder.toJson());

    const hackathonId = 'personal-20260919-hackathon';
    final hackathon = await _putEvent(
      diaryBox,
      id: hackathonId,
      title: 'Hackathon',
      eventTime: DateTime(2026, 9, 19, 9, 30),
      location: null,
      summary: '09:30 开始；结束时间和地点未提供。',
      tags: const ['Hackathon', '校园活动'],
    );

    final reminder = ReminderRule(
      id: '$hackathonId-reminder-20260918-1800',
      title: '明天 09:30 Hackathon',
      targetType: 'event',
      targetId: hackathon.id,
      category: 'activity',
      importance: 'important',
      disturbanceLevel: 'strong',
      scheduleType: 'once',
      anchorTime: DateTime(2026, 9, 18, 18),
      advanceMinutes: const [0],
      status: 'active',
      requiresConfirmation: false,
      note: '自定义提醒',
      createdAt: DateTime.now(),
    );
    await reminderBox.put(reminder.id, reminder.toJson());

    stdout.writeln('已保存 House of Resilience World Tour：2026-09-17 12:15-14:00');
    stdout.writeln('House of Resilience 提醒：2026-09-17 12:00（提前 15 分钟）');
    stdout.writeln('已保存 Hackathon：2026-09-19 09:30，结束时间未设置');
    stdout.writeln('Hackathon 提醒：2026-09-18 18:00（强提醒）');
  } finally {
    await diaryBox.close();
    await reminderBox.close();
    await Hive.close();
  }
}

Future<DiaryEntry> _putEvent(
  Box diaryBox, {
  required String id,
  required String title,
  required DateTime eventTime,
  int? durationMinutes,
  String? location,
  String? summary,
  required List<String> tags,
}) async {
  final raw = diaryBox.get(id);
  final existing = raw is Map ? DiaryEntry.fromJson(raw) : null;
  final event = DiaryEntry(
    id: id,
    content: title,
    timestamp: existing?.timestamp ?? DateTime.now(),
    category: 'event',
    eventTime: eventTime,
    durationMinutes: durationMinutes,
    location: location,
    aiSummary: summary,
    tags: tags,
    isCompleted: existing?.isCompleted ?? false,
    isArchived: false,
  );
  await diaryBox.put(id, event.toJson());
  return event;
}
