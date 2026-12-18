import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/providers/task_collection_provider.dart';
import 'package:zendiary/services/local_data_service.dart';
import 'package:zendiary/services/task_collection_service.dart';
import 'package:zendiary/services/workspace_action_service.dart';
import 'package:zendiary/views/main_layout.dart';
import 'package:zendiary/views/todo/todo_create_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  final now = DateTime(2026, 11, 15, 10);
  late List<TodoTask> tasks;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'zen-collection-regression-',
    );
    Hive.init(directory.path);
    for (final name in LocalDataService.boxNames) {
      await Hive.openBox(name);
    }
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => directory.path,
        );
    tasks = [
      TodoTask(
        id: 'open',
        title: '[GE2262] 复习',
        createdAt: now,
        deadline: now.add(const Duration(days: 3)),
        context: const TaskContext(
          progress: '第3题',
          resources: ['https://example.com/notes'],
        ),
      ),
      TodoTask(
        id: 'done-old',
        title: '[GE2262] 旧完成',
        createdAt: now,
        isCompleted: true,
        completedAt: now.subtract(const Duration(days: 2)),
      ),
      TodoTask(
        id: 'done-new',
        title: '[GE2262] 新完成',
        createdAt: now,
        isCompleted: true,
        completedAt: now.subtract(const Duration(hours: 1)),
      ),
      TodoTask(
        id: 'legacy',
        title: '[GE2262] 无日期的旧完成',
        createdAt: now,
        isCompleted: true,
      ),
      TodoTask(
        id: 'closed',
        title: '[CS2310] 已关闭的测验',
        createdAt: now,
        isArchived: true,
        context: const TaskContext(progress: '保留进度', nextStep: '保留下一步'),
      ),
      TodoTask(
        id: 'closed-done',
        title: '[CS2310] 完成后关闭',
        createdAt: now,
        isArchived: true,
        isCompleted: true,
        completedAt: now.subtract(const Duration(days: 4)),
      ),
      TodoTask(
        id: 'pending',
        title: '[GE2262] 缺少日期但确实已做完',
        createdAt: now,
        taskKind: TaskKind.timed,
      ),
    ];
    for (final task in tasks) {
      await Hive.box(DBService.todoBoxName).put(task.id, task.toJson());
    }
  });
  tearDown(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  List<TodoTask> selected(String state, {String? group, String query = ''}) =>
      TaskCollectionService.select(
        tasks: tasks,
        rules: [],
        now: now,
        state: state,
        group: group,
        query: query,
      );

  test(
    'all is a disjoint union of unfinished, completed, and closed, including invalid and closed-completed records',
    () {
      final ids = [
        for (final state in ['open', 'done', 'archived'])
          ...selected(state).map((t) => t.id),
      ];
      expect(ids.length, tasks.length);
      expect(ids.toSet(), tasks.map((t) => t.id).toSet());
      expect(selected('all').length, tasks.length);
      expect(selected('archived', group: 'course:CS2310').length, 2);
      expect(selected('done', group: 'course:CS2310'), isEmpty);
    },
  );

  test(
    'completed history uses actual completion time and leaves unknown dates unknown',
    () {
      expect(selected('done').map((t) => t.id), [
        'done-new',
        'done-old',
        'legacy',
      ]);
      expect(selected('done').last.completedAt, isNull);
      expect(selected('all', query: '第3题').single.id, 'open');
      expect(selected('all', query: 'EXAMPLE.COM/NOTES').single.id, 'open');
    },
  );

  test(
    'unfinished tasks have a stable deadline order rather than storage order',
    () {
      final earlier = TodoTask(
        id: 'earlier',
        title: '更早截止',
        createdAt: now,
        deadline: now.add(const Duration(days: 1)),
      );
      tasks = [tasks.first, earlier];
      expect(selected('open').map((t) => t.id), ['earlier', 'open']);
      tasks = tasks.map((task) => task.copyWith(isArchived: true)).toList();
      expect(selected('archived').map((t) => t.id), ['earlier', 'open']);
    },
  );

  test(
    'status-only completion works for incomplete metadata and undo restores exact closed state and context',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(workspaceActionServiceProvider);
      for (final id in ['pending', 'closed', 'closed-done']) {
        final original = container
            .read(todoListProvider)
            .singleWhere((t) => t.id == id)
            .toJson();
        final completed = await service.execute('update_item', {
          'type': 'todo',
          'id': id,
          'isCompleted': true,
          'isArchived': false,
        });
        expect(completed['ok'], isTrue);
        final task = container
            .read(todoListProvider)
            .singleWhere((t) => t.id == id);
        expect(task.isCompleted, isTrue);
        expect(task.isArchived, isFalse);
        expect(
          (await service.undo(completed['changeId'] as String))['ok'],
          isTrue,
        );
        expect(
          container
              .read(todoListProvider)
              .singleWhere((t) => t.id == id)
              .toJson(),
          original,
        );
      }
      final invalidFact = await service.execute('update_item', {
        'type': 'todo',
        'id': 'pending',
        'title': '仍缺少日期',
      });
      expect(invalidFact['ok'], isFalse);
    },
  );

  test(
    'manual creation persists course and independent opening, deadline, and routine rules across reload',
    () async {
      final container = ProviderContainer();
      final task = TodoTask(
        id: 'manual',
        title: '手动添加的限时事项',
        createdAt: now,
        taskKind: TaskKind.timed,
        opensAt: now,
        deadline: now.add(const Duration(days: 3)),
        context: const TaskContext(course: 'CS2115'),
        tags: ['课程'],
      );
      await container
          .read(todoListProvider.notifier)
          .createTodo(
            task,
            routine: ReminderRule(
              id: 'manual-routine',
              title: task.title,
              targetType: 'todo',
              targetId: task.id,
              scheduleType: 'weekly',
              anchorTime: now,
              byDay: [now.weekday],
              disturbanceLevel: 'silent',
            ),
          );
      expect(
        container
            .read(todoListProvider)
            .singleWhere((t) => t.id == task.id)
            .toJson(),
        task.toJson(),
      );
      expect(
        container
            .read(reminderRuleProvider)
            .where((r) => r.targetId == task.id)
            .length,
        3,
      );
      container.dispose();
      await Hive.close();
      for (final name in LocalDataService.boxNames) {
        await Hive.openBox(name);
      }
      final restored = ProviderContainer();
      addTearDown(restored.dispose);
      expect(
        restored
            .read(todoListProvider)
            .singleWhere((t) => t.id == task.id)
            .toJson(),
        task.toJson(),
      );
      expect(
        restored
            .read(reminderRuleProvider)
            .where((r) => r.targetId == task.id)
            .length,
        3,
      );
    },
  );

  test(
    'failed manual save publishes no phantom task and does not replace an existing record',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(todoListProvider.notifier);
      await expectLater(notifier.createTodo(tasks.first), throwsStateError);
      await Hive.box(DBService.reminderRuleBoxName).close();
      await expectLater(
        notifier.createTodo(
          TodoTask(id: 'failed', title: '失败保存', createdAt: now),
        ),
        throwsA(anything),
      );
      expect(
        container.read(todoListProvider).any((t) => t.id == 'failed'),
        isFalse,
      );
      expect(Hive.box(DBService.todoBoxName).containsKey('failed'), isFalse);
    },
  );

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    String state = 'open',
    String? group,
    String query = '',
    double scale = 1,
  }) async {
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = ProviderContainer(
      overrides: [
        currentTimeProvider.overrideWithBuild((ref, notifier) => now),
      ],
    );
    addTearDown(container.dispose);
    container.read(navIndexProvider.notifier).setIndex(navIndexItems);
    container
        .read(taskCollectionFilterProvider.notifier)
        .select(state: state, group: group, query: query);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const MainLayout(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> disposeUi(WidgetTester tester) async {
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MainLayout)),
    );
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  }

  testWidgets(
    'closed-only course remains filterable and a visible checkbox completes it with exact undo',
    (tester) async {
      final container = await pump(
        tester,
        state: 'done_all',
        group: 'course:CS2310',
        scale: 1.3,
      );
      expect(tester.takeException(), isNull);
      expect(find.widgetWithText(ChoiceChip, 'CS2310'), findsOneWidget);
      expect(find.text('已关闭'), findsWidgets);
      await tester.runAsync(() async {
        await tester.tap(find.byType(Checkbox).first);
        await container.read(workspaceActionServiceProvider).execute(
          'get_item',
          {'type': 'todo', 'id': 'closed'},
        );
      });
      await tester.pumpAndSettle();
      final task = container
          .read(todoListProvider)
          .singleWhere((t) => t.id == 'closed');
      expect(task.isCompleted, isTrue);
      expect(task.isArchived, isFalse);
      await tester.runAsync(() async {
        await tester.tap(find.text('撤销'));
        await container.read(workspaceActionServiceProvider).execute(
          'get_item',
          {'type': 'todo', 'id': 'closed'},
        );
      });
      await tester.pumpAndSettle();
      final restored = container
          .read(todoListProvider)
          .singleWhere((t) => t.id == 'closed');
      expect(
        restored.toJson(),
        tasks.singleWhere((t) => t.id == 'closed').toJson(),
      );
      expect(tester.takeException(), isNull);
      await disposeUi(tester);
    },
  );

  testWidgets(
    'manual add works from a closed and searched list and reveals the saved item',
    (tester) async {
      final container = await pump(
        tester,
        state: 'archived',
        group: 'course:CS2310',
        query: '不会匹配',
      );
      await tester.tap(find.widgetWithText(FilledButton, '添加'));
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(TodoCreateDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), '新增手动测验');
      expect(tester.widget<TextField>(fields.at(1)).controller!.text, 'CS2310');
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(ElevatedButton, '创建'));
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (!container
                .read(todoListProvider)
                .any((task) => task.title == '新增手动测验') &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpAndSettle();
      expect(find.byType(TodoCreateDialog), findsNothing);
      final task = container
          .read(todoListProvider)
          .singleWhere((t) => t.title == '新增手动测验');
      expect(task.courseCode, 'CS2310');
      expect(task.context.informationStatus, InformationStatus.unverified);
      expect(container.read(taskCollectionFilterProvider).query, isEmpty);
      expect(container.read(taskCollectionFilterProvider).state, 'open');
      expect(find.text('新增手动测验'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await disposeUi(tester);
    },
  );

  testWidgets(
    'open tab groups into inline sections without filter dialog and clear filters resets to open',
    (tester) async {
      final container = await pump(tester, state: 'done', query: '不会匹配');
      expect(find.text('筛选'), findsNothing);
      final segmented = tester.widget<SegmentedButton<String>>(
        find.byType(SegmentedButton<String>).first,
      );
      expect(segmented.segments.map((s) => s.value), ['open', 'done_all']);
      expect(segmented.selected, {'done_all'});

      await tester.tap(find.text('未完成'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清除所有筛选'));
      await tester.pumpAndSettle();

      final filter = container.read(taskCollectionFilterProvider);
      expect(filter.state, 'open');
      expect(filter.group, isNull);
      expect(filter.query, isEmpty);
      expect(
        tester
            .widget<SegmentedButton<String>>(
              find.byType(SegmentedButton<String>).first,
            )
            .selected,
        {'open'},
      );
      expect(find.textContaining('正在关注 ·'), findsOneWidget);
      await disposeUi(tester);
    },
  );

  test(
    'completion through the action service preserves paused and recurring rules and reopens only completion-owned reminders',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final task = TodoTask(
        id: 'lifecycle',
        title: '提醒生命周期',
        createdAt: now,
        opensAt: now,
        deadline: now.add(const Duration(days: 2)),
      );
      await container
          .read(todoListProvider.notifier)
          .createTodo(
            task,
            routine: ReminderRule(
              id: 'routine',
              title: task.title,
              targetType: 'todo',
              targetId: task.id,
              scheduleType: 'daily',
              anchorTime: now,
            ),
          );
      for (final status in ['paused', 'disabled']) {
        container
            .read(reminderRuleProvider.notifier)
            .addRule(
              ReminderRule(
                id: status,
                title: status,
                targetType: 'todo',
                targetId: task.id,
                status: status,
                anchorTime: now,
                note: '自定义提醒',
              ),
            );
      }
      final service = container.read(workspaceActionServiceProvider);
      expect(
        (await service.execute('update_item', {
          'type': 'todo',
          'id': task.id,
          'isCompleted': true,
        }))['ok'],
        isTrue,
      );
      for (final rule
          in container
              .read(reminderRuleProvider)
              .where((rule) => rule.targetId == task.id)) {
        if (rule.id.startsWith('todo-')) {
          expect(rule.status, 'archived');
          expect(rule.archivedByCompletion, isTrue);
        } else {
          expect(rule.status, rule.id == 'routine' ? 'active' : rule.id);
        }
      }
      await service.execute('update_item', {
        'type': 'todo',
        'id': task.id,
        'progress': '完成后补充进度',
      });
      expect(
        container
            .read(reminderRuleProvider)
            .singleWhere((r) => r.id == 'todo-deadline-${task.id}')
            .status,
        'archived',
      );
      await service.execute('update_item', {
        'type': 'todo',
        'id': task.id,
        'isCompleted': false,
      });
      for (final rule
          in container
              .read(reminderRuleProvider)
              .where((rule) => rule.targetId == task.id)) {
        if (rule.id.startsWith('todo-')) {
          expect(rule.status, 'active');
          expect(rule.archivedByCompletion, isFalse);
        } else {
          expect(rule.status, rule.id == 'routine' ? 'active' : rule.id);
        }
      }
    },
  );

  testWidgets(
    'details complete a closed task through the same transition and expose undo on the host page',
    (tester) async {
      final container = await pump(
        tester,
        state: 'archived',
        group: 'course:CS2310',
      );
      await tester.tap(find.text('已关闭的测验'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('完成待办'));
      await tester.runAsync(() async {
        await tester.tap(find.text('完成待办'));
        await container.read(workspaceActionServiceProvider).execute(
          'get_item',
          {'type': 'todo', 'id': 'closed'},
        );
      });
      await tester.pumpAndSettle();
      final task = container
          .read(todoListProvider)
          .singleWhere((t) => t.id == 'closed');
      expect(task.isCompleted, isTrue);
      expect(task.isArchived, isFalse);
      expect(find.text('撤销'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('撤销'));
        await container.read(workspaceActionServiceProvider).execute(
          'get_item',
          {'type': 'todo', 'id': 'closed'},
        );
      });
      await tester.pumpAndSettle();
      expect(
        container
            .read(todoListProvider)
            .singleWhere((t) => t.id == 'closed')
            .toJson(),
        tasks.singleWhere((t) => t.id == 'closed').toJson(),
      );
      await disposeUi(tester);
    },
  );

  testWidgets(
    'failed form save keeps input, exposes error, and retry saves once',
    (tester) async {
      var attempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ZenTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => TodoCreateDialog(
                    onSave: (result) async {
                      attempts++;
                      if (attempts == 1) throw StateError('save failed');
                      expect(result.title, '保留输入');
                    },
                  ),
                ),
                child: const Text('打开表单'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开表单'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '保留输入');
      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();
      expect(find.text('保存失败，输入已保留，请重试。'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        '保留输入',
      );
      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.byType(TodoCreateDialog), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
