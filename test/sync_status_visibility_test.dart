import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/notification_provider.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/providers/sync_provider.dart';
import 'package:zendiary/services/local_data_service.dart';
import 'package:zendiary/services/sync_models.dart';
import 'package:zendiary/services/sync_service.dart';
import 'package:zendiary/services/system_notification_service.dart';
import 'package:zendiary/views/settings/sync_panel.dart';
import 'package:zendiary/views/workspace/reminder_status_card.dart';
import 'package:zendiary/views/workspace/workspace_status_bar.dart';

class _InMemorySyncServer {
  final records = <String, Map<String, dynamic>>{};
  final history = <int, Map<String, dynamic>>{};
  int revision = 0;

  Future<Map<String, dynamic>> exchange(Map<String, dynamic> request) async {
    final acks = <Map<String, dynamic>>[];
    for (final raw in request['changes'] as List) {
      final op = jsonMap(raw);
      final key = recordKey(op['box'], op['id']);
      final accepted = {
        'box': op['box'],
        'id': op['id'],
        'revision': ++revision,
        'data': op['data'],
      };
      records[key] = jsonMap(accepted);
      history[revision] = jsonMap(accepted);
      acks.add({
        'opId': op['opId'],
        'status': 'ok',
        'record': accepted,
      });
    }
    return {
      'protocol': 1,
      'cursor': revision,
      'hasMore': false,
      'acks': acks,
      'records': const <dynamic>[],
    };
  }
}

class _InMemoryTransport implements SyncTransport {
  final _InMemorySyncServer server;
  _InMemoryTransport(this.server);

  @override
  Future<Map<String, dynamic>> exchange(Map<String, dynamic> request) =>
      server.exchange(request);

  @override
  void close() {}
}

class _FixedSyncStatusNotifier extends SyncStatusNotifier {
  final SyncStatus fixed;
  _FixedSyncStatusNotifier(this.fixed);

  @override
  SyncStatus build() => fixed;
}

class _FixedTodoNotifier extends TodoListNotifier {
  final List<TodoTask> initial;
  _FixedTodoNotifier(this.initial);

  @override
  List<TodoTask> build() => initial;
}

class _FixedDiaryNotifier extends DiaryNotifier {
  @override
  List<DiaryEntry> build() => const [];
}

class _FixedReminderNotifier extends ReminderRuleNotifier {
  final List<ReminderRule> initial;
  _FixedReminderNotifier(this.initial);

  @override
  List<ReminderRule> build() => initial;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SyncStatus.inSync and syncLabel reflect pending uploads and sync states', () {
    final syncedAt = DateTime(2026, 6, 1, 14, 30);
    final hhmm = DateFormat('HH:mm').format(syncedAt.toLocal());

    expect(const SyncStatus(connected: false).inSync, isFalse);
    expect(syncLabel(const SyncStatus(connected: false)), '连接自己的其他设备');

    expect(
      syncLabel(SyncStatus(connected: true, running: true, lastSuccess: syncedAt)),
      '正在同步',
    );
    expect(
      syncLabel(SyncStatus(connected: true, conflicts: 2, lastSuccess: syncedAt)),
      '2 处改动需要核对',
    );
    expect(
      syncLabel(const SyncStatus(connected: true, error: 'offline', pendingUploads: 3)),
      '暂未同步 · 3 项待传',
    );
    expect(
      syncLabel(const SyncStatus(connected: true, error: 'offline', pendingUploads: 0)),
      '暂未同步 · 本机改动已保留',
    );
    expect(
      syncLabel(const SyncStatus(connected: true, deferred: true)),
      '编辑中 · 返回列表后接收更新',
    );

    final pending = SyncStatus(
      connected: true,
      pendingUploads: 2,
      lastSuccess: syncedAt,
    );
    expect(pending.inSync, isFalse);
    expect(syncLabel(pending), '待上传 2 项');

    expect(syncLabel(const SyncStatus(connected: true)), '等待首次同步');

