import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/ai_parsed_intent.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/models/notebook_entry.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/chat_provider.dart';
import 'package:zendiary/views/navigation_state.dart';
import 'package:zendiary/providers/notebook_provider.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/services/pending_confirmation_service.dart';
import 'package:zendiary/views/workspace/workspace_views.dart';

class _InboxDiaryNotifier extends DiaryNotifier {
  _InboxDiaryNotifier(
    this.response, {
    this.entryBeforeError,
    this.initialEntries = const [],
  });

  final Future<DiaryAddResult> response;
  final DiaryEntry? entryBeforeError;
  final List<DiaryEntry> initialEntries;
  final captured = <String>[];

  @override
  List<DiaryEntry> build() => initialEntries;

  @override
  Future<DiaryAddResult> addEntry(String content) {
    captured.add(content);
    if (entryBeforeError != null) {
      state = [entryBeforeError!, ...state];
    }
    return response;
  }
}

class _InboxTodos extends TodoListNotifier {
  _InboxTodos([this.initialTodos = const []]);

  final List<TodoTask> initialTodos;

  @override
  List<TodoTask> build() => initialTodos;
}

class _InboxNotes extends NotebookListNotifier {
  @override
  List<NotebookEntry> build() => const [];
}

class _InboxRules extends ReminderRuleNotifier {
  _InboxRules([this.rules = const []]);
  final List<ReminderRule> rules;
  @override
  List<ReminderRule> build() => rules;
}

class _InboxDensity extends UiDensityNotifier {
  @override
  UiDensity build() => UiDensity.standard;
}

class _InboxRevision extends PendingInboxRevisionNotifier {
  @override
  int build() => 0;
}

