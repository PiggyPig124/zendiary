import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';

import 'package:zendiary/views/workspace/today_todo_board.dart';
import 'package:zendiary/views/workspace/workspace_views.dart';

class _FixedClock extends CurrentTimeNotifier {
  _FixedClock(this.initial);

  final DateTime initial;

  @override
  DateTime build() => initial;
}

class _MemoryTodos extends TodoListNotifier {
  _MemoryTodos(this.initial);

  final List<TodoTask> initial;

  @override
  List<TodoTask> build() => initial;

  @override
  void toggleTodo(String id) {
    state = [
      for (final todo in state)
        todo.id == id ? todo.copyWith(isCompleted: !todo.isCompleted) : todo,
    ];
  }

  @override
  void completeTodos(Iterable<String> ids, {required bool completed}) {
    state = [
      for (final todo in state)
        ids.contains(todo.id) ? todo.copyWith(isCompleted: completed) : todo,
    ];
  }

  @override
  void updateTodo(TodoTask updated) {
    state = [for (final todo in state) todo.id == updated.id ? updated : todo];
  }
}

class _EmptyRules extends ReminderRuleNotifier {
  @override
  List<ReminderRule> build() => const [];
}

class _SeededRules extends ReminderRuleNotifier {
  _SeededRules(this.rules);

  final List<ReminderRule> rules;

  @override
  List<ReminderRule> build() => rules;
}

class _FixedDay extends DayBoundaryNotifier {
  _FixedDay(this.day);

  final DateTime day;

