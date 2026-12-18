import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zendiary/core/database/db_service.dart';
import 'package:zendiary/models/ai_settings.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/notebook_provider.dart';
import 'package:zendiary/services/ai_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late HttpServer server;
  late ProviderContainer container;
  late HttpOverrides? previousOverrides;
  var closeDiaryBeforeResponse = false;

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    closeDiaryBeforeResponse = false;
    directory = await Directory.systemTemp.createTemp('zen-note-handoff-');
    Hive.init(directory.path);
    for (final name in [
      DBService.settingsBoxName,
      DBService.diaryBoxName,
      DBService.todoBoxName,
      DBService.noteBoxName,
      DBService.reminderRuleBoxName,
    ]) {
      await Hive.openBox(name);
    }
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      await request.drain<void>();
      if (closeDiaryBeforeResponse) {
        await Hive.box(DBService.diaryBoxName).close();
      }
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'finish_reason': 'stop',
              'message': {
                'content': jsonEncode({
                  'category': 'note',
                  'ai_summary': '课程笔记',
                  'tags': ['线性代数', '复习'],
                }),
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    await AIService.saveSettings(
      AISettings(
        enabled: true,
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        apiKey: 'test',
        modelName: 'test',
      ),
    );
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await server.close(force: true);
    await Hive.close();
    await directory.delete(recursive: true);
    HttpOverrides.global = previousOverrides;
  });

  test('successful note handoff preserves the full source for undo', () async {
    const original = '\n  线性代数复习记录：\n先整理特征值例题。  \n';
    final result = await container
        .read(allEntriesProvider.notifier)
        .addEntry(original);

    expect(result.outcome, DiaryAddOutcome.noteCreated);
    expect(result.noteId, isNotNull);
    expect(result.sourceEntry?.content, original);
    expect(result.sourceEntry?.category, 'note');
    expect(result.sourceEntry?.tags, ['线性代数', '复习']);
    expect(container.read(allEntriesProvider), isEmpty);
    expect(Hive.box(DBService.diaryBoxName).isEmpty, isTrue);

    final note = container.read(notebookListProvider).single;
    expect(note.id, result.noteId);
    expect(note.title, '课程笔记');
    expect(note.content, original);
    expect(note.tags, ['线性代数', '复习']);

    container.read(notebookListProvider.notifier).deleteNote(note.id);
    await Hive.box(DBService.noteBoxName).flush();
    container
        .read(allEntriesProvider.notifier)
        .restoreEntry(result.sourceEntry!);
    await Hive.box(DBService.diaryBoxName).flush();

    final restored = container.read(allEntriesProvider).single;
    expect(restored.id, result.sourceEntry!.id);
    expect(restored.content, original);
    expect(restored.tags, ['线性代数', '复习']);
    expect(restored.aiSummary, '课程笔记');
    expect(Hive.box(DBService.noteBoxName).isEmpty, isTrue);
    expect(Hive.box(DBService.diaryBoxName).values.single['content'], original);
  });

  test(
    'failed source deletion retains both the note and recoverable draft',
    () async {
      closeDiaryBeforeResponse = true;
      const original = '原文：先读教材，再做课后习题。';

      await expectLater(
        container.read(allEntriesProvider.notifier).addEntry(original),
        throwsA(isA<HiveError>()),
      );

      // The note write completes before the source delete. A failed delete leaves
      // both copies recoverable, while addEntry cannot report noteCreated.
      expect(container.read(notebookListProvider).single.content, original);
      final draft = container.read(allEntriesProvider).single;
      expect(draft.content, original);
      expect(draft.category, 'draft');

      await Hive.openBox(DBService.diaryBoxName);
      final storedDraft = Hive.box(DBService.diaryBoxName).values.single as Map;
      expect(storedDraft['content'], original);
      expect(storedDraft['category'], 'draft');
    },
  );
}
