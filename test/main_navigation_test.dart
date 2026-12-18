import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/providers/chat_provider.dart';
import 'package:zendiary/services/local_data_service.dart';
import 'package:zendiary/views/main_layout.dart';
import 'package:zendiary/views/chat/chat_view.dart';
import 'package:zendiary/views/reminder/reminder_manager_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('zen-navigation-');
    Hive.init(directory.path);
    for (final box in [
      DBService.diaryBoxName,
      DBService.todoBoxName,
      DBService.noteBoxName,
      DBService.settingsBoxName,
      DBService.reminderRuleBoxName,
    ]) {
      await Hive.openBox(box);
    }
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => directory.path,
        );
  });

  tearDown(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  testWidgets(
    'short desktop keeps all destinations reachable without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ZenTheme.lightTheme,
            home: const MainLayout(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('首页'), findsWidgets);
      expect(find.text('全部事项'), findsWidgets);
      expect(find.text('修改记录'), findsOneWidget);
      final chat = find.text('AI 对话');
      await tester.ensureVisible(chat);
      await tester.tap(chat);
      await tester.pumpAndSettle();
      expect(find.byType(ChatView), findsOneWidget);
      final reminders = find.text('提醒管理');
      await tester.ensureVisible(reminders);
      await tester.tap(reminders);
      await tester.pumpAndSettle();
      expect(find.byType(ReminderManagerView), findsOneWidget);
      final history = find.text('修改记录');
      await tester.ensureVisible(history);
      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(find.text('修改记录'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'phone has one direct add action and an explicit path back from settings',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ZenTheme.lightTheme,
            home: const MainLayout(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(find.text('记录'), findsOneWidget);
      await tester.tap(find.text('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byTooltip('返回上一页'), findsOneWidget);
      await tester.tap(find.byTooltip('返回上一页'));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      await tester.tap(find.text('事项'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1,
      );
      await tester.tap(find.text('记录'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'fresh workspace clears chat and undo history while keeping AI settings',
    () async {
      final settings = Hive.box(DBService.settingsBoxName);
      await settings.put(chatSessionsStorageKey, [
        {'id': 'old-chat', 'title': '旧对话', 'messages': []},
      ]);
      await settings.put('workspace_action_change_log_v1', [
        {'id': 'old-change'},
      ]);
      await settings.put('ai_settings', {'modelName': 'my-model'});
      await LocalDataService.clearV2Workspace();
      expect(settings.containsKey(chatSessionsStorageKey), isFalse);
      expect(settings.containsKey('workspace_action_change_log_v1'), isFalse);
      expect(settings.get('ai_settings'), {'modelName': 'my-model'});
    },
  );
}