  @override
  DateTime build() => day;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 9, 13, 10);

  Future<void> pumpToday(
    WidgetTester tester, {
    required List<DiaryEntry> events,
    required List<TodoTask> todos,
    List<ReminderRule> rules = const [],
    double width = 390,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentTimeProvider.overrideWith(() => _FixedClock(now)),
          dayBoundaryProvider.overrideWith(() => _FixedDay(now)),
          timelineEntriesProvider.overrideWith((ref) => events),
          todoListProvider.overrideWith(() => _MemoryTodos(todos)),
          reminderRuleProvider.overrideWith(
            rules.isEmpty ? _EmptyRules.new : () => _SeededRules(rules),
          ),
        ],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: const Scaffold(body: TodayView()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('today reminder is visible above the later backlog', (
    tester,
  ) async {
    final later = [
      for (var index = 0; index < 34; index++)
        TodoTask(
          id: 'later-$index',
          title: '以后再做 $index',
          createdAt: now,
          attentionDate: now.add(const Duration(days: 7)),
        ),
    ];
    final reminder = ReminderRule(
      id: 'auction-reminder',
      title: '看集合竞价价格',
      targetType: 'standalone',
      anchorTime: DateTime(2026, 9, 13, 10, 25),
      advanceMinutes: const [0],
    );
    await pumpToday(tester, events: const [], todos: later, rules: [reminder]);

    expect(find.text('今日提醒'), findsOneWidget);
    expect(find.text('看集合竞价价格').hitTestable(), findsOneWidget);
    expect(find.text('10:25'), findsOneWidget);
    expect(find.text('以后再做 0'), findsNothing);
  });

  testWidgets('shows real tasks before expanding a larger todo list', (
    tester,
  ) async {
    final todos = [
      for (var index = 0; index < 4; index++)
        TodoTask(
          id: 'todo-$index',
          title: '待办任务 ${index + 1}',
          createdAt: now.add(Duration(minutes: index)),
          deadline: now.add(Duration(days: index + 8)),
        ),
    ];
    await pumpToday(tester, events: const [], todos: todos);

    expect(find.text('查看全部待办 (4)'), findsOneWidget);
    for (var index = 1; index <= 3; index++) {
      expect(
        find.descendant(
          of: find.byType(TodayTodoBoard),
          matching: find.text('待办任务 $index'),
        ),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: find.byType(TodayTodoBoard),
        matching: find.text('待办任务 4'),
      ),
      findsNothing,
    );

    await tester.tap(find.text('查看全部待办 (4)'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(TodayTodoBoard),
        matching: find.text('待办任务 4'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('desktop also previews real tasks in a long list', (
    tester,
  ) async {
    final todos = [
      for (var index = 0; index < 4; index++)
        TodoTask(
          id: 'desktop-$index',
          title: '桌面待办 ${index + 1}',
          createdAt: now.add(Duration(minutes: index)),
          deadline: now.add(Duration(days: index + 8)),
        ),
    ];
    await pumpToday(tester, events: const [], todos: todos, width: 1100);

    final board = find.byType(TodayTodoBoard);
    for (var index = 1; index <= 3; index++) {
      expect(
        find.descendant(of: board, matching: find.text('桌面待办 $index')),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: board, matching: find.text('桌面待办 4')),
      findsNothing,
    );
    await tester.tap(find.text('查看全部待办 (4)'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: board, matching: find.text('桌面待办 4')),
      findsOneWidget,
    );
  });

  for (final width in [390.0, 1100.0]) {
    testWidgets(
      'keeps a locked assignment and week-ahead deadlines visible at $width',
      (tester) async {
        final assignment = TodoTask(
          id: 'locked-assignment',
          title: '[GE2262] Assignment 2',
          createdAt: now,
          taskKind: TaskKind.timed,
          opensAt: DateTime(2026, 9, 15, 21),
          attentionDate: DateTime(2026, 9, 15),
          deadline: DateTime(2026, 9, 17, 21),
        );
        final weekBoundary = TodoTask(
          id: 'week-boundary',
          title: '一周后截止的报告',
          createdAt: now,
          deadline: DateTime(2026, 9, 20, 23, 59),
        );
        final far = TodoTask(
          id: 'far-deadline',
          title: '下周之后的作业',
          createdAt: now,
          deadline: now.add(const Duration(days: 9)),
        );
        final persistent = TodoTask(
          id: 'persistent',
          title: '申请实验室',
          createdAt: now,
        );
        await pumpToday(
          tester,
          events: const [],
          width: width,
          todos: [
            for (var i = 1; i <= 3; i++)
              TodoTask(
                id: 'early-$i',
                title: '近期任务 $i',
                createdAt: now,
                deadline: now.add(Duration(days: i)),
              ),
            assignment,
            weekBoundary,
            far,
            persistent,
          ],
        );
        final board = find.byType(TodayTodoBoard);
        Finder title(TodoTask todo) =>
            find.descendant(of: board, matching: find.text(todo.title));
        expect(find.text('待办 (7)'), findsOneWidget);
        expect(title(assignment), findsOneWidget);
        expect(title(weekBoundary), findsOneWidget);
        expect(title(persistent), findsOneWidget);
        expect(title(far), findsNothing);
        expect(find.textContaining('尚未开放 · 9/15 21:00 开放'), findsOneWidget);
        expect(find.textContaining('9/17 21:00 截止'), findsOneWidget);
        expect(find.text('之后 (1)'), findsNothing);
        expect(find.textContaining('错过'), findsNothing);
        await tester.tap(find.text('查看全部待办 (7)'));
        await tester.pumpAndSettle();
        expect(title(far), findsOneWidget);
        await tester.tap(find.text('收起待办'));
        await tester.pumpAndSettle();
        expect(title(far), findsNothing);
        expect(title(assignment), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('keeps persistent todos visible when collapsed at $width', (
      tester,
    ) async {
      final dated = [
        for (var index = 0; index < 5; index++)
          TodoTask(
            id: 'dated-$index',
            title: '有截止日期的待办 ${index + 1}',
            createdAt: now,
            deadline: now.add(Duration(days: index + 8)),
          ),
      ];
      final persistent = [
        TodoTask(id: 'visa', title: '签证', createdAt: now),
        TodoTask(
          id: 'lab',
          title: '申请实验室',
          createdAt: now,
          attentionDate: now.subtract(const Duration(days: 1)),
        ),
      ];
      await pumpToday(
        tester,
        events: const [],
        todos: [...dated, ...persistent],
        width: width,
      );

      final board = find.byType(TodayTodoBoard);
      Finder title(TodoTask todo) =>
          find.descendant(of: board, matching: find.text(todo.title));
      void expectCollapsed() {
        expect(find.text('待办 (7)'), findsOneWidget);
        expect(find.text('查看全部待办 (7)'), findsOneWidget);
        for (final todo in [...dated.take(3), ...persistent]) {
          expect(title(todo), findsOneWidget);
        }
        for (final todo in dated.skip(3)) {
          expect(title(todo), findsNothing);
        }
      }

      expectCollapsed();
      await tester.tap(find.text('查看全部待办 (7)'));
      await tester.pumpAndSettle();
      for (final todo in [...dated, ...persistent]) {
        expect(title(todo), findsOneWidget);
      }
      await tester.tap(find.text('收起待办'));
      await tester.pumpAndSettle();
      expectCollapsed();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('does not offer collapse when all todos are persistent', (
    tester,
  ) async {
    final todos = [
      for (var index = 0; index < 5; index++)
        TodoTask(id: 'persistent-$index', title: '常驻待办 $index', createdAt: now),
    ];
    await pumpToday(tester, events: const [], todos: todos);

    expect(find.text('待办 (5)'), findsOneWidget);
    expect(find.text('查看全部待办 (5)'), findsNothing);
    expect(find.text('收起待办'), findsNothing);
    for (final todo in todos) {
      expect(find.text(todo.title), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('today completions stay crossed out beside pending tasks', (
    tester,
  ) async {
    final completed = TodoTask(
      id: 'today-done',
      title: '写完实验报告',
      createdAt: now,
      isCompleted: true,
      completedAt: now,
    );
    final previous = TodoTask(
      id: 'previous-done',
      title: '昨天做过的练习',
      createdAt: now,
      isCompleted: true,
      completedAt: now.subtract(const Duration(days: 1)),
    );
    await pumpToday(
      tester,
      events: const [],
      todos: [
        completed,
        previous,
        TodoTask(id: 'pending', title: '整理讲义', createdAt: now),
      ],
    );
    final board = find.byType(TodayTodoBoard);
    final doneTitle = find.descendant(
      of: board,
      matching: find.text(completed.title),
    );
    expect(doneTitle, findsOneWidget);
    expect(
      tester.widget<Text>(doneTitle).style?.decoration,
      TextDecoration.lineThrough,
    );
    expect(
      find.descendant(of: board, matching: find.text(previous.title)),
      findsNothing,
    );
    expect(find.text('待办 (2)'), findsOneWidget);
    expect(find.text('已完成 (1)'), findsOneWidget);
    expect(find.text('现在可以做'), findsNothing);
    expect(find.text('换一个'), findsNothing);
    final completedRow = find.ancestor(
      of: doneTitle,
      matching: find.byType(ListTile),
    );
    await tester.tap(
      find.descendant(of: completedRow, matching: find.byType(Checkbox)),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(doneTitle).style?.decoration,
      isNot(TextDecoration.lineThrough),
    );
    expect(find.text('待办 (2)'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(doneTitle).style?.decoration,
      TextDecoration.lineThrough,
    );
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(TodayView)),
    );
    expect(
      scope
          .read(todoListProvider)
          .firstWhere((todo) => todo.id == completed.id)
          .completedAt,
      now,
    );
  });
}
