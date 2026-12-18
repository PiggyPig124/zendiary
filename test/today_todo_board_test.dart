import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/views/workspace/today_missed_section.dart';
import 'package:zendiary/views/workspace/today_todo_board.dart';
import 'package:zendiary/views/workspace/workspace_views.dart';

class _BoardClock extends CurrentTimeNotifier {
  _BoardClock(this.value);

  final DateTime value;

  @override
  DateTime build() => value;
}

class _BoardTodos extends TodoListNotifier {
  _BoardTodos(this.initial);

  final List<TodoTask> initial;

  @override
  List<TodoTask> build() => initial;
}

class _BoardRules extends ReminderRuleNotifier {
  @override
  List<ReminderRule> build() => const [];
}

class _SeededBoardRules extends ReminderRuleNotifier {
  _SeededBoardRules(this.initial);

  final List<ReminderRule> initial;

  @override
  List<ReminderRule> build() => initial;
}

class _BoardDay extends DayBoundaryNotifier {
  _BoardDay(this.value);

  final DateTime value;

  @override
  DateTime build() => value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 9, 5, 9);

  testWidgets('puts task context and all primary actions on the task row', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final todo = TodoTask(
      id: 'board-task',
      title: '整理实验数据',
      createdAt: now,
      scheduledAt: DateTime(2026, 9, 5, 10, 30),
      estimatedMinutes: 45,
      deadline: DateTime(2026, 9, 6, 18),
    );
    TodoTask? toggled;
    TodoTask? opened;

    await tester.pumpWidget(
      MaterialApp(
        theme: ZenTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TodayTodoBoard(
                todos: [todo],
                now: now,
                emptyText: '没有待办',
                onToggle: (value) => toggled = value,
                onOpen: (value) => opened = value,
                onEdit: (_) {},
                onClose: (_) {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('待办 (1)'), findsOneWidget);
    expect(find.text('今天可以做'), findsNothing);
    expect(find.textContaining('安排 10:30'), findsNothing);
    expect(find.textContaining('约 45 分钟'), findsOneWidget);
    expect(find.textContaining('明天截止'), findsOneWidget);

    await tester.tap(find.byType(Checkbox));
    expect(toggled, same(todo));
    await tester.tap(find.text(todo.title));
    expect(opened, same(todo));
  });

  testWidgets(
    'keeps expired tasks visible behind a collapsed counted section',
    (tester) async {
      final expired = TodoTask(
        id: 'expired-board-task',
        title: '补完实验报告',
        createdAt: now.subtract(const Duration(days: 1)),
        deadline: now.subtract(const Duration(minutes: 1)),
      );
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentTimeProvider.overrideWith(() => _BoardClock(now)),
            dayBoundaryProvider.overrideWith(() => _BoardDay(now)),
            timelineEntriesProvider.overrideWith((ref) => const []),
            todoListProvider.overrideWith(() => _BoardTodos([expired])),
            reminderRuleProvider.overrideWith(_BoardRules.new),
          ],
          child: MaterialApp(
            theme: ZenTheme.lightTheme,
            home: const Scaffold(body: TodayView()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('待办 (0)'), findsOneWidget);
      expect(find.text('已截止，待处理 (1)'), findsOneWidget);
      expect(find.text(expired.title), findsNothing);

      await tester.tap(find.text('已截止，待处理 (1)'));
      await tester.pumpAndSettle();
      expect(find.text(expired.title), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('projects a recurring task before checking for a missed block', (
    tester,
  ) async {
    final yesterdayAtSix = DateTime(2026, 9, 4, 18);
    final todo = TodoTask(
      id: 'daily-board-task',
      title: '每日阅读',
      createdAt: yesterdayAtSix,
      scheduledAt: yesterdayAtSix,
    );
    final rule = ReminderRule(
      id: 'daily-board-rule',
      title: todo.title,
      targetType: 'todo',
      targetId: todo.id,
      scheduleType: 'daily',
      anchorTime: yesterdayAtSix,
      advanceMinutes: const [0],
    );
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentTimeProvider.overrideWith(() => _BoardClock(now)),
          dayBoundaryProvider.overrideWith(() => _BoardDay(now)),
          timelineEntriesProvider.overrideWith((ref) => const []),
          todoListProvider.overrideWith(() => _BoardTodos([todo])),
          reminderRuleProvider.overrideWith(() => _SeededBoardRules([rule])),
        ],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: const Scaffold(body: TodayView()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(TodayTodoBoard),
        matching: find.text(todo.title),
      ),
      findsOneWidget,
    );
    expect(find.byType(TodayMissedSection), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
