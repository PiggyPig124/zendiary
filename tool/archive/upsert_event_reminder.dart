import 'dart:io';

import 'package:hive/hive.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';

const _diaryBoxName = 'diary_box_v2';
const _reminderRuleBoxName = 'reminder_rule_box_v2';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 3) {
    stderr.writeln(
      '用法: dart run tool/upsert_event_reminder.dart '
      '<数据目录> <事件 ID> <提前分钟数>',
    );
    exitCode = 64;
    return;
  }

  final dataDirectory = Directory(arguments[0]).absolute;
  final eventId = arguments[1].trim();
  final advanceMinutes = int.tryParse(arguments[2]);
  if (!await dataDirectory.exists()) {
    throw FileSystemException('数据目录不存在', dataDirectory.path);
  }
  if (eventId.isEmpty || advanceMinutes == null || advanceMinutes < 0) {
    throw const FormatException('事件 ID 或提前分钟数无效');
  }

  Hive.init(dataDirectory.path);
  final diaryBox = await Hive.openBox(_diaryBoxName);
  final ruleBox = await Hive.openBox(_reminderRuleBoxName);
  try {
    final rawEvent = diaryBox.get(eventId);
    if (rawEvent is! Map) {
      throw StateError('找不到事件：$eventId');
    }
    final event = DiaryEntry.fromJson(rawEvent);
    if (event.category != 'event' || event.eventTime == null) {
      throw StateError('目标不是带有明确时间的事件：$eventId');
    }

    ReminderRule? existing;
    for (final value in ruleBox.values) {
      if (value is! Map) continue;
      final candidate = ReminderRule.fromJson(value);
      if (candidate.targetType == 'event' && candidate.targetId == event.id) {
        existing = candidate;
        break;
      }
    }

    final rule = existing == null
        ? ReminderRule(
            id: '$eventId-reminder',
            title: event.content,
            targetType: 'event',
            targetId: event.id,
            category: 'study',
            importance: 'important',
            disturbanceLevel: 'strong',
            anchorTime: event.eventTime,
            advanceMinutes: [advanceMinutes],
            status: 'active',
            requiresConfirmation: false,
            note: '考试提醒',
          )
        : existing.copyWith(
            title: event.content,
            category: 'study',
            importance: 'important',
            disturbanceLevel: 'strong',
            scheduleType: 'once',
            anchorTime: event.eventTime,
            advanceMinutes: [advanceMinutes],
            status: 'active',
            requiresConfirmation: false,
            archivedByCompletion: false,
            note: '考试提醒',
          );

    await ruleBox.put(rule.id, rule.toJson());
    final triggerTime = event.eventTime!.subtract(
      Duration(minutes: advanceMinutes),
    );
    stdout.writeln('事件：${event.content}');
    stdout.writeln('考试时间：${event.eventTime!.toIso8601String()}');
    stdout.writeln('提醒时间：${triggerTime.toIso8601String()}');
    stdout.writeln('提醒方式：${rule.disturbanceLevel}');
  } finally {
    await diaryBox.close();
    await ruleBox.close();
    await Hive.close();
  }
}
