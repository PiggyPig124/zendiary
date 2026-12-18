import '../models/diary_entry.dart';

/// Connected groups of simultaneous events, without changing their schedules.
/// Touching interval endpoints are separate; an untimed-duration event is a
/// point and shares a group with events occurring at that instant.
List<List<DiaryEntry>> groupOverlappingEvents(List<DiaryEntry> events) {
  final sorted = [...events]
    ..sort((a, b) {
      final start = a.sortTime.compareTo(b.sortTime);
      if (start != 0) return start;
      final end = (b.endTime ?? b.sortTime).compareTo(a.endTime ?? a.sortTime);
      return end != 0 ? end : a.id.compareTo(b.id);
    });
  final groups = <List<DiaryEntry>>[];
  DateTime? groupStart;
  DateTime? groupEnd;
  for (final event in sorted) {
    final start = event.sortTime;
    final rawEnd = event.endTime ?? start;
    final end = rawEnd.isAfter(start) ? rawEnd : start;
    if (groupEnd == null ||
        (!start.isBefore(groupEnd) && start != groupStart)) {
      groups.add([event]);
      groupStart = start;
      groupEnd = end;
    } else {
      groups.last.add(event);
      if (end.isAfter(groupEnd)) groupEnd = end;
    }
  }
  return groups;
}

/// Returns timeline events whose real interval intersects [day].
///
/// A day summary normally selects entries by start date. The day timeline also
/// needs to show an event that began before midnight and is still running on
/// the displayed day, while an event ending exactly at midnight belongs to
/// the previous day only. The original entry is retained so the UI can label
/// its range as 前日/次日.
List<DiaryEntry> eventsOverlappingDay(
  Iterable<DiaryEntry> events,
  DateTime day,
) {
  final dayStart = DateTime(day.year, day.month, day.day);
  final dayEnd = DateTime(day.year, day.month, day.day + 1);
  return events.where((entry) {
    if (!entry.isTimelineVisible) return false;
    final start = entry.sortTime;
    if (_isSameCalendarDay(start, day)) return true;
    final end = entry.endTime;
    return end != null && end.isAfter(dayStart) && start.isBefore(dayEnd);
  }).toList();
}

bool _isSameCalendarDay(DateTime left, DateTime right) {
  return left.year == right.year &&
      left.month == right.month &&
      left.day == right.day;
}

/// A positioned event in an [EventLaneLayout].
///
/// [top] and [height] are visual pixels. [lane] is zero based and is assigned
/// from the events' real intervals, so changing the visual time scale cannot
/// change which events share a lane.
class EventLaneLayoutEntry {
  final DiaryEntry entry;
  final int lane;
  final double top;
  final double height;

  const EventLaneLayoutEntry({
    required this.entry,
    required this.lane,
    required this.top,
    required this.height,
  });
}

/// A visual time boundary in an [EventLaneLayout].
class EventLaneTick {
  final DateTime time;
  final double top;

  const EventLaneTick({required this.time, required this.top});
}

/// The lane and visual time mapping for one connected overlap group.
class EventLaneLayout {
  final List<EventLaneLayoutEntry> entries;
  final int laneCount;
  final double totalHeight;
  final List<EventLaneTick> ticks;

  EventLaneLayout({
    required List<EventLaneLayoutEntry> entries,
    required this.laneCount,
    required this.totalHeight,
    required List<EventLaneTick> ticks,
  }) : entries = List.unmodifiable(entries),
       ticks = List.unmodifiable(ticks);

  /// Returns the vertical position for an arbitrary point on this layout's
  /// shared time axis.
  ///
  /// Event cards and the current-time marker must use the same mapping. A
  /// caller can therefore place a marker between two event boundaries without
  /// creating a second, row-based notion of time. Before the first boundary
  /// the position is clamped to the first visible point; after the last one
  /// the real-time spacing is preserved so a marker can still be rendered
  /// after the final event.
  double topForTime(DateTime time) {
    if (ticks.isEmpty) return 0;
    if (!time.isAfter(ticks.first.time)) {
      if (time == ticks.first.time) return ticks.first.top;
      return ticks.first.top - _boundaryGap(time, ticks.first.time);
    }

    for (var index = 1; index < ticks.length; index++) {
      final previous = ticks[index - 1];
      final next = ticks[index];
      if (time.isAfter(next.time)) continue;
      final span = next.time.difference(previous.time).inMicroseconds;
      if (span <= 0) return next.top;
      final fraction = time.difference(previous.time).inMicroseconds / span;
      return previous.top + (next.top - previous.top) * fraction;
    }

    final last = ticks.last;
    return last.top + _boundaryGap(last.time, time);
  }
}

