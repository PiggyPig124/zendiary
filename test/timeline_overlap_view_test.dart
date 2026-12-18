import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/views/timeline/day_view.dart';
import 'package:zendiary/views/timeline/week_view.dart';

class _Todos extends TodoListNotifier {
  @override
  List<TodoTask> build() => [];
}

class _Rules extends ReminderRuleNotifier {
  @override
  List<ReminderRule> build() => [];
}

void main() {
  testWidgets(
    'week includes an entire overlap group beyond the preview limit',
    (tester) async {
      await initializeDateFormatting('zh_CN');
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final day = DateTime(2026, 9, 7);
      final events = List.generate(
        8,
        (i) => DiaryEntry(
          id: 'week-$i',
          content: '并行事项 $i',
          category: 'event',
          timestamp: day,
          eventTime: day.add(const Duration(hours: 11)),
          durationMinutes: 60,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            timelineEntriesProvider.overrideWithValue(events),
            todoListProvider.overrideWith(_Todos.new),
            reminderRuleProvider.overrideWith(_Rules.new),
          ],
          child: MaterialApp(
            theme: ZenTheme.lightTheme,
            home: Scaffold(body: WeekView(weekStart: day)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('同时段'), findsWidgets);
      expect(find.text('11:00–12:00'), findsWidgets);
      for (var i = 0; i < 8; i++) {
        final title = find.text('并行事项 $i');
        await tester.scrollUntilVisible(
          title,
          70,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(title, findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );
  for (final scenario in [(390.0, 3), (1100.0, 3), (1100.0, 8)]) {
    final (width, count) = scenario;
    testWidgets(
      'overlapping events remain independently reachable at $width with $count events',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final day = DateTime(2026, 9, 10);
        final events = List.generate(
          count,
          (i) => DiaryEntry(
            id: 'event-$i',
            content: '安排 ${i + 1}',
            category: 'event',
            timestamp: day,
            eventTime: day.add(Duration(hours: 11, minutes: i * 10)),
            durationMinutes: 60,
          ),
        );
        final tapped = <String>[];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [reminderRuleProvider.overrideWith(_Rules.new)],
            child: MaterialApp(
              theme: ZenTheme.lightTheme,
              home: Scaffold(
                body: SingleChildScrollView(
                  child: DayTimelineSection(
                    day: day,
                    events: events,
                    onEdit: (_) {},
                    onItemTap: (item) => tapped.add(item.id),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('同时段 · $count 项'), findsOneWidget);
        for (var i = 0; i < count; i++) {
          final title = find.text('安排 ${i + 1}');
          await tester.ensureVisible(title);
          await tester.pumpAndSettle();
          await tester.tap(title);
          // Rows also support double-tap editing; allow single-tap recognition.
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();
        }
        expect(tapped, List.generate(count, (i) => 'event-$i'));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
