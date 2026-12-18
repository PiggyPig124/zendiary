import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/views/workspace/task_context_panel.dart';
import 'package:zendiary/views/workspace/today_todo_board.dart';
import 'package:zendiary/views/workspace/workspace_views.dart';
import 'package:zendiary/views/workspace/course_updates_dialog.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/providers/notification_provider.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/services/system_notification_service.dart';

class _FixedTime extends CurrentTimeNotifier {
  @override
  DateTime build() => DateTime(2026, 11, 14, 18);
}

class _MemoryRules extends ReminderRuleNotifier {
  @override
  List<ReminderRule> build() => [];
}

class _MemoryTodos extends TodoListNotifier {
  final List<TodoTask> todos;
  _MemoryTodos(this.todos);
  @override
  List<TodoTask> build() => todos;
}

class _FailingTodos extends TodoListNotifier {
  final TodoTask todo;
  _FailingTodos(this.todo);
  @override
  List<TodoTask> build() => [todo];
  @override
  Future<void> saveTodo(TodoTask updated) async {
    throw StateError('disk unavailable');
  }
}

void main() {
  testWidgets(
    'missing verification metadata is not presented as a task warning',
    (tester) async {
      final oldTask = TodoTask(
        id: 'old',
        title: '[CB2100] Existing task',
        createdAt: DateTime(2026, 11, 14),
        deadline: DateTime(2026, 11, 14, 23, 59),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TodayTodoBoard(
              todos: [oldTask],
              now: DateTime(2026, 11, 14, 18),
              emptyText: '',
              onToggle: (_) {},
              onOpen: (_) {},
              onEdit: (_) {},
              onClose: (_) {},
            ),
          ),
        ),
      );
      expect(find.text(oldTask.title), findsOneWidget);
      expect(find.text('今天截止'), findsOneWidget);
      expect(find.text('待核实'), findsNothing);
      expect(find.text('未记录核查'), findsNothing);
      expect(oldTask.context.informationStatus, InformationStatus.unverified);
    },
  );

  testWidgets(
    'near deadlines have a separate visual group while later tasks remain available',
    (tester) async {
      final today = TodoTask(
        id: 'today',
        title: 'Due tonight',
        createdAt: DateTime(2026, 11, 14),
        deadline: DateTime(2026, 11, 14, 23, 59),
      );
      final next = TodoTask(
        id: 'next',
        title: 'Next week',
        createdAt: DateTime(2026, 11, 14),
        deadline: DateTime(2026, 11, 20),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TodayTodoBoard(
              todos: [today, next],
              now: DateTime(2026, 11, 14, 18),
              emptyText: '',
              onToggle: (_) {},
              onOpen: (_) {},
              onEdit: (_) {},
              onClose: (_) {},
            ),
          ),
        ),
      );
      expect(find.text('Due tonight'), findsOneWidget);
      expect(find.text('Next week'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('今天截止')).dy,
        lessThan(tester.getTopLeft(find.text('其他待办')).dy),
      );
    },
  );

  final todo = TodoTask(
    id: 'test',
    title: '[GE2262] Assignment',
    createdAt: DateTime(2026, 11, 14),
    context: const TaskContext(
      course: 'GE2262',
      informationStatus: InformationStatus.tentative,
      nextStep: '检查第 3 题',
    ),
  );

  testWidgets('course filter keeps the later section discoverable on a phone', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final later = TodoTask(
      id: 'later',
      title: '[GE2262] Future quiz',
      createdAt: DateTime(2026, 11, 14),
      attentionDate: DateTime(2026, 12, 1),
    );
    final other = TodoTask(
      id: 'other',
      title: '[CB2100] Case study',
      createdAt: DateTime(2026, 11, 14),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          todoListProvider.overrideWith(
            () => _MemoryTodos([todo, later, other]),
          ),
          reminderRuleProvider.overrideWith(_MemoryRules.new),
          timelineEntriesProvider.overrideWith((ref) => []),
          currentTimeProvider.overrideWith(_FixedTime.new),
          snoozePreviewProvider.overrideWith((ref) async => []),
          notificationHealthProvider.overrideWith(
            (ref) async => const NotificationHealth(
              initialized: true,
              notificationsAllowed: true,
              exactAlarmsAllowed: true,
              windowsHasPackageIdentity: true,
              pendingCount: 0,
            ),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: TodayView())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'GE2262'));
    await tester.pumpAndSettle();
    expect(find.text('[CB2100] Case study'), findsNothing);
    expect(find.text('[GE2262] Assignment'), findsOneWidget);
    await tester.tap(find.text('查看之后 · 1'));
    await tester.pumpAndSettle();
    expect(find.text('[GE2262] Future quiz'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('course correction previews changes before any task is written', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(
      overrides: [
        todoListProvider.overrideWith(() => _MemoryTodos([todo])),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showCourseUpdates(context),
                child: const Text('核对'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('核对'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('[GE2262] Assignment'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '测试公告，最终日期尚待公布');
    await tester.tap(find.text('查看变化'));
    await tester.pumpAndSettle();
    expect(find.textContaining('来源说明：'), findsOneWidget);
    expect(find.text('确认保存'), findsOneWidget);
    expect(container.read(todoListProvider).single.context.sourceNote, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('today exposes tentative facts and the user-written next step', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TodayTodoBoard(
            todos: [todo],
            now: DateTime(2026, 11, 14),
            emptyText: '',
            onToggle: (_) {},
            onOpen: (_) {},
            onEdit: (_) {},
            onClose: (_) {},
          ),
        ),
      ),
    );
    expect(find.textContaining('大纲暂定'), findsOneWidget);
    expect(find.textContaining('下次接着：检查第 3 题'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('progress editor preserves typed text after persistence fails', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [todoListProvider.overrideWith(() => _FailingTodos(todo))],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TaskContextPanel(todoId: 'test'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('记录进度'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Finished question 4');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('Finished question 4'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('输入已保留'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
