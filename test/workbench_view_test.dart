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
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/task_collection_provider.dart';
import 'package:zendiary/services/local_data_service.dart';
import 'package:zendiary/views/main_layout.dart';
import 'package:zendiary/views/workspace/workbench_view.dart';
import 'package:zendiary/views/workspace/home_quick_capture_bar.dart';
import 'package:zendiary/views/workspace/task_collection_view.dart';

class _WorkbenchClock extends CurrentTimeNotifier {
  @override
  DateTime build() => DateTime(2026, 11, 14, 21);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  final now = DateTime(2026, 11, 14, 21);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('zen-workbench-');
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
    final tasks = [
      TodoTask(
        id: 'cpu',
        title: '[CS2115] Final Project — 16-bit processor',
        createdAt: now,
        attentionDate: DateTime(2026, 11, 2),
        deadline: DateTime(2026, 12, 1, 23, 59),
        context: const TaskContext(progress: '已完成指令解析模块', nextStep: '接着测试控制单元'),
      ),
      TodoTask(
        id: 'case',
        title: '[CB2100] Individual Case Study — Part II',
        createdAt: now,
      ),
      TodoTask(
        id: 'game',
        title: '[CS2310] Agentic Coding Project',
        createdAt: now,
        deadline: DateTime(2026, 11, 24, 23, 59),
      ),
      TodoTask(
        id: 'report',
        title: '[CS2613] IT Survey 书面报告',
        createdAt: now,
        deadline: DateTime(2026, 11, 22, 23, 59),
      ),
      TodoTask(
        id: 'review',
        title: '[GE2262] 复习 Quiz 4',
        createdAt: now,
        deadline: DateTime(2026, 11, 20, 21),
      ),
      TodoTask(
        id: 'today-sched',
        title: '[CS2115] 今晚联调指令译码器',
        createdAt: now,
        scheduledAt: DateTime(2026, 11, 14, 22),
      ),
      TodoTask(
        id: 'tmr-quiz',
        title: '[GE2262] 明天限时小测',
        createdAt: now,
        taskKind: TaskKind.timed,
        opensAt: DateTime(2026, 11, 15, 9),
        deadline: DateTime(2026, 11, 15, 21),
      ),
      TodoTask(id: 'lab', title: '申请实验室', createdAt: now),
      TodoTask(id: 'extra1', title: '整理笔记目录', createdAt: now),
      TodoTask(id: 'extra2', title: '预约答疑时间', createdAt: now),
      TodoTask(id: 'extra3', title: '检查实验环境', createdAt: now),
      TodoTask(id: 'extra4', title: '同步文献引用', createdAt: now),
      TodoTask(
        id: 'done',
        title: '[GE2262] Assignment 2',
        createdAt: now,
        isCompleted: true,
        completedAt: now,
        deadline: DateTime(2026, 11, 15, 21),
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

  Future<void> pump(
    WidgetTester tester,
    Size size, {
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [currentTimeProvider.overrideWith(_WorkbenchClock.new)],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const MainLayout(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'home renders chronological timeline sections with collapsed next week and done footer',
    (tester) async {
      await pump(tester, const Size(1440, 1100));
      expect(find.byType(WorkbenchView), findsOneWidget);
      expect(find.text('今天 · 1'), findsOneWidget);
      expect(find.text('明天 · 2'), findsOneWidget);
      expect(find.text('下周 (2)'), findsOneWidget);
      // Next week is collapsed by default.
      expect(find.textContaining('IT Survey 书面报告'), findsNothing);
      await tester.tap(find.text('下周 (2)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('IT Survey 书面报告'), findsOneWidget);

      expect(find.text('无时间待办 · 8'), findsOneWidget);
      expect(find.textContaining('今天完成 · 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'unscheduled overflow link opens the complete collection on open tab',
    (tester) async {
      await pump(tester, const Size(1440, 1000));
      await tester.ensureVisible(find.text('在全部事项中查看全部 8 项'));
      await tester.tap(find.text('在全部事项中查看全部 8 项'));
      await tester.pumpAndSettle();
      expect(find.byType(TaskCollectionView), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TaskCollectionView)),
      );
      expect(container.read(taskCollectionFilterProvider).state, 'open');
      expect(find.textContaining('Final Project — 16-bit processor'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'narrow phone supports larger text and completion undo through the course collection',
    (tester) async {
      await pump(tester, const Size(360, 800), textScale: 1.3);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('事项'));
      await tester.pumpAndSettle();
      expect(find.byType(TaskCollectionView), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'CB2100'));
      await tester.pumpAndSettle();
      expect(find.text('Individual Case Study — Part II'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.byType(Checkbox).first);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TaskCollectionView)),
      );
      expect(
        container
            .read(todoListProvider)
            .singleWhere((task) => task.id == 'case')
            .isCompleted,
        isTrue,
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('撤销'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(
        container
            .read(todoListProvider)
            .singleWhere((task) => task.id == 'case')
            .isCompleted,
        isFalse,
      );
      expect(find.text('Individual Case Study — Part II'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final size in [const Size(390, 844), const Size(1440, 1000)]) {
    testWidgets('renders the new workflow cleanly at ${size.width}', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [currentTimeProvider.overrideWith(_WorkbenchClock.new)],
          child: MaterialApp(
            theme: ZenTheme.lightTheme,
            home: const MainLayout(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'uses light two-column layout on wide screens and stacks cleanly on narrow screens',
    (tester) async {
      await pump(tester, const Size(1280, 900));
      final todayWide = tester.getTopLeft(find.text('今天 · 1'));
      final unscheduledWide = tester.getTopLeft(find.text('无时间待办 · 8'));
      expect(unscheduledWide.dx, greaterThan(todayWide.dx + 300));
      expect(find.text('今日概览'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());

      await pump(tester, const Size(390, 844));
      final todayNarrow = tester.getTopLeft(find.text('今天 · 1'));
      await tester.ensureVisible(find.text('无时间待办 · 8'));
      final unscheduledNarrow = tester.getTopLeft(find.text('无时间待办 · 8'));
      expect((unscheduledNarrow.dx - todayNarrow.dx).abs(), lessThan(40));
      expect(unscheduledNarrow.dy, greaterThan(todayNarrow.dy));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'inline HomeQuickCaptureBar submits on Enter and clears input',
    (tester) async {
      await pump(tester, const Size(1280, 900));
      final captureField = find.descendant(
        of: find.byType(HomeQuickCaptureBar),
        matching: find.byType(TextField),
      );
      expect(captureField, findsOneWidget);

      await tester.enterText(captureField, '随手记一下实验思路');
      await tester.pump();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeQuickCaptureBar)),
      );
      await tester.runAsync(() async {
        await tester.testTextInput.receiveAction(TextInputAction.send);
        final controller = tester.widget<TextField>(captureField).controller!;
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (controller.text.isNotEmpty &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(captureField).controller!.text,
        isEmpty,
      );
      expect(
        container
            .read(allEntriesProvider)
            .any((e) => e.content.contains('随手记一下实验思路')),
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