/// Computes a deterministic, vertically aligned layout for one overlap group.
///
/// Lane assignment uses the real start and end times and a greedy first-fit
/// pass. An event ending exactly when another starts frees its lane. The
/// vertical mapping is shared by every event and every tick: all distinct
/// boundaries are at least 22 pixels apart and otherwise preserve a 0.35
/// pixels-per-minute baseline. Duration events are stretched when needed so
/// their mapped height is at least [minEventHeight]. Punctual events have the
/// requested minimum height at their one time boundary; when their lane is
/// reused later, that later start is also pushed below the point card.
EventLaneLayout buildEventLaneLayout(
  List<DiaryEntry> entries, {
  double minEventHeight = 100,
}) {
  if (!minEventHeight.isFinite || minEventHeight < 0) {
    throw ArgumentError.value(
      minEventHeight,
      'minEventHeight',
      'must be finite and non-negative',
    );
  }

  if (entries.isEmpty) {
    return EventLaneLayout(
      entries: const [],
      laneCount: 0,
      totalHeight: 0,
      ticks: const [],
    );
  }

  final sorted = [...entries]
    ..sort((a, b) {
      final start = a.sortTime.compareTo(b.sortTime);
      if (start != 0) return start;

      // Put a spanning event before a punctual event at the same time. That
      // keeps an instantaneous marker from making a real overlap share its
      // lane merely because it was encountered first.
      final end = _eventEnd(b).compareTo(_eventEnd(a));
      return end != 0 ? end : a.id.compareTo(b.id);
    });

  final laneEnds = <DateTime>[];
  final laneLastStarts = <DateTime>[];
  final laneLastWasPoint = <bool>[];
  final assignedLanes = <DiaryEntry, int>{};
  for (final entry in sorted) {
    final start = entry.sortTime;
    final lane = _firstAvailableLane(
      laneEnds,
      laneLastStarts,
      laneLastWasPoint,
      start,
    );
    assignedLanes[entry] = lane;
    final end = _eventEnd(entry);
    if (lane == laneEnds.length) {
      laneEnds.add(end);
      laneLastStarts.add(start);
      laneLastWasPoint.add(!end.isAfter(start));
    } else {
      laneEnds[lane] = end;
      laneLastStarts[lane] = start;
      laneLastWasPoint[lane] = !end.isAfter(start);
    }
  }

  final boundaries = <DateTime>{};
  for (final entry in sorted) {
    boundaries.add(entry.sortTime);
    boundaries.add(_eventEnd(entry));
  }
  final times = boundaries.toList()..sort();
  final boundaryIndex = <DateTime, int>{};
  for (var index = 0; index < times.length; index++) {
    boundaryIndex[times[index]] = index;
  }

  // Build the piecewise time map from left to right. A duration event adds a
  // lower bound at its end boundary. Since its start boundary is earlier, the
  // start offset is already final when this constraint is applied. This lets
  // short and long events share the same map without distorting lane choice.
  final boundaryTops = List<double>.filled(times.length, 0);
  final eventsEndingAt = <int, List<DiaryEntry>>{};
  final pointReuseAt = <int, List<DateTime>>{};
  final lastPointByLane = <int, DateTime>{};
  for (final entry in sorted) {
    final start = entry.sortTime;
    final end = _eventEnd(entry);
    if (end.isAfter(start)) {
      final endIndex = boundaryIndex[end]!;
      (eventsEndingAt[endIndex] ??= []).add(entry);
    }

    final lane = assignedLanes[entry]!;
    final previousPoint = lastPointByLane[lane];
    if (previousPoint != null && start.isAfter(previousPoint)) {
      (pointReuseAt[boundaryIndex[start]!] ??= []).add(previousPoint);
    }
    if (end.isAfter(start)) {
      lastPointByLane.remove(lane);
    } else {
      lastPointByLane[lane] = start;
    }
  }
  for (var index = 1; index < times.length; index++) {
    var top =
        boundaryTops[index - 1] + _boundaryGap(times[index - 1], times[index]);
    for (final pointTime in pointReuseAt[index] ?? const <DateTime>[]) {
      final pointTop = boundaryTops[boundaryIndex[pointTime]!];
      final minimumTop = pointTop + minEventHeight;
      if (minimumTop > top) top = minimumTop;
    }
    for (final entry in eventsEndingAt[index] ?? const <DiaryEntry>[]) {
      final startTop = boundaryTops[boundaryIndex[entry.sortTime]!];
      final minimumEnd = startTop + minEventHeight;
      if (minimumEnd > top) top = minimumEnd;
    }
    boundaryTops[index] = top;
  }

  final positioned = <EventLaneLayoutEntry>[];
  var totalHeight = 0.0;
  for (final entry in sorted) {
    final start = entry.sortTime;
    final end = _eventEnd(entry);
    final top = boundaryTops[boundaryIndex[start]!];
    final mappedEnd = boundaryTops[boundaryIndex[end]!];
    final height = end.isAfter(start) ? mappedEnd - top : minEventHeight;
    positioned.add(
      EventLaneLayoutEntry(
        entry: entry,
        lane: assignedLanes[entry]!,
        top: top,
        height: height,
      ),
    );
    final bottom = top + height;
    if (bottom > totalHeight) totalHeight = bottom;
  }
  if (boundaryTops.last > totalHeight) totalHeight = boundaryTops.last;

  final ticks = <EventLaneTick>[];
  for (var index = 0; index < times.length; index++) {
    ticks.add(EventLaneTick(time: times[index], top: boundaryTops[index]));
  }

  return EventLaneLayout(
    entries: positioned,
    laneCount: laneEnds.length,
    totalHeight: totalHeight,
    ticks: ticks,
  );
}

const double _minimumBoundaryGap = 22;
const double _pixelsPerMinute = 0.35;

double _boundaryGap(DateTime from, DateTime to) {
  final minutes =
      to.difference(from).inMicroseconds /
      const Duration(minutes: 1).inMicroseconds;
  final proportionalGap = minutes * _pixelsPerMinute;
  return proportionalGap > _minimumBoundaryGap
      ? proportionalGap
      : _minimumBoundaryGap;
}

DateTime _eventEnd(DiaryEntry entry) {
  final end = entry.endTime;
  return end != null && end.isAfter(entry.sortTime) ? end : entry.sortTime;
}

int _firstAvailableLane(
  List<DateTime> laneEnds,
  List<DateTime> laneLastStarts,
  List<bool> laneLastWasPoint,
  DateTime start,
) {
  for (var lane = 0; lane < laneEnds.length; lane++) {
    if (laneEnds[lane].isBefore(start)) return lane;
    if (laneEnds[lane] == start &&
        !(laneLastWasPoint[lane] && laneLastStarts[lane] == start)) {
      return lane;
    }
  }
  return laneEnds.length;
}
