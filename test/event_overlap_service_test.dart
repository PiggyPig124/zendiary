import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/services/event_overlap_service.dart';

DiaryEntry event(String id, int hour, int minute, [int? duration]) =>
    DiaryEntry(
      id: id,
      content: id,
      category: 'event',
      timestamp: DateTime(2026, 9, 10),
      eventTime: DateTime(2026, 9, 10, hour, minute),
      durationMinutes: duration,
    );

void main() {
  test('partial, nested and chained overlaps preserve every event', () {
    final a = event('a', 10, 0, 120);
    final b = event('b', 10, 30, 20);
    final c = event('c', 11, 30, 120);
    final d = event('d', 14, 0, 30);
    final groups = groupOverlappingEvents([d, c, b, a]);
    expect(groups.map((g) => g.map((e) => e.id).toList()).toList(), [
      ['a', 'b', 'c'],
      ['d'],
    ]);
    expect(a.eventTime, DateTime(2026, 9, 10, 10));
    expect(a.durationMinutes, 120);
  });
  test('touching endpoints are separate but identical point times group', () {
    expect(
      groupOverlappingEvents([event('a', 10, 0, 60), event('b', 11, 0, 30)]),
      hasLength(2),
    );
    expect(
      groupOverlappingEvents([event('a', 10, 0), event('b', 10, 0)]).single,
      hasLength(2),
    );
    expect(
      groupOverlappingEvents([
        event('a', 10, 0, 60),
        event('b', 10, 30),
      ]).single,
      hasLength(2),
    );
  });
  test('cross midnight overlap and empty days', () {
    final nextDay = event(
      'next',
      23,
      50,
    ).copyWith(eventTime: DateTime(2026, 9, 11, 0, 30));
    expect(
      groupOverlappingEvents([event('night', 23, 0, 120), nextDay]).single,
      hasLength(2),
    );
    expect(groupOverlappingEvents([]), isEmpty);
  });

  test('day intersection keeps a running event on the following day only', () {
    final startsBeforeMidnight = DiaryEntry(
      id: 'overnight',
      content: 'overnight',
      category: 'event',
      timestamp: DateTime(2026, 9, 10),
      eventTime: DateTime(2026, 9, 10, 23, 30),
      durationMinutes: 60,
    );
    final endsAtMidnight = DiaryEntry(
      id: 'ends-at-midnight',
      content: 'ends-at-midnight',
      category: 'event',
      timestamp: DateTime(2026, 9, 10),
      eventTime: DateTime(2026, 9, 10, 23, 30),
      durationMinutes: 30,
    );

    expect(
      eventsOverlappingDay([
        startsBeforeMidnight,
      ], DateTime(2026, 9, 11)).map((entry) => entry.id),
      ['overnight'],
    );
    expect(
      eventsOverlappingDay([endsAtMidnight], DateTime(2026, 9, 11)),
      isEmpty,
    );
  });

  test(
    'layout keeps one long lane while reusing a second lane for classes',
    () {
      final longEvent = event('long', 11, 0, 360);
      final firstClass = event('first', 11, 0, 50);
      final secondClass = event('second', 12, 0, 170);
      final thirdClass = event('third', 16, 0, 50);

      final layout = buildEventLaneLayout([
        thirdClass,
        secondClass,
        longEvent,
        firstClass,
      ]);
      final byId = {for (final item in layout.entries) item.entry.id: item};

      expect(layout.laneCount, 2);
      expect(byId['long']!.lane, 0);
      expect(byId['first']!.lane, 1);
      expect(byId['second']!.lane, 1);
      expect(byId['third']!.lane, 1);
      expect(byId['long']!.top, byId['first']!.top);
      expect(byId['long']!.height, greaterThanOrEqualTo(100));
      expect(byId['first']!.height, greaterThanOrEqualTo(100));
      expect(byId['second']!.height, greaterThanOrEqualTo(100));
      expect(byId['third']!.height, greaterThanOrEqualTo(100));
      expect(layout.ticks.first.time, DateTime(2026, 9, 10, 11));
      expect(layout.ticks.last.time, DateTime(2026, 9, 10, 17));
      expect(layout.totalHeight, greaterThanOrEqualTo(366));
    },
  );

  test('same-start events use separate lanes and share one top', () {
    final first = event('first', 10, 0, 60);
    final second = event('second', 10, 0, 30);

    final layout = buildEventLaneLayout([second, first]);
    final byId = {for (final item in layout.entries) item.entry.id: item};

    expect(layout.laneCount, 2);
    expect(byId['first']!.lane, 0);
    expect(byId['second']!.lane, 1);
    expect(byId['first']!.top, byId['second']!.top);
    expect(layout.ticks, hasLength(3));
  });

  test('touching endpoints reuse a lane', () {
    final first = event('first', 10, 0, 60);
    final second = event('second', 11, 0, 30);

    final layout = buildEventLaneLayout([second, first]);
    final byId = {for (final item in layout.entries) item.entry.id: item};

    expect(layout.laneCount, 1);
    expect(byId['first']!.lane, 0);
    expect(byId['second']!.lane, 0);
    expect(byId['second']!.top, greaterThan(byId['first']!.top));
  });

  test('short intervals expand the shared map and keep tick spacing', () {
    final first = event('first', 9, 0, 5);
    final second = event('second', 9, 10, 5);

    final layout = buildEventLaneLayout([first, second]);
    expect(layout.entries, hasLength(2));
    expect(layout.entries.every((item) => item.height >= 100), isTrue);
    for (var index = 1; index < layout.ticks.length; index++) {
      expect(
        layout.ticks[index].top - layout.ticks[index - 1].top,
        greaterThanOrEqualTo(22),
      );
    }
    expect(layout.ticks.first.top, 0);
    expect(layout.ticks.last.top, greaterThan(layout.ticks.first.top));
  });

  test('arbitrary time uses the same vertical map as event boundaries', () {
    final start = event('start', 12, 0, 170);
    final layout = buildEventLaneLayout([start], minEventHeight: 170);

    final startTop = layout.topForTime(start.sortTime);
    final endTop = layout.topForTime(start.endTime!);
    final currentTop = layout.topForTime(DateTime(2026, 9, 10, 13));
    final beforeTop = layout.topForTime(DateTime(2026, 9, 10, 11));
    final afterTop = layout.topForTime(DateTime(2026, 9, 10, 15));

    expect(startTop, 0);
    expect(endTop, greaterThan(startTop));
    expect(currentTop, greaterThan(startTop));
    expect(currentTop, lessThan(endTop));
    expect(beforeTop, lessThan(startTop));
    expect(afterTop, greaterThan(endTop));
  });

  test('same-time punctual events use separate lanes', () {
    final first = event('first', 10, 0);
    final second = event('second', 10, 0);

    final layout = buildEventLaneLayout([second, first]);
    final byId = {for (final item in layout.entries) item.entry.id: item};

    expect(layout.laneCount, 2);
    expect(byId['first']!.lane, isNot(byId['second']!.lane));
    expect(byId['first']!.top, byId['second']!.top);
    expect(byId['first']!.height, 100);
    expect(byId['second']!.height, 100);
  });

  test('a later event reusing a punctual lane clears its visual card', () {
    final point = event('point', 10, 0);
    final later = event('later', 10, 1, 10);

    final layout = buildEventLaneLayout([later, point]);
    final byId = {for (final item in layout.entries) item.entry.id: item};

    expect(layout.laneCount, 1);
    expect(byId['later']!.lane, byId['point']!.lane);
    expect(byId['later']!.top, greaterThanOrEqualTo(byId['point']!.top + 100));
    expect(byId['later']!.height, greaterThanOrEqualTo(100));
  });
}