Future<void> _pumpInbox(
  WidgetTester tester,
  _InboxDiaryNotifier diary, {
  List<ReminderRule> rules = const [],
  List<TodoTask> todos = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        allEntriesProvider.overrideWith(() => diary),
        todoListProvider.overrideWith(() => _InboxTodos(todos)),
        notebookListProvider.overrideWith(_InboxNotes.new),
        reminderRuleProvider.overrideWith(() => _InboxRules(rules)),
        chatHistoryStoreProvider.overrideWithValue(MemoryChatHistoryStore()),
        uiDensityProvider.overrideWith(_InboxDensity.new),
        pendingInboxRevisionProvider.overrideWith(_InboxRevision.new),
      ],
      child: MaterialApp(
        theme: ZenTheme.lightTheme,
        home: const Scaffold(body: InboxView()),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final width in [390.0, 1100.0]) {
    testWidgets('inbox composer remains visible while scrolling at $width', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final diary = _InboxDiaryNotifier(
        Future.value(const DiaryAddResult(DiaryAddOutcome.savedOnly)),
        initialEntries: List.generate(
          25,
          (i) => DiaryEntry(
            id: 'scroll-$i',
            content: '记录 $i',
            timestamp: DateTime.now(),
            category: 'draft',
          ),
        ),
      );
      await _pumpInbox(tester, diary);
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      final before = tester.getRect(field);
      await tester.drag(
        find.byKey(const PageStorageKey('inbox-records')),
        const Offset(0, -900),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(field), before);
      expect(field.hitTestable(), findsOneWidget);
      await tester.enterText(field, '输入框一直在这里');
      expect(tester.widget<TextField>(field).controller!.text, '输入框一直在这里');
      expect(tester.takeException(), isNull);
    });
  }

  for (final hasReminder in [false, true]) {
    testWidgets(
      'inbox capture records provenance and routes reminder=$hasReminder',
      (tester) async {
        final now = DateTime.now();
        final entry = DiaryEntry(
          id: 'trace-source',
          content: '明天吃饭',
          timestamp: now,
          category: hasReminder ? 'event' : 'draft',
          eventTime: hasReminder ? now.add(const Duration(days: 1)) : null,
        );
        final notifier = _InboxDiaryNotifier(
          Future.value(
            DiaryAddResult(
              hasReminder
                  ? DiaryAddOutcome.aiUpdated
                  : DiaryAddOutcome.aiDisabled,
              entryId: entry.id,
            ),
          ),
          entryBeforeError: entry,
        );
        await _pumpInbox(
          tester,
          notifier,
          rules: hasReminder
              ? [
                  ReminderRule(
                    id: 'trace-rule',
                    title: '吃饭提醒',
                    targetType: 'event',
                    targetId: entry.id,
                    anchorTime: entry.eventTime,
                  ),
                ]
              : [],
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byType(InboxView)),
        );
        container.read(navIndexProvider.notifier).setIndex(navIndexInbox);
        await tester.enterText(find.byType(TextField), entry.content);
        await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
        await tester.pumpAndSettle();
        final sessions = container.read(chatControllerProvider).sessions;
        expect(sessions, hasLength(1));
        expect(sessions.single.messages.first.content, entry.content);
        expect(
          container.read(navIndexProvider),
          hasReminder ? navIndexChat : navIndexInbox,
        );
        expect(notifier.captured, [entry.content]);
        expect(tester.takeException(), isNull);
      },
    );
  }

  late Directory hiveDirectory;

  setUpAll(() async {
    hiveDirectory = await Directory.systemTemp.createTemp('zendiary-inbox-');
    Hive.init(hiveDirectory.path);
    await Hive.openBox(DBService.settingsBoxName);
    await Hive.openBox(DBService.reminderRuleBoxName);
  });

  tearDownAll(() async {
    await Hive.close();
    if (hiveDirectory.existsSync()) {
      await hiveDirectory.delete(recursive: true);
    }
  });

  testWidgets(
    'pending unscheduled todo reminder asks for an explicit time',
    (tester) async {
      final now = DateTime(2026, 9, 4, 8);
      final entry = DiaryEntry(
        id: 'pending-unscheduled-reminder-source',
        content: '提醒我复习第三章',
        timestamp: now,
        category: 'todo',
      );
      final todo = TodoTask(
        id: 'pending-unscheduled-reminder-todo',
        title: '复习第三章',
        sourceEntryId: entry.id,
        createdAt: now,
      );
      await tester.runAsync(
        () => PendingConfirmationService.save(
          entry: entry,
          intent: const AiParsedIntent(
            category: 'todo',
            reminder: AiReminderCandidate(enabled: true),
          ),
        ),
      );
      addTearDown(() => PendingConfirmationService.clear(entry.id));

      await _pumpInbox(
        tester,
        _InboxDiaryNotifier(
          Future.value(const DiaryAddResult(DiaryAddOutcome.savedOnly)),
          initialEntries: [entry],
        ),
        todos: [todo],
      );
      await tester.pumpAndSettle();

      expect(find.text('待指定时间的待办提醒'), findsOneWidget);
    expect(find.textContaining('尚未指定提醒时刻'), findsOneWidget);
      expect(find.text('选择提醒时间'), findsOneWidget);
      expect(find.text('按建议安排'), findsNothing);
      expect(PendingConfirmationService.loadAll(), hasLength(1));

      await tester.tap(find.text('选择提醒时间'));
      await tester.pumpAndSettle();
      expect(find.text('选择提醒日期'), findsOneWidget);
      final dateDialogActions = find.descendant(
        of: find.byType(DatePickerDialog),
        matching: find.byType(TextButton),
      );
      expect(dateDialogActions, findsAtLeastNWidgets(1));
      await tester.tap(dateDialogActions.first);
      await tester.pumpAndSettle();

      expect(find.text('待指定时间的待办提醒'), findsOneWidget);
      expect(PendingConfirmationService.loadAll(), hasLength(1));
      expect(
        (ProviderScope.containerOf(tester.element(find.byType(InboxView)))
                .read(todoListProvider)
                .single)
            .scheduledAt,
        isNull,
      );
    },
  );

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  ]) {
    testWidgets('Inbox submits with ${key.keyLabel} only once while saving', (
      tester,
    ) async {
      final completer = Completer<DiaryAddResult>();
      final diary = _InboxDiaryNotifier(completer.future);
      await _pumpInbox(tester, diary);
      await tester.enterText(find.byType(TextField), '10:20提醒我吃饭');
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.sendKeyEvent(key);
      expect(diary.captured, ['10:20提醒我吃饭']);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '10:20提醒我吃饭',
      );
      completer.complete(const DiaryAddResult(DiaryAddOutcome.savedOnly));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    });
  }

  testWidgets('Inbox Shift Enter inserts a newline without submitting', (
    tester,
  ) async {
    final diary = _InboxDiaryNotifier(
      Future.value(const DiaryAddResult(DiaryAddOutcome.savedOnly)),
    );
    await _pumpInbox(tester, diary);
    await tester.enterText(find.byType(TextField), '第一行');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(diary.captured, isEmpty);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '第一行\n',
    );
  });

  testWidgets('Inbox Enter does not submit unfinished Chinese composition', (
    tester,
  ) async {
    final diary = _InboxDiaryNotifier(
      Future.value(const DiaryAddResult(DiaryAddOutcome.savedOnly)),
    );
    await _pumpInbox(tester, diary);
    await tester.enterText(find.byType(TextField), 'chi');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'chi',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 3),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(diary.captured, isEmpty);
  });

  testWidgets('Inbox does not claim a capture is saved before it finishes', (
    tester,
  ) async {
    final completer = Completer<DiaryAddResult>();
    final diary = _InboxDiaryNotifier(completer.future);
    await _pumpInbox(tester, diary);

    await tester.enterText(find.byType(TextField), '明天交课程论文');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();

    expect(find.text('正在保存…'), findsOneWidget);
    expect(find.text('已保存到收件箱'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '明天交课程论文',
    );

    completer.complete(
      const DiaryAddResult(
        DiaryAddOutcome.aiNotConfigured,
        entryId: 'inbox-capture-1',
      ),
    );
    await tester.pump();

    expect(diary.captured, ['明天交课程论文']);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text('已保存，先保留原文（整理功能未设置）'), findsOneWidget);
  });

  testWidgets('Inbox keeps the capture when the first save fails', (
    tester,
  ) async {
    final completer = Completer<DiaryAddResult>();
    final diary = _InboxDiaryNotifier(completer.future);
    await _pumpInbox(tester, diary);

    await tester.enterText(find.byType(TextField), '记得带学生证');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    completer.completeError(StateError('write failed'));
    await tester.pump();

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '记得带学生证',
    );
    expect(find.text('这条内容还没有保存，仍在输入框里，请稍后重试'), findsOneWidget);
  });

  testWidgets('Inbox keeps both thoughts after the error message disappears', (
    tester,
  ) async {
    final completer = Completer<DiaryAddResult>();
    await _pumpInbox(tester, _InboxDiaryNotifier(completer.future));
    await tester.enterText(find.byType(TextField), '带学生证');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '打印论文');
    completer.completeError(StateError('write failed'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '带学生证\n\n打印论文',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Inbox can leave while a capture fails asynchronously', (
    tester,
  ) async {
    final completer = Completer<DiaryAddResult>();
    await _pumpInbox(tester, _InboxDiaryNotifier(completer.future));
    await tester.enterText(find.byType(TextField), '带学生证');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    completer.completeError(StateError('write failed'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Inbox distinguishes a saved original from a later failure', (
    tester,
  ) async {
    final completer = Completer<DiaryAddResult>();
    final diary = _InboxDiaryNotifier(
      completer.future,
      entryBeforeError: DiaryEntry(
        id: 'inbox-capture-2',
        content: '准备周五的展示',
        timestamp: DateTime(2026, 9, 7, 10),
      ),
    );
    await _pumpInbox(tester, diary);

    await tester.enterText(find.byType(TextField), '准备周五的展示');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    completer.completeError(StateError('organize failed'));
    await tester.pump();

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text('原文已保存，整理还没完成，已留在收件箱'), findsOneWidget);
  });
}
