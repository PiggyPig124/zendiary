import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/models/change_record.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/change_log_provider.dart';
import 'package:zendiary/services/change_log_service.dart';
import 'package:zendiary/services/workspace_action_service.dart';
import 'package:zendiary/views/workspace/change_history_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory hiveDir;

  setUp(() async {
    hiveDir = await Directory.systemTemp.createTemp('zendiary-history-ui-');
    Hive.init(hiveDir.path);
    await Future.wait([
      Hive.openBox(DBService.settingsBoxName),
      Hive.openBox(DBService.diaryBoxName),
      Hive.openBox(DBService.todoBoxName),
      Hive.openBox(DBService.noteBoxName),
      Hive.openBox(DBService.reminderRuleBoxName),
    ]);
  });

  tearDown(() async {
    await Hive.close();
    if (hiveDir.existsSync()) {
      await hiveDir.delete(recursive: true);
    }
  });

  testWidgets('filters by source, expands diff, and undoes real todo change', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.runAsync(() async {
      final actionService = container.read(workspaceActionServiceProvider);
      final created = await actionService.execute(
        'create_item',
        {'type': 'todo', 'title': '复习线性代数第3章'},
        source: ChangeSource.agentCli,
      );
      expect(created['ok'], isTrue);

      final settingsBox = Hive.box(DBService.settingsBoxName);
      await ChangeLogService.append(
        settingsBox: settingsBox,
        source: ChangeSource.manual,
        operation: 'update',
        type: 'todo',
        id: 'todo-manual-sample',
        before: const {'title': '旧标题'},
        after: const {'title': '新标题'},
        records: const [
          {
            'resource': 'todo',
            'type': 'todo',
            'id': 'todo-manual-sample',
            'before': {'title': '旧标题'},
            'after': {'title': '新标题'},
          },
        ],
        summary: '更新旧标题',
      );
      container.invalidate(changeLogRevisionProvider);
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ChangeHistoryView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('复习线性代数第3章'), findsOneWidget);
    expect(find.text('更新旧标题'), findsOneWidget);

    // Filter to 手动.
    await tester.tap(find.widgetWithText(ChoiceChip, '手动'));
    await tester.pumpAndSettle();
    expect(find.text('更新旧标题'), findsOneWidget);
    expect(find.textContaining('复习线性代数第3章'), findsNothing);

    // Filter to 外部 Agent.
    await tester.tap(find.widgetWithText(ChoiceChip, '外部 Agent'));
    await tester.pumpAndSettle();
    expect(find.textContaining('复习线性代数第3章'), findsOneWidget);
    expect(find.text('更新旧标题'), findsNothing);

    // Expand diff details.
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.textContaining('修改后：'), findsOneWidget);
    expect(find.text('收起详情'), findsOneWidget);

    // Undo the created todo (create undo archives the created item).
    expect(container.read(todoListProvider).single.isArchived, isFalse);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(OutlinedButton, '撤销'));
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!container.read(todoListProvider).single.isArchived &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    expect(container.read(todoListProvider).single.isArchived, isTrue);
    expect(find.text('已撤销'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
