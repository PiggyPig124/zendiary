import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/views/timeline/day_view.dart';
import 'package:zendiary/views/timeline/timeline_shared.dart';

class _Rules extends ReminderRuleNotifier {
  @override
  List<ReminderRule> build() => [];
}

void main() {
  final day = DateTime(2026, 9, 10);
  DiaryEntry event(String id, int hour, int minute, int? duration) =>
      DiaryEntry(
        id: id,
        content: id,
        timestamp: day,
        category: 'event',
        eventTime: day.add(Duration(hours: hour, minutes: minute)),
        durationMinutes: duration,
      );

  test(
    'range includes the next day rather than looking like an inverted interval',
    () {
      final start = DateTime(2026, 12, 31, 23, 30);
      expect(
        timelineIntervalLabel(start, start.add(const Duration(hours: 1))),
        '23:30–次日 00:30',
      );
      expect(
        timelineIntervalLabel(
          start,
          start.add(const Duration(hours: 1)),
          day: DateTime(2027, 1, 1),
        ),
        '前日 23:30–00:30',
      );
      expect(timelineIntervalLabel(start, null), '23:30 · 结束时间未设');
    },
  );

  for (final width in [390.0, 1100.0]) {
    testWidgets(
      'single completed event has separated interval ends at $width',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [reminderRuleProvider.overrideWith(_Rules.new)],
            child: MaterialApp(
              theme: ZenTheme.lightTheme,
              home: Scaffold(
                body: DayTimelineSection(
                  day: day,
                  events: [
                    event(
                      'Computer Organization · Lecture',
                      12,
                      0,
                      170,
                    ).copyWith(isCompleted: true),
                  ],
                  onEdit: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final start = tester.getCenter(find.text('12:00'));
        final end = tester.getCenter(find.text('14:50'));
        final card = tester.getRect(
          find.byKey(
            const ValueKey('compact-event-Computer Organization · Lecture'),
          ),
        );
        expect(end.dy - start.dy, greaterThan(100));
        expect(end.dy, greaterThan(card.bottom + 20));
        expect(start.dx, end.dx);
        expect(find.textContaining('同时段'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('each event exposes its own interval at $width', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final events = [
        event('早课', 9, 0, 90),
        event('活动', 11, 0, 360),
        event('讨论课', 11, 0, 50),
        event('实验课', 12, 0, 120),
        event('晚间实验', 23, 30, 60),
      ];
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
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final range in [
        '09:00–10:30',
        '11:00–17:00',
        '11:00–11:50',
        '12:00–14:00',
        '23:30–次日 00:30',
      ]) {
        final label = find.textContaining(range);
        expect(label, findsWidgets);
        await tester.ensureVisible(label.first);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'current time marker uses the event interval coordinate at $width',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final currentTime = DateTime(day.year, day.month, day.day, 13);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [reminderRuleProvider.overrideWith(_Rules.new)],
            child: MaterialApp(
              theme: ZenTheme.lightTheme,
              home: Scaffold(
                body: DayTimelineSection(
                  day: day,
                  now: currentTime,
                  events: [event('current-marker-event', 12, 0, 170)],
                  onEdit: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final eventRect = tester.getRect(
          find.byKey(const ValueKey('aligned-event-current-marker-event')),
        );
        final currentLabel = tester.getRect(find.text('13:00'));
        expect(currentLabel.center.dy, greaterThan(eventRect.top));
        expect(currentLabel.center.dy, lessThan(eventRect.bottom));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('current marker replaces a nearby boundary tick at $width', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final edge in [
        (
          time: DateTime(day.year, day.month, day.day, 12, 1),
          label: '12:00',
          currentLabel: '12:01',
        ),
        (
          time: DateTime(day.year, day.month, day.day, 14, 49),
          label: '14:50',
          currentLabel: '14:49',
        ),
      ]) {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [reminderRuleProvider.overrideWith(_Rules.new)],
            child: MaterialApp(
              theme: ZenTheme.lightTheme,
              home: Scaffold(
                body: DayTimelineSection(
                  day: day,
                  now: edge.time,
                  events: [event('near-boundary', 12, 0, 170)],
                  onEdit: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(edge.label), findsNothing);
        expect(find.text(edge.currentLabel), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('overnight entry uses the displayed day as its date reference', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [reminderRuleProvider.overrideWith(_Rules.new)],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: Scaffold(
            body: DayTimelineSection(
              day: day.add(const Duration(days: 1)),
              events: [event('跨夜实验', 23, 30, 60)],
              onEdit: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('前日 23:30–00:30'), findsWidgets);
    expect(find.textContaining('23:30–次日 00:30'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
