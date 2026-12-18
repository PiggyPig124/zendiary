import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
  var status = 200;
  Map<String, dynamic> answer = {};
  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    status = 200;
    directory = await Directory.systemTemp.createTemp('zen-model-result-');
    Hive.init(directory.path);
    for (final box in [
      DBService.settingsBoxName,
      DBService.diaryBoxName,
      DBService.todoBoxName,
      DBService.noteBoxName,
      DBService.reminderRuleBoxName,
    ]) {
      await Hive.openBox(box);
    }
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      await request.drain<void>();
      request.response.statusCode = status;
      request.response.write(jsonEncode(answer));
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
  Map<String, dynamic> response(
    Map<String, dynamic> value, {
    String finish = 'stop',
  }) => {
    'choices': [
      {
        'finish_reason': finish,
        'message': {'content': jsonEncode(value)},
      },
    ],
  };
  test('failed note creation keeps the original as an inbox draft', () async {
    answer = response({'category': 'note', 'summary': '课堂资料'});
    container.read(notebookListProvider);
    await Hive.box(DBService.noteBoxName).close();
    await expectLater(
      container.read(allEntriesProvider.notifier).addEntry('课堂资料原文'),
      throwsA(isA<HiveError>()),
    );
    expect(container.read(allEntriesProvider).single.category, 'draft');
    expect(container.read(allEntriesProvider).single.content, '课堂资料原文');
    expect(container.read(notebookListProvider), isEmpty);
    expect(Hive.box(DBService.diaryBoxName).values.single['category'], 'draft');
  });
  test('model todo without dates creates one actionable task', () async {
    answer = response({
      'category': 'todo',
      'todos': ['回donor邮件'],
    });
    final result = await container
        .read(allEntriesProvider.notifier)
        .addEntry('待办：回donor邮件');
    expect(result.outcome, DiaryAddOutcome.todoCreated);
    final todo = container.read(todoListProvider).single;
    expect(todo.title, '回donor邮件');
    expect(todo.sourceEntryId, result.entryId);
    expect(todo.deadline, isNull);
    expect(todo.scheduledAt, isNull);
  });
  test(
    'failed configured model preserves original without silently using rules',
    () async {
      status = 503;
      answer = {};
      final result = await container
          .read(allEntriesProvider.notifier)
          .addEntry('11:30提醒我吃饭');
      expect(result.outcome, DiaryAddOutcome.aiFailed);
      expect(result.failureReason, contains('503'));
      expect(container.read(allEntriesProvider).single.category, 'draft');
      expect(container.read(todoListProvider), isEmpty);
      expect(Hive.box(DBService.reminderRuleBoxName).isEmpty, true);
    },
  );
  test(
    'truncated and missing classification responses are explicit failures',
    () async {
      for (final payload in [
        response({'category': 'todo'}, finish: 'length'),
        response({}),
      ]) {
        answer = payload;
        final result = await container
            .read(allEntriesProvider.notifier)
            .addEntry('待办：回donor邮件');
        expect(result.outcome, DiaryAddOutcome.aiFailed);
        expect(result.failureReason, isNotEmpty);
      }
      expect(container.read(todoListProvider), isEmpty);
    },
  );
}
