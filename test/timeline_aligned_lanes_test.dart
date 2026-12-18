import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/views/timeline/day_view.dart';

class _Rules extends ReminderRuleNotifier {
  @override
  List<ReminderRule> build() => [];
}

final day = DateTime(2026, 9, 11);
final laneEvents = [
  _event('booth', 'Campus Career Booth', 11, 0, 360, '5/F, Yeung Kin Man'),
  _event(
    'tutorial',
    '[GE2262-T01] Business Statistics',
    11,
    0,
    50,
    'YEUNG B5-209',
  ),
  _event('lecture', '[CS2310-C01] Computer Programming', 12, 0, 170, 'LI 2614'),
  _event('lab', '[CS2310-L01] Computer Programming Lab', 16, 0, 50, 'LI 4307'),
];

DiaryEntry _event(
  String id,
  String title,
  int hour,
  int minute,
  int duration,
  String location,
) => DiaryEntry(
  id: id,
  content: title,
  category: 'event',
  timestamp: day,
  eventTime: day.add(Duration(hours: hour, minutes: minute)),
  durationMinutes: duration,
  location: location,
);

Widget lanePreview({double textScale = 1, ValueChanged<String>? onTap}) =>
    ProviderScope(
      overrides: [reminderRuleProvider.overrideWith(_Rules.new)],
      child: MaterialApp(
        theme: ZenTheme.lightTheme,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: DayTimelineSection(
                  day: day,
                  events: laneEvents,
                  onEdit: (_) {},
                  onItemTap: (item) => onTap?.call(item.id),
                ),
              ),
            ),
          ),
        ),
      ),
    );

void main() {
  for (final width in [1100.0, 390.0]) {
    testWidgets('four events use two aligned lanes at $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final tapped = <String>[];
      await tester.pumpWidget(lanePreview(onTap: tapped.add));
      await tester.pumpAndSettle();
      Rect rect(String id) =>
          tester.getRect(find.byKey(ValueKey('aligned-event-$id')));
      final booth = rect('booth');
      final tutorial = rect('tutorial');
      final lecture = rect('lecture');
      final lab = rect('lab');
      expect(booth.top, tutorial.top);
      expect(tutorial.left, greaterThan(booth.right));
      expect(lecture.left, tutorial.left);
      expect(lab.left, tutorial.left);
      expect(lecture.top, greaterThan(tutorial.bottom));
      expect(lab.top, greaterThan(lecture.bottom));
      expect(booth.bottom, greaterThan(lab.bottom));
      for (final event in laneEvents) {
        final title = find.text(event.content);
        await tester.ensureVisible(title);
        await tester.pumpAndSettle();
        await tester.tap(title);
        await tester.pump(const Duration(milliseconds: 350));
      }
      expect(tapped, laneEvents.map((event) => event.id));
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('aligned cards support enlarged text', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(lanePreview(textScale: 1.6));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('separate overlap groups keep their own labels and lanes', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final groups = [
      _event('morning-a', 'Morning A', 8, 0, 60, 'Room A'),
      _event('morning-b', 'Morning B', 8, 30, 60, 'Room B'),
      _event('afternoon-a', 'Afternoon A', 12, 0, 60, 'Room C'),
      _event('afternoon-b', 'Afternoon B', 12, 30, 60, 'Room D'),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [reminderRuleProvider.overrideWith(_Rules.new)],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: Scaffold(
            body: DayTimelineSection(day: day, events: groups, onEdit: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final labels = find.text('同时段 · 2 项');
    expect(labels, findsNWidgets(2));
    expect(
      tester.getRect(labels.at(1)).top,
      greaterThan(tester.getRect(labels.at(0)).bottom),
    );
    final morning = tester.getRect(
      find.byKey(const ValueKey('aligned-event-morning-a')),
    );
    final afternoon = tester.getRect(
      find.byKey(const ValueKey('aligned-event-afternoon-a')),
    );
    expect(afternoon.left, morning.left);
    expect(afternoon.top, greaterThan(morning.bottom));
    expect(tester.takeException(), isNull);
  });
}
