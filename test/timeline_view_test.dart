import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/recurrence_override.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/views/timeline/timeline_view.dart';
import 'package:zendiary/views/timeline/timeline_data.dart';
import 'package:zendiary/views/timeline/timeline_shared.dart';
import 'package:zendiary/views/timeline/month_view.dart';
import 'package:zendiary/views/timeline/day_view.dart';

class _TimelineRuleNotifier extends ReminderRuleNotifier {
  @override
  List<ReminderRule> build() => const [];
}

class _TimelineRuleDataNotifier extends ReminderRuleNotifier {
  final List<ReminderRule> data;

  _TimelineRuleDataNotifier(this.data);

  @override
  List<ReminderRule> build() => data;
}

class _TimelineTodoNotifier extends TodoListNotifier {
  @override
  List<TodoTask> build() => const [];
}

class _TimelineTodoDataNotifier extends TodoListNotifier {
  final List<TodoTask> data;

  _TimelineTodoDataNotifier(this.data);

  @override
  List<TodoTask> build() => data;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('completed recurring class remains visible on the day timeline', () {
    final event = DiaryEntry(
      id: 'recurring-lecture',
      content: 'Introduction to Financial Accounting · Lecture',
      timestamp: DateTime(2026, 9, 1, 16),
      category: 'event',
      eventTime: DateTime(2026, 9, 1, 16),
    );
    final rule = ReminderRule(
      id: 'recurring-lecture-rule',
      title: event.content,
      targetType: 'event',
      targetId: event.id,
      scheduleType: 'weekly',
      anchorTime: event.eventTime,
      byDay: const [DateTime.tuesday],
      overrides: [
        RecurrenceOverride(
          originalDate: DateTime(2026, 9, 8),
          isCompleted: true,
          completedAt: DateTime(2026, 9, 8, 16, 5),
        ),
      ],
    );

    final summary = buildTimelineDaySummary(
      day: DateTime(2026, 9, 8),
      events: [event],
      todos: const [],
      rules: [rule],
    );

    expect(summary.events, hasLength(1));
    expect(summary.events.single.isCompleted, isTrue);
    expect(summary.items.single.isCompleted, isTrue);
  });

  test(
    'timed todo spans opening through deadline without deadline duplicate',
    () {
      final quiz = TodoTask(
        id: 'ge2262-quiz-1',
        title: '[GE2262] Quiz 1',
        createdAt: DateTime(2026, 9, 1),
        taskKind: TaskKind.timed,
        opensAt: DateTime(2026, 9, 18, 21),
        attentionDate: DateTime(2026, 9, 18),
        deadline: DateTime(2026, 9, 20, 21),
      );

      TimelineDaySummary summary(int day) => buildTimelineDaySummary(
        day: DateTime(2026, 9, day),
        events: const [],
        todos: [quiz],
        floatingTodoPolicy: TimelineFloatingTodoPolicy.exclude,
        includeOverdueDeadlines: false,
      );

      expect(summary(17).items, isEmpty);
      expect(summary(18).actionTodos.single.id, quiz.id);
      expect(summary(18).items.single.meta, 'opens');
      expect(summary(18).items.single.time, DateTime(2026, 9, 18, 21));
      expect(summary(19).actionTodos.single.id, quiz.id);
      expect(summary(19).items.single.meta, 'active');
      expect(summary(20).deadlineTodos.single.id, quiz.id);
      expect(summary(20).actionTodos, isEmpty);
      expect(summary(20).items.single.type, TimelineDayItemType.deadline);
      expect(summary(21).items, isEmpty);
    },
  );