    final ok = SyncStatus(connected: true, lastSuccess: syncedAt);
    expect(ok.inSync, isTrue);
    expect(syncLabel(ok), '已同步 $hhmm · 两端一致');
  });

  test('SyncService updates pendingUploads immediately on local write and clears after sync', () async {
    final dir = await Directory.systemTemp.createTemp('zen-sync-vis-');
    Hive.init(dir.path);
    final boxes = <String, Box>{
      for (final name in syncBoxes) name: await Hive.openBox('client_$name'),
    };
    final stateBox = await Hive.openBox('client_sync_state');
    final server = _InMemorySyncServer();
    final service = SyncService(
      boxes: boxes,
      stateBox: stateBox,
      transportFactory: (_) => _InMemoryTransport(server),
    );
    addTearDown(() async {
      await service.dispose();
      await Hive.close();
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    await service.connect(
      SyncConnection(
        endpoint: 'https://example.invalid:18443',
        token: List.filled(64, 'a').join(),
        certificate: '-----BEGIN CERTIFICATE-----\ntest\n-----END CERTIFICATE-----',
      ),
    );
    service.start();
    await service.syncNow();
    expect(service.status.inSync, isTrue);
    expect(service.status.pendingUploads, 0);

    final emitted = <SyncStatus>[];
    final sub = service.events.listen(emitted.add);
    addTearDown(sub.cancel);

    await boxes['todo_box_v2']!.put('todo-1', {
      'id': 'todo-1',
      'title': '待上传作业',
      'isCompleted': false,
      'isArchived': false,
      'completedAt': null,
      'context': {'progress': '', 'nextStep': ''},
    });
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(service.status.pendingUploads, 1);
    expect(service.status.inSync, isFalse);

    await service.syncNow();
    expect(service.status.pendingUploads, 0);
    expect(service.status.inSync, isTrue);
  });

  testWidgets('WorkspaceStatusBar renders sync and reminder pills and opens both modals', (
    tester,
  ) async {
    late Directory dir;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('zen-status-bar-');
      Hive.init(dir.path);
      for (final name in LocalDataService.boxNames) {
        await Hive.openBox(name);
      }
    });
    SharedPreferences.setMockInitialValues({});
    addTearDown(() async {
      await Hive.close();
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    final now = DateTime(2026, 6, 1, 9, 0);
    final todo = TodoTask(
      id: 't1',
      title: '今日提交实验报告',
      createdAt: now,
      deadline: DateTime(2026, 6, 1, 20, 0),
    );
    final rule = ReminderRule(
      id: 'todo-deadline-t1',
      title: todo.title,
      targetType: 'todo',
      targetId: todo.id,
      anchorTime: DateTime(2026, 6, 1, 20, 0),
      advanceMinutes: const [60],
      status: 'active',
    );
    SystemNotificationService.debugSetPortableWindows(false);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentTimeProvider.overrideWithBuild((_, _) => now),
          todoListProvider.overrideWith(() => _FixedTodoNotifier([todo])),
          allEntriesProvider.overrideWith(_FixedDiaryNotifier.new),
          reminderRuleProvider.overrideWith(() => _FixedReminderNotifier([rule])),
          syncStatusProvider.overrideWith(
            () => _FixedSyncStatusNotifier(
              SyncStatus(
                connected: true,
                pendingUploads: 2,
                lastSuccess: DateTime(2026, 6, 1, 8, 50),
              ),
            ),
          ),
          notificationHealthProvider.overrideWith(
            (ref) async => const NotificationHealth(
              initialized: true,
              notificationsAllowed: true,
              exactAlarmsAllowed: true,
              windowsHasPackageIdentity: true,
              pendingCount: 1,
            ),
          ),
          snoozePreviewProvider.overrideWith((ref) async => const []),
        ],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: const Scaffold(body: WorkspaceStatusBar()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('待上传 2 项'), findsOneWidget);
    expect(find.text('今日待提醒 1 条'), findsOneWidget);

    await tester.tap(find.text('今日待提醒 1 条'));
    await tester.pumpAndSettle();
    expect(find.byType(ReminderStatusCard), findsOneWidget);
    expect(find.text('发送测试通知'), findsOneWidget);

    Navigator.of(tester.element(find.byType(ReminderStatusCard))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('待上传 2 项'));
    await tester.pumpAndSettle();
    expect(find.byType(SyncPanel), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
