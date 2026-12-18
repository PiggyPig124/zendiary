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
import 'package:zendiary/views/timeline/month_view.dart';

class _EmptyTodos extends TodoListNotifier {
  @override
  List<TodoTask> build() => const [];
}

class _EmptyRules extends ReminderRuleNotifier {
  @override
  List<ReminderRule> build() => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'month date details show an overnight event on its following day',
    (tester) async {
      await initializeDateFormatting('zh_CN');
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final start = DateTime(2026, 9, 18, 23, 30);
      final overnight = DiaryEntry(
        id: 'overnight-month-detail',
        content: 'Late-night study session',
        timestamp: start,
        category: 'event',
        eventTime: start,
        durationMinutes: 60,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            timelineEntriesProvider.overrideWithValue([overnight]),
            todoListProvider.overrideWith(_EmptyTodos.new),
            reminderRuleProvider.overrideWith(_EmptyRules.new),
          ],
          child: MaterialApp(
            theme: ZenTheme.lightTheme,
            home: Scaffold(
              body: MonthView(
                monthStart: DateTime(2026, 9),
                onItemTap: null,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('9/18'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Late-night study session'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('9/19'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('9/19'));
      await tester.pumpAndSettle();

      expect(find.text('Late-night study session'), findsOneWidget);
      expect(find.text('前日 23:30–00:30'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