  testWidgets(
    'future opening day explains when a timed todo becomes available',
    (tester) async {
      await initializeDateFormatting('zh_CN', null);
      final quiz = TodoTask(
        id: 'future-quiz',
        title: '[GE2262] Quiz 1',
        createdAt: DateTime(2026, 9, 1),
        taskKind: TaskKind.timed,
        opensAt: DateTime(2026, 9, 18, 21),
        attentionDate: DateTime(2026, 9, 18),
        deadline: DateTime(2026, 9, 20, 21),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            timelineEntriesProvider.overrideWith((ref) => const []),
            todoListProvider.overrideWith(
              () => _TimelineTodoDataNotifier([quiz]),
            ),
            reminderRuleProvider.overrideWith(_TimelineRuleNotifier.new),
          ],
          child: MaterialApp(
            theme: ZenTheme.lightTheme,
            home: Scaffold(body: DayView(day: DateTime(2026, 9, 18))),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('[GE2262] Quiz 1'), findsOneWidget);
      expect(find.text('21:00 开放'), findsOneWidget);
    },
  );

  testWidgets('timeline multi-select exposes batch reschedule', (tester) async {
    final now = DateTime.now();
    final events = [
      DiaryEntry(
        id: 'timeline-batch-a',
        content: '离散数学',
        timestamp: now,
        category: 'event',
        eventTime: DateTime(now.year, now.month, now.day, 9),
        durationMinutes: 90,
      ),
      DiaryEntry(
        id: 'timeline-batch-b',
        content: '程序设计',
        timestamp: now,
        category: 'event',
        eventTime: DateTime(now.year, now.month, now.day, 14),
        durationMinutes: 60,
      ),
    ];

    await tester.binding.setSurfaceSize(const Size(1000, 760));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          timelineEntriesProvider.overrideWith((ref) => events),
          reminderRuleProvider.overrideWith(_TimelineRuleNotifier.new),
          todoListProvider.overrideWith(_TimelineTodoNotifier.new),
        ],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: const Scaffold(body: TimelineView()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('多选'));
    await tester.pumpAndSettle();

    expect(find.text('批量改期'), findsOneWidget);
    expect(find.text('离散数学'), findsOneWidget);
    expect(find.text('程序设计'), findsOneWidget);

    addTearDown(() => tester.binding.setSurfaceSize(null));
  });

  testWidgets('day view mirrors todays active unscheduled todos', (
    tester,
  ) async {
    await initializeDateFormatting('zh_CN', null);
    final now = DateTime.now();
    final todo = TodoTask(
      id: 'today-attention-todo',
      title: '今天已经开始关注的作业',
      createdAt: now.subtract(const Duration(days: 2)),
      attentionDate: DateTime(now.year, now.month, now.day),
      deadline: now.add(const Duration(days: 10)),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          timelineEntriesProvider.overrideWith((ref) => const []),
          todoListProvider.overrideWith(
            () => _TimelineTodoDataNotifier([todo]),
          ),
          reminderRuleProvider.overrideWith(_TimelineRuleNotifier.new),
        ],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: Scaffold(body: DayView(day: now)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('今天已经开始关注的作业'), findsOneWidget);
    expect(find.text('截止与待办'), findsOneWidget);
  });

  testWidgets('day view keeps completed todos available behind a summary', (
    tester,
  ) async {
    await initializeDateFormatting('zh_CN', null);
    final now = DateTime.now();
    final deadline = DateTime(now.year, now.month, now.day, 23);
    final active = TodoTask(
      id: 'active-todo',
      title: '仍需完成的作业',
      createdAt: now,
      deadline: deadline,
    );
    final completed = TodoTask(
      id: 'completed-todo',
      title: '已经完成的作业',
      createdAt: now,
      deadline: deadline,
      isCompleted: true,
      completedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          timelineEntriesProvider.overrideWith((ref) => const []),
          todoListProvider.overrideWith(
            () => _TimelineTodoDataNotifier([active, completed]),
          ),
          reminderRuleProvider.overrideWith(_TimelineRuleNotifier.new),
        ],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: Scaffold(body: DayView(day: now)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2 项安排'), findsOneWidget);
    expect(find.text('仍需完成的作业'), findsOneWidget);
    expect(find.text('已完成 1 项'), findsOneWidget);
    expect(find.text('已经完成的作业'), findsNothing);

    await tester.tap(find.text('已完成 1 项'));
    await tester.pumpAndSettle();
    expect(find.text('已经完成的作业'), findsOneWidget);
  });

  testWidgets('recurring occurrence dialog explains shared reminder rules', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ZenTheme.lightTheme,
        home: TimelineEventDialog(
          initialContent: '线性代数课',
          initialTime: DateTime(2026, 9, 7, 9),
          initialReminder: ReminderFormData.defaults(),
          reminderEditable: false,
          isEdit: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('提醒规则（整条重复安排）'), findsOneWidget);
    expect(find.textContaining('提醒设置沿用整条重复安排'), findsOneWidget);
    expect(find.text('提前提醒'), findsNothing);
  });

  testWidgets('event reminder editor exposes interval and monthly day rules', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(
        theme: ZenTheme.lightTheme,
        home: TimelineEventDialog(
          initialContent: '缴费提醒',
          initialTime: DateTime(2026, 9, 5, 9),
          initialReminder: ReminderFormData.defaults(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('每N天'), findsOneWidget);
    expect(find.text('每月'), findsOneWidget);
    await tester.ensureVisible(find.text('每月'));
    await tester.tap(find.text('每月'));
    await tester.pumpAndSettle();
    expect(find.text('几号'), findsOneWidget);
    expect(find.textContaining('31 号在短月按月底'), findsOneWidget);
    addTearDown(() => tester.binding.setSurfaceSize(null));
  });

  testWidgets('event reminder editor shows custom and multiple lead times', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(500, 900));
    await tester.pumpWidget(
      MaterialApp(
        theme: ZenTheme.lightTheme,
        home: TimelineEventDialog(
          initialContent: 'Hall Welcoming Party',
          initialTime: DateTime(2026, 9, 9, 19),
          initialReminder: const ReminderFormData(
            enabled: true,
            importance: 'important',
            disturbanceLevel: 'strong',
            scheduleType: 'once',
            advanceMinutes: [30, 10],
          ),
          isEdit: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('提醒时间（可多选）'), findsOneWidget);
    expect(find.text('30 分钟'), findsOneWidget);
    expect(find.text('10 分钟'), findsOneWidget);
    expect(
      find.textContaining('18:30（提前 30 分钟）、18:50（提前 10 分钟）'),
      findsOneWidget,
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
  });

  testWidgets('month view keeps archived items out of the month map', (
    tester,
  ) async {
    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month);
    final archivedEvent = DiaryEntry(
      id: 'archived-month-event',
      content: '已归档课程',
      timestamp: monthStart,
      category: 'event',
      eventTime: DateTime(monthStart.year, monthStart.month, 3, 9),
      isArchived: true,
    );
    final archivedTodo = TodoTask(
      id: 'archived-month-todo',
      title: '已归档作业',
      createdAt: monthStart,
      deadline: DateTime(monthStart.year, monthStart.month, 4, 18),
      isArchived: true,
      monthVisibility: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          timelineEntriesProvider.overrideWith((ref) => [archivedEvent]),
          todoListProvider.overrideWith(
            () => _TimelineTodoDataNotifier([archivedTodo]),
          ),
          reminderRuleProvider.overrideWith(_TimelineRuleNotifier.new),
        ],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: Scaffold(
            body: MonthView(monthStart: monthStart, onItemTap: null),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('已归档课程'), findsNothing);
    expect(find.text('已归档作业'), findsNothing);
  });

  testWidgets('month view surfaces important standalone reminders', (
    tester,
  ) async {
    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month);
    final reminder = ReminderRule(
      id: 'important-month-reminder',
      title: '缴交奖学金材料',
      importance: 'important',
      anchorTime: DateTime(monthStart.year, monthStart.month, 12, 10),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          timelineEntriesProvider.overrideWith((ref) => const []),
          todoListProvider.overrideWith(_TimelineTodoNotifier.new),
          reminderRuleProvider.overrideWith(
            () => _TimelineRuleDataNotifier([reminder]),
          ),
        ],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: Scaffold(
            body: MonthView(monthStart: monthStart, onItemTap: null),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('缴交奖学金材料'), findsOneWidget);
  });
}
