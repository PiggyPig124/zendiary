import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/providers/notification_provider.dart';
import 'package:zendiary/services/local_data_service.dart';
import 'package:zendiary/services/system_notification_service.dart';
import 'package:zendiary/views/workspace/reminder_status_card.dart';

class _RecordingAdapter implements NotificationSchedulingAdapter {
  final shown = <({int id, String title, String body, String? payload})>[];

  @override
  Future<void> cancel(int id) async {}

  @override
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime triggerAt,
    String? payload,
  }) async {}

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    shown.add((id: id, title: title, body: body, payload: payload));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('notification details configure silent Android channel and silent Windows audio', () {
    final details = SystemNotificationService.notificationDetailsForTesting;
    expect(details.android, isNotNull);
    expect(details.android!.channelId, 'zendiary_reminders_silent_v2');
    expect(details.android!.playSound, isFalse);
    expect(details.android!.enableVibration, isFalse);

    expect(details.windows, isNotNull);
    expect(details.windows!.audio?.isSilent, isTrue);
  });

  group('statusForItem', () {
    final now = DateTime(2026, 6, 1, 9, 0);
    final todo = TodoTask(
      id: 'todo-1',
      title: '准备课堂演讲',
      createdAt: now,
      deadline: DateTime(2026, 6, 1, 18, 0),
    );
    final rule = ReminderRule(
      id: 'todo-deadline-todo-1',
      title: todo.title,
      targetType: 'todo',
      targetId: todo.id,
      anchorTime: DateTime(2026, 6, 1, 18, 0),
      advanceMinutes: const [60],
      status: 'active',
    );
    const healthy = NotificationHealth(
      initialized: true,
      notificationsAllowed: true,
      exactAlarmsAllowed: true,
      windowsHasPackageIdentity: true,
      pendingCount: 1,
    );
    const missingPermission = NotificationHealth(
      initialized: true,
      notificationsAllowed: false,
      exactAlarmsAllowed: true,
      windowsHasPackageIdentity: true,
      pendingCount: 0,
    );

    tearDown(() {
      SystemNotificationService.debugSetPortableWindows(false);
    });

    test('returns none when item has no upcoming reminder', () {
      SystemNotificationService.debugSetPortableWindows(false);
      final status = SystemNotificationService.statusForItem(
        targetType: 'todo',
        targetId: todo.id,
        rules: const [],
        todos: [todo],
        events: const <DiaryEntry>[],
        now: now,
        health: healthy,
      );
      expect(status.state, ItemReminderDeliveryState.none);
      expect(status.nextFireAt, isNull);
    });

    test('returns needsAction when notification permissions require attention', () {
      SystemNotificationService.debugSetPortableWindows(false);
      final status = SystemNotificationService.statusForItem(
        targetType: 'todo',
        targetId: todo.id,
        rules: [rule],
        todos: [todo],
        events: const [],
        now: now,
        health: missingPermission,
      );
      expect(status.state, ItemReminderDeliveryState.needsAction);
      expect(status.nextFireAt, DateTime(2026, 6, 1, 17, 0));
      expect(status.tooltip, missingPermission.actionMessage);
    });

    test('returns portableTrayOnly on portable Windows and scheduled elsewhere', () {
      SystemNotificationService.debugSetPortableWindows(true);
      final portable = SystemNotificationService.statusForItem(
        targetType: 'todo',
        targetId: todo.id,
        rules: [rule],
        todos: [todo],
        events: const [],
        now: now,
        health: healthy,
      );
      expect(portable.state, ItemReminderDeliveryState.portableTrayOnly);
      expect(portable.tooltip, contains('托盘运行'));

      SystemNotificationService.debugSetPortableWindows(false);
      final scheduled = SystemNotificationService.statusForItem(
        targetType: 'todo',
        targetId: todo.id,
        rules: [rule],
        todos: [todo],
        events: const [],
        now: now,
        health: healthy,
      );
      expect(scheduled.state, ItemReminderDeliveryState.scheduled);
      expect(scheduled.tooltip, contains('静默横幅提醒'));
    });
  });

  testWidgets('ReminderStatusCard sends test silent notification when tapped', (
    tester,
  ) async {
    late Directory hiveDir;
    await tester.runAsync(() async {
      hiveDir = await Directory.systemTemp.createTemp('zen-notif-card-');
      Hive.init(hiveDir.path);
      for (final name in LocalDataService.boxNames) {
        await Hive.openBox(name);
      }
    });
    SharedPreferences.setMockInitialValues({});
    addTearDown(() async {
      await Hive.close();
      if (hiveDir.existsSync()) {
        await hiveDir.delete(recursive: true);
      }
    });

    final adapter = _RecordingAdapter();
    SystemNotificationService.debugUseSchedulingAdapter(adapter);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          notificationHealthProvider.overrideWith(
            (ref) async => const NotificationHealth(
              initialized: true,
              notificationsAllowed: true,
              exactAlarmsAllowed: true,
              windowsHasPackageIdentity: true,
              pendingCount: 0,
            ),
          ),
          snoozePreviewProvider.overrideWith((ref) async => const []),
        ],
        child: const MaterialApp(home: Scaffold(body: ReminderStatusCard())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('发送测试通知'), findsOneWidget);
    await tester.tap(find.text('发送测试通知'));
    await tester.pumpAndSettle();

    expect(adapter.shown, hasLength(1));
    expect(adapter.shown.single.title, 'ZenDiary 测试提醒');
    expect(find.text('已发送测试静默横幅通知'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
