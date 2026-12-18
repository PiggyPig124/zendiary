import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/views/workspace/workspace_views.dart';

class _ScreenshotClock extends CurrentTimeNotifier {
  _ScreenshotClock(this.value);

  final DateTime value;

  @override
  DateTime build() => value;
}

class _ScreenshotTodos extends TodoListNotifier {
  _ScreenshotTodos(this.value);

  final List<TodoTask> value;

  @override
  List<TodoTask> build() => value;
}

class _ScreenshotRules extends ReminderRuleNotifier {
  @override
  List<ReminderRule> build() => const [];
}

class _ScreenshotDay extends DayBoundaryNotifier {
  _ScreenshotDay(this.value);

  final DateTime value;

  @override
  DateTime build() => value;
}

bool _cjkFontLoaded = false;
final _screenshotFontsAvailable =
    Platform.isWindows &&
    File(r'C:\Windows\Fonts\msyh.ttc').existsSync() &&
    File(
      'tmp${Platform.pathSeparator}flutter${Platform.pathSeparator}bin${Platform.pathSeparator}cache${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts${Platform.pathSeparator}MaterialIcons-Regular.otf',
    ).existsSync();

Future<void> _loadScreenshotFonts() async {
  if (_cjkFontLoaded || !_screenshotFontsAvailable) return;
  final fontFile = File(r'C:\Windows\Fonts\msyh.ttc');
  final bytes = await fontFile.readAsBytes();
  final cjkLoader = FontLoader('Microsoft YaHei')
    ..addFont(
      Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(bytes))),
    );
  final iconFile = File(
    'tmp${Platform.pathSeparator}flutter${Platform.pathSeparator}bin${Platform.pathSeparator}cache${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts${Platform.pathSeparator}MaterialIcons-Regular.otf',
  );
  final iconBytes = await iconFile.readAsBytes();
  final iconLoader = FontLoader('MaterialIcons')
    ..addFont(
      Future<ByteData>.value(
        ByteData.sublistView(Uint8List.fromList(iconBytes)),
      ),
    );
  await cjkLoader.load();
  await iconLoader.load();
  _cjkFontLoaded = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 9, 13, 10);

  Future<void> captureToday(
    WidgetTester tester, {
    required Size size,
    required String fileName,
    List<DiaryEntry> events = const [],
    required List<TodoTask> todos,
    DateTime? clock,
    double textScale = 1,
  }) async {
    final displayTime = clock ?? now;
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(_loadScreenshotFonts);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentTimeProvider.overrideWith(() => _ScreenshotClock(displayTime)),
          dayBoundaryProvider.overrideWith(() => _ScreenshotDay(displayTime)),
          timelineEntriesProvider.overrideWith((ref) => events),
          todoListProvider.overrideWith(() => _ScreenshotTodos(todos)),
          reminderRuleProvider.overrideWith(_ScreenshotRules.new),
        ],
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: RepaintBoundary(
            key: const ValueKey('today-screenshot'),
            child: const Scaffold(body: TodayView()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('today-screenshot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (bytes == null) {
        throw StateError('Today screenshot did not produce PNG bytes');
      }
      final output = Directory('tmp/ui-todo-only')..createSync(recursive: true);
      File(
        '${output.path}/$fileName',
      ).writeAsBytesSync(bytes.buffer.asUint8List(), flush: true);
    });
  }

  for (final width in [390.0, 1100.0]) {
    testWidgets('captures deadline hierarchy at $width', (tester) async {
      final clock = DateTime(2026, 11, 14, 18);
      await captureToday(
        tester,
        size: Size(width, 900),
        fileName: 'overhaul-${width.toInt()}.png',
        clock: clock,
        todos: [
          TodoTask(
            id: 'tonight',
            title: '[CB2100] MyLab 周作业 8',
            createdAt: clock,
            deadline: DateTime(2026, 11, 14, 23, 59),
          ),
          TodoTask(
            id: 'tomorrow',
            title: '[GE2262] Assignment 2',
            createdAt: clock,
            deadline: DateTime(2026, 11, 15, 21),
          ),
          TodoTask(
            id: 'quiz',
            title: '[CS2310] E-Quiz 9',
            createdAt: clock,
            deadline: DateTime(2026, 11, 19, 23, 59),
          ),
          TodoTask(id: 'lab', title: '申请实验室', createdAt: clock),
        ],
        events: [
          DiaryEntry(
            id: 'class',
            content: '项目讨论',
            timestamp: clock,
            category: 'event',
            eventTime: DateTime(2026, 11, 14, 19),
            durationMinutes: 60,
            location: '图书馆',
          ),
        ],
      );
      expect(find.text('今天截止'), findsOneWidget);
      expect(find.text('明天截止'), findsOneWidget);
      expect(find.text('待核实'), findsNothing);
      expect(tester.takeException(), isNull);
    }, skip: !_screenshotFontsAvailable);
  }

  testWidgets(
    'captures phone Today with a calm collapsed full-list entry',
    (tester) async {
      await captureToday(
        tester,
        size: const Size(390, 844),
        fileName: 'today-phone-collapsed.png',
        todos: [
          for (var index = 0; index < 5; index++)
            TodoTask(
              id: 'phone-$index',
              title: '待办任务 ${index + 1}',
              createdAt: now.add(Duration(minutes: index)),
              deadline: now.add(Duration(days: index + 8)),
            ),
        ],
      );
    },
    skip: !_screenshotFontsAvailable,
  );

  testWidgets(
    'captures persistent todos remaining visible in the collapsed list',
    (tester) async {
      await captureToday(
        tester,
        size: const Size(1100, 844),
        fileName: 'today-persistent-collapsed.png',
        todos: [
          for (var index = 0; index < 5; index++)
            TodoTask(
              id: 'dated-$index',
              title: '完成课程作业 ${index + 1}',
              createdAt: now,
              deadline: now.add(Duration(days: index + 8)),
            ),
          TodoTask(id: 'visa', title: '签证', createdAt: now),
          TodoTask(id: 'lab', title: '申请实验室', createdAt: now),
        ],
      );
      expect(find.text('查看全部待办 (7)'), findsOneWidget);
      expect(find.text('签证'), findsOneWidget);
      expect(find.text('申请实验室'), findsOneWidget);
      expect(find.text('完成课程作业 4'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    skip: !_screenshotFontsAvailable,
  );

  testWidgets(
    'captures completed tasks staying in the phone todo list',
    (tester) async {
      await captureToday(
        tester,
        size: const Size(390, 844),
        fileName: 'today-phone-completed.png',
        todos: [
          TodoTask(
            id: 'done',
            title: '整理课堂笔记',
            createdAt: now,
            isCompleted: true,
            completedAt: now,
          ),
          TodoTask(
            id: 'left',
            title: '带上明天上课的资料',
            createdAt: now.add(const Duration(minutes: 1)),
          ),
        ],
      );
      expect(find.text('整理课堂笔记'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('整理课堂笔记')).style?.decoration,
        TextDecoration.lineThrough,
      );
    },
    skip: !_screenshotFontsAvailable,
  );

  for (final width in [390.0, 1100.0]) {
    testWidgets(
      'captures upcoming assignment and imminent deadlines at $width',
      (tester) async {
        final clock = DateTime(2026, 11, 11, 10);
        await captureToday(
          tester,
          size: Size(width, 1050),
          fileName: 'today-upcoming-${width.toInt()}.png',
          clock: clock,
          todos: [
            TodoTask(
              id: 'weekly8',
              title: '[CB2100] MyLab 周作业 8 — Chapter 7 + Chapter 12',
              createdAt: clock,
              opensAt: DateTime(2026, 11, 8),
              deadline: DateTime(2026, 11, 14, 23, 59),
            ),
            TodoTask(
              id: 'assignment2',
              title: '[GE2262] Assignment 2',
              createdAt: clock,
              taskKind: TaskKind.timed,
              opensAt: DateTime(2026, 11, 13, 21),
              attentionDate: DateTime(2026, 11, 13),
              deadline: DateTime(2026, 11, 15, 21),
            ),
            TodoTask(
              id: 'prep',
              title: '[GE2262] 复习 Quiz 4',
              createdAt: clock,
              attentionDate: DateTime(2026, 11, 6),
              deadline: DateTime(2026, 11, 20, 21),
            ),
            TodoTask(
              id: 'survey',
              title: '[CS2613] IT Survey 视频演示',
              createdAt: clock,
              opensAt: DateTime(2026, 9, 7),
              deadline: DateTime(2026, 11, 22, 23, 59),
            ),
            TodoTask(id: 'lab', title: '申请实验室', createdAt: clock),
            TodoTask(id: 'permit', title: '港澳通行证续期', createdAt: clock),
          ],
        );
        expect(find.text('[GE2262] Assignment 2'), findsOneWidget);
        expect(find.textContaining('11/13 21:00 开放'), findsOneWidget);
        expect(find.textContaining('11/15 21:00 截止'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      skip: !_screenshotFontsAvailable,
    );

    testWidgets(
      'captures current time inside a lecture at $width',
      (tester) async {
        await captureToday(
          tester,
          size: Size(width, 1000),
          fileName: 'rounds-current-${width.toInt()}.png',
          clock: DateTime(2026, 9, 16, 13),
          textScale: width == 390 ? 1.6 : 1,
          todos: [
            TodoTask(
              id: 'achievement',
              title: '整理课堂笔记',
              createdAt: DateTime(2026, 9, 16),
              isCompleted: true,
              completedAt: DateTime(2026, 9, 16, 12),
            ),
          ],
          events: [
            DiaryEntry(
              id: 'current-lecture',
              content: 'Computer Organization · Lecture',
              timestamp: DateTime(2026, 9, 16),
              category: 'event',
              eventTime: DateTime(2026, 9, 16, 12),
              durationMinutes: 170,
              location: 'BOC R4057',
            ),
          ],
        );
        expect(find.text('进行中'), findsOneWidget);
        expect(find.text('12:00–14:50'), findsOneWidget);
        expect(find.text('Computer Organization · Lecture'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      skip: !_screenshotFontsAvailable,
    );

    testWidgets(
      'captures single completed lecture interval at $width',
      (tester) async {
        await captureToday(
          tester,
          size: Size(width, 800),
          fileName: 'single-interval-${width.toInt()}.png',
          todos: const [],
          events: [
            DiaryEntry(
              id: 'single-lecture',
              content: '[CS2115-C01] Computer Organization · Lecture',
              timestamp: now,
              category: 'event',
              eventTime: DateTime(now.year, now.month, now.day, 12),
              durationMinutes: 170,
              location: 'BOC R4057',
              isCompleted: true,
            ),
          ],
        );
        expect(tester.takeException(), isNull);
      },
      skip: !_screenshotFontsAvailable,
    );

    testWidgets('captures clear event intervals at $width', (tester) async {
      final start = DateTime(now.year, now.month, now.day, 11);
      await captureToday(
        tester,
        size: Size(width, 1100),
        fileName: 'timeline-intervals-${width.toInt()}.png',
        todos: const [],
        events: [
          DiaryEntry(
            id: 'fair',
            content: '校园活动',
            timestamp: now,
            category: 'event',
            eventTime: start,
            durationMinutes: 360,
            location: '学生活动中心',
          ),
          DiaryEntry(
            id: 'tutorial',
            content: '统计学讨论课',
            timestamp: now,
            category: 'event',
            eventTime: start,
            durationMinutes: 50,
            location: 'B5-209',
          ),
          DiaryEntry(
            id: 'lecture',
            content: '程序设计',
            timestamp: now,
            category: 'event',
            eventTime: start.add(const Duration(hours: 1)),
            durationMinutes: 170,
            location: 'LI 2614',
          ),
        ],
      );
      expect(find.textContaining('11:00–17:00'), findsWidgets);
      expect(tester.takeException(), isNull);
    }, skip: !_screenshotFontsAvailable);
  }

  testWidgets(
    'captures desktop Today with todos and explicit schedule',
    (tester) async {
      await captureToday(
        tester,
        size: const Size(1100, 800),
        fileName: 'today-desktop-current-course.png',
        events: [
          DiaryEntry(
            id: 'desktop-course',
            content: '微积分课',
            timestamp: now.subtract(const Duration(hours: 1)),
            category: 'event',
            eventTime: now.subtract(const Duration(minutes: 10)),
            durationMinutes: 80,
            location: 'R4057',
          ),
        ],
        todos: [TodoTask(id: 'desktop-todo', title: '整理课堂资料', createdAt: now)],
      );
    },
    skip: !_screenshotFontsAvailable,
  );
}
