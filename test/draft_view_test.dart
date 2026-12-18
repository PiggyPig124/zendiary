import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/ai_settings.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/views/draft/draft_view.dart';
import 'package:zendiary/views/settings/settings_view.dart';

class _FakeDiaryNotifier extends DiaryNotifier {
  _FakeDiaryNotifier(this.response, {this.entryBeforeError});

  final Future<DiaryAddResult> response;
  final DiaryEntry? entryBeforeError;
  final captured = <String>[];

  @override
  List<DiaryEntry> build() => const [];

  @override
  Future<DiaryAddResult> addEntry(String content) {
    captured.add(content);
    if (entryBeforeError != null) {
      state = [entryBeforeError!, ...state];
    }
    return response;
  }
}

class _FakeAiSettingsNotifier extends AISettingsNotifier {
  @override
  AISettings build() => const AISettings();
}

Future<void> _pumpDraft(WidgetTester tester, _FakeDiaryNotifier diary) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        allEntriesProvider.overrideWith(() => diary),
        aiSettingsProvider.overrideWith(_FakeAiSettingsNotifier.new),
      ],
      child: MaterialApp(
        theme: ZenTheme.lightTheme,
        home: const Scaffold(body: DraftView()),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('does not claim a capture is saved before persistence finishes', (
    tester,
  ) async {
    final completer = Completer<DiaryAddResult>();
    final diary = _FakeDiaryNotifier(completer.future);
    await _pumpDraft(tester, diary);

    await tester.enterText(find.byType(TextField), '明天交课程论文');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();

    expect(find.text('正在保存…'), findsOneWidget);
    expect(find.text('已保存到随笔'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '明天交课程论文',
    );

    completer.complete(
      const DiaryAddResult(
        DiaryAddOutcome.aiNotConfigured,
        entryId: 'capture-1',
      ),
    );
    await tester.pump();

    expect(diary.captured, ['明天交课程论文']);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text('已保存到随笔，先保留原文（整理功能未设置）'), findsOneWidget);
  });

  testWidgets('keeps the capture in the field when saving fails', (
    tester,
  ) async {
    final completer = Completer<DiaryAddResult>();
    final diary = _FakeDiaryNotifier(completer.future);
    await _pumpDraft(tester, diary);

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

  testWidgets('reports a saved original when later organization fails', (
    tester,
  ) async {
    final completer = Completer<DiaryAddResult>();
    final diary = _FakeDiaryNotifier(
      completer.future,
      entryBeforeError: DiaryEntry(
        id: 'capture-2',
        content: '准备周五的展示',
        timestamp: DateTime(2026, 9, 7, 10),
      ),
    );
    await _pumpDraft(tester, diary);

    await tester.enterText(find.byType(TextField), '准备周五的展示');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    completer.completeError(StateError('organize failed'));
    await tester.pump();

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text('原文已保存，整理还没完成，已留在随笔'), findsOneWidget);
  });

  testWidgets('retains both thoughts when the first save fails', (
    tester,
  ) async {
    final completer = Completer<DiaryAddResult>();
    final diary = _FakeDiaryNotifier(completer.future);
    await _pumpDraft(tester, diary);

    await tester.enterText(find.byType(TextField), '原来的捕捉');
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '刚想到的新捕捉');

    completer.completeError(StateError('write failed'));
    await tester.pump();

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '原来的捕捉\n\n刚想到的新捕捉',
    );
    expect(find.text('原内容未保存，已和新输入一起保留在输入框里'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '原来的捕捉\n\n刚想到的新捕捉',
    );
  });

  testWidgets('can reuse the capture focus node after the page is destroyed', (
    tester,
  ) async {
    final firstDiary = _FakeDiaryNotifier(
      Future.value(const DiaryAddResult(DiaryAddOutcome.savedOnly)),
    );
    await _pumpDraft(tester, firstDiary);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    final secondDiary = _FakeDiaryNotifier(
      Future.value(const DiaryAddResult(DiaryAddOutcome.savedOnly)),
    );
    await _pumpDraft(tester, secondDiary);

    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
