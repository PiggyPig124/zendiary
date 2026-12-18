import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/core/theme/zen_theme.dart';
import 'package:zendiary/models/ai_parsed_intent.dart';
import 'package:zendiary/models/diary_entry.dart';
import 'package:zendiary/providers/chat_provider.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/services/pending_confirmation_service.dart';
import 'package:zendiary/views/chat/chat_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'chat confirms only its own source reminder without recreating the event',
    (tester) async {
      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('zen-chat-confirm-'),
      );
      Hive.init(dir!.path);
      await tester.runAsync(() async {
        for (final box in [
          DBService.settingsBoxName,
          DBService.diaryBoxName,
          DBService.todoBoxName,
          DBService.noteBoxName,
          DBService.reminderRuleBoxName,
        ]) {
          await Hive.openBox(box);
        }
        for (final id in ['own', 'other']) {
          final entry = DiaryEntry(
            id: id,
            content: '$id 事件',
            category: 'event',
            timestamp: DateTime.now(),
            eventTime: DateTime.now().add(const Duration(days: 1)),
          );
          await Hive.box(DBService.diaryBoxName).put(id, entry.toJson());
          await PendingConfirmationService.save(
            entry: entry,
            intent: AiParsedIntent(
              category: 'event',
              eventTime: entry.eventTime,
              reminder: const AiReminderCandidate(
                enabled: true,
                requiresConfirmation: true,
                advanceMinutes: [30],
              ),
            ),
          );
        }
      });
      final container = ProviderContainer(
        overrides: [
          chatHistoryStoreProvider.overrideWithValue(MemoryChatHistoryStore()),
        ],
      );
      await container
          .read(chatControllerProvider.notifier)
          .recordCapture(
            sourceId: 'own',
            sourceText: '明天提醒我',
            reply: '请确认提醒',
            activate: true,
          );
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
      expect(find.text('确认提醒'), findsOneWidget);
      await tester.tap(find.text('确认'));
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(
        container.read(reminderRuleProvider).where((r) => r.targetId == 'own'),
        hasLength(1),
      );
      expect(Hive.box(DBService.diaryBoxName).length, 2);
      expect(PendingConfirmationService.loadAll().map((r) => r.entry.id), [
        'other',
      ]);
      expect(
        container
            .read(chatControllerProvider)
            .activeSession!
            .messages
            .last
            .content,
        contains('已确认提醒'),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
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
      await tester.runAsync(() => dir.delete(recursive: true));
    },
  );
}
