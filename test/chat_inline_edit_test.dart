import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/chat_message.dart';
import 'package:zendiary/models/chat_session.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/chat_provider.dart';
import 'package:zendiary/services/workspace_action_service.dart';
import 'package:zendiary/views/chat/chat_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ProviderContainer container;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('zen-chat-edit-');
    Hive.init(dir.path);
    for (final name in [
      DBService.settingsBoxName,
      DBService.diaryBoxName,
      DBService.todoBoxName,
      DBService.noteBoxName,
      DBService.reminderRuleBoxName,
    ]) {
      await Hive.openBox(name);
    }
  });
  tearDown(() async {
    container.dispose();
    await Hive.close();
    await dir.delete(recursive: true);
  });
  Future<String> pumpCreated(
    WidgetTester tester, {
    bool deleted = false,
    bool localCapture = false,
    bool draft = false,
    String type = 'todo',
    bool completed = false,
  }) async {
    final store = MemoryChatHistoryStore();
    container = ProviderContainer(
      overrides: [chatHistoryStoreProvider.overrideWithValue(store)],
    );
    final result = draft
        ? (await tester.runAsync(() async {
            final entry = DiaryEntry(
              id: 'draft-source',
              content: '申请邮件发送',
              timestamp: DateTime.now(),
            );
            await Hive.box(
              DBService.diaryBoxName,
            ).put(entry.id, entry.toJson());
            return <String, dynamic>{
              'ok': true,
              'data': {'type': 'draft', 'id': entry.id, 'title': entry.content},
            };
          }))!
        : (await tester.runAsync(
            () => container
                .read(workspaceActionServiceProvider)
                .execute('create_item', {
                  'type': type,
                  'title': '申请邮件发送',
                  if (type == 'event') 'eventTime': '2026-09-21T11:00:00',
                  if (completed) 'isCompleted': true,
                }),
          ))!;
    expect(result['ok'], true);
    final id = (result['data'] as Map)['id'] as String;
    await store.saveSessions([
      ChatSession(
        id: 'test',
        title: '对话',
        messages: [
          ChatMessage(
            role: localCapture ? 'assistant' : 'tool',
            content: '',
            toolCallId: 'create',
            name: localCapture ? 'inbox_capture' : 'create_item',
            toolResult: result,
          ),
        ],
      ),
    ]);
    if (deleted) {
      await tester.runAsync(() => Hive.box(DBService.todoBoxName).delete(id));
      container.invalidate(todoListProvider);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ZenTheme.lightTheme,
          home: const Scaffold(body: ChatView()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return id;
  }

  testWidgets(
    'chat edit saves the existing todo and leaves conversation visible',
    (tester) async {
      final id = await pumpCreated(tester);
      await tester.tap(find.text('编辑').first);
      await tester.pumpAndSettle();
      expect(find.text('编辑待办内容'), findsOneWidget);
      final title = find.byWidgetPredicate(
        (w) => w is TextField && w.controller?.text == '申请邮件发送',
      );
      expect(title, findsOneWidget);
      await tester.enterText(title, '发送申请邮件给导师');
      await tester.runAsync(() async {
        await tester.tap(find.text('保存').last);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(container.read(todoListProvider).single.id, id);
      expect(container.read(todoListProvider).single.title, '发送申请邮件给导师');
      expect(
        (Hive.box(DBService.todoBoxName).get(id) as Map)['title'],
        '发送申请邮件给导师',
      );
      expect(find.byType(ChatView), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      var closed = false;
      final closing = Hive.close().then((_) => closed = true);
      for (var i = 0; i < 100 && !closed; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(closed, isTrue);
      await closing;
    },
  );
  testWidgets('inbox provenance card opens the existing item editor', (
    tester,
  ) async {
    await pumpCreated(tester, localCapture: true);
    expect(find.text('收件箱记录'), findsOneWidget);
    await tester.tap(find.text('编辑').first);
    await tester.pumpAndSettle();
    expect(find.text('编辑待办内容'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'completed todo opens an editable form without losing completion',
    (tester) async {
      final id = await pumpCreated(tester, completed: true);
      final completedAt = container.read(todoListProvider).single.completedAt;
      await tester.tap(find.text('编辑').first);
      await tester.pumpAndSettle();
      expect(find.text('编辑待办内容'), findsOneWidget);
      final title = find.byWidgetPredicate(
        (w) => w is TextField && w.controller?.text == '申请邮件发送',
      );
      await tester.enterText(title, '邮件已发送');
      await tester.runAsync(() async {
        await tester.tap(find.text('保存').last);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      final todo = container.read(todoListProvider).single;
      expect(todo.id, id);
      expect(todo.title, '邮件已发送');
      expect(todo.isCompleted, isTrue);
      expect(todo.completedAt, completedAt);
      expect(find.byType(ChatView), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      var closed = false;
      final closing = Hive.close().then((_) => closed = true);
      for (var i = 0; i < 100 && !closed; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(closed, isTrue);
      await closing;
    },
  );
  testWidgets(
    'event edit opens its form directly and cancellation keeps chat',
    (tester) async {
      final id = await pumpCreated(tester, type: 'event');
      await tester.tap(find.text('编辑').first);
      await tester.pumpAndSettle();
      expect(find.text('编辑时间线事件'), findsOneWidget);
      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();
      expect(container.read(allEntriesProvider).single.id, id);
      expect(container.read(allEntriesProvider).single.content, '申请邮件发送');
      expect(find.byType(ChatView), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('draft provenance card resolves saved original for editing', (
    tester,
  ) async {
    await pumpCreated(tester, localCapture: true, draft: true);
    expect(find.text('原文已保存 · 未分类'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '编辑').first)
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.text('编辑').first);
    await tester.pumpAndSettle();
    expect(find.text('编辑原文'), findsOneWidget);
    final field = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.controller?.text == '申请邮件发送',
    );
    await tester.enterText(field, '回donor邮件');
    await tester.runAsync(() async {
      await tester.tap(find.text('保存').last);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(container.read(allEntriesProvider).single.content, '回donor邮件');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    var closed = false;
    final closing = Hive.close().then((_) => closed = true);
    for (var i = 0; i < 100 && !closed; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(closed, true);
    await closing;
  });
  testWidgets('mobile edit cancellation preserves the original todo', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpCreated(tester);
    await tester.tap(find.text('编辑').first);
    await tester.pumpAndSettle();
    expect(find.text('编辑待办内容'), findsOneWidget);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(container.read(todoListProvider).single.title, '申请邮件发送');
    expect(tester.takeException(), isNull);
  });
  testWidgets('deleted result cannot edit a stale snapshot on mobile', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpCreated(tester, deleted: true);
    final edits = find.widgetWithText(TextButton, '编辑');
    for (final button in tester.widgetList<TextButton>(edits)) {
      expect(button.onPressed, isNull);
    }
    expect(tester.takeException(), isNull);
  });
}
