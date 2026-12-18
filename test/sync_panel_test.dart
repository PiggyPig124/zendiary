import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/services/sync_models.dart';
import 'package:zendiary/services/sync_service.dart';
import 'package:zendiary/services/local_data_service.dart';
import 'package:zendiary/views/settings/sync_panel.dart';
import 'sync_service_test.dart' show MemoryServer, MemoryTransport;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late SyncService engine;
  late MemoryServer server;
  final connection = SyncConnection(
    endpoint: 'https://example.invalid:18443',
    token: List.filled(64, 'a').join(),
    certificate: '-----BEGIN CERTIFICATE-----\ntest\n-----END CERTIFICATE-----',
  );
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('zen-sync-panel-');
    Hive.init(directory.path);
    final boxes = <String, Box>{};
    for (final box in syncBoxes) {
      boxes[box] = await Hive.openBox(box);
    }
    await Hive.openBox('settings_box');
    server = MemoryServer();
    engine = SyncService(
      boxes: boxes,
      stateBox: await Hive.openBox(syncStateBoxName),
      transportFactory: (_) => MemoryTransport(server),
    );
    SyncService.instance = engine;
  });
  tearDown(() async {
    await engine.dispose();
    SyncService.instance = null;
    await Hive.close();
    await directory.delete(recursive: true);
  });
  testWidgets(
    'phone pairing UI accepts a private code, syncs and exposes device controls without showing the secret',
    (tester) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ZenTheme.lightTheme,
            home: const Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(18),
                child: SyncPanel(),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), connection.code);
      await tester.runAsync(() async {
        await tester.tap(find.text('连接并合并数据'));
        final timeout = DateTime.now().add(const Duration(seconds: 5));
        while (engine.status.lastSuccess == null &&
            DateTime.now().isBefore(timeout)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('复制连接码'), findsOneWidget);
      expect(find.text('断开连接'), findsOneWidget);
      expect(find.text(connection.token), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  test(
    'resetting this device disconnects before clearing and does not upload deletion tombstones',
    () async {
      await engine.connect(connection);
      await engine.boxes['todo_box_v2']!.put('task', {
        'id': 'task',
        'title': 'keep remotely',
      });
      await engine.syncNow();
      expect(server.records.values.single['data']['title'], 'keep remotely');
      await LocalDataService.clearV2Workspace();
      await engine.syncNow();
      expect(engine.connection, isNull);
      expect(engine.boxes['todo_box_v2']!.isEmpty, isTrue);
      expect(server.records.values.single['data']['title'], 'keep remotely');
    },
  );
}
