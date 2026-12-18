import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zendiary/cli/zd_cli.dart';
import 'package:zendiary/models/change_record.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/services/local_bridge_service.dart';
import 'package:zendiary/services/local_data_service.dart';
import 'package:zendiary/services/workspace_action_service.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('zendiary-cli-test-');
  });

  tearDown(() async {
    await Hive.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  Future<({int code, Map<String, dynamic> json, String raw})> runCli(
    List<String> args, {
    String? stdinContent,
  }) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runZdCli(
      ['--data-dir', dir.path, ...args],
      stdinContent: stdinContent,
      out: out,
      err: err,
    );
    final raw = out.toString().trim();
    final decoded = raw.isEmpty ? <String, dynamic>{} : jsonDecode(raw) as Map;
    return (
      code: code,
      json: decoded.map((k, v) => MapEntry(k.toString(), v)),
      raw: raw,
    );
  }

  test('offline CLI supports status, --yes gate, create/course_update, history and undo', () async {
    final status = await runCli(['status']);
    expect(status.code, 0);
    expect(status.json['mode'], 'offline');

    final createSpec = jsonEncode({
      'mode': 'operations',
      'operations': [
        {
          'action': 'create_item',
          'args': {
            'type': 'todo',
            'title': '[DEMO101] Quiz 1',
            'category': 'DEMO101',
            'deadline': '2026-12-22T23:59:00+08:00',
            'progress': '完成第一部分',
            'isCompleted': true,
          },
        },
      ],
    });

    final denied = await runCli(['apply', '-'], stdinContent: createSpec);
    expect(denied.code, 2);
    expect(denied.json['requiresConfirmation'], isTrue);

    final emptyList = await runCli(['list', '--type', 'todo']);
    expect((emptyList.json['data'] as Map)['total'], 0);

    final applied = await runCli(['apply', '-', '--yes'], stdinContent: createSpec);
    expect(applied.code, 0);
    expect(applied.json['ok'], isTrue);
    expect(applied.json['backupPath'], isNotNull);

    final listed = await runCli(['list', '--type', 'todo', '--course', 'DEMO101']);
    final items = (listed.json['data'] as Map)['items'] as List;
    expect(items, hasLength(1));
    final todoId = (items.single as Map)['id'] as String;

    final fetched = await runCli(['get', 'todo', todoId]);
    expect(fetched.code, 0);
    expect(((fetched.json['data'] as Map)['reminders'] as List), isNotEmpty);

    final courseSpec = jsonEncode({
      'mode': 'course_update',
      'updates': [
        {
          'id': todoId,
          'deadline': '2026-12-24T23:59:00+08:00',
          'informationStatus': 'confirmed',
          'verifiedAt': '2026-12-14T21:30:00+08:00',
          'sourceNote': 'DEMO101 syllabus',
        },
      ],
    });

    final diff = await runCli(['diff', '-'], stdinContent: courseSpec);
    expect(diff.code, 0);
    expect((diff.json['summary'] as Map)['changedCount'], 1);

    final courseApplied = await runCli(
      ['apply', '-', '--yes'],
      stdinContent: courseSpec,
    );
    expect(courseApplied.code, 0);
    final courseChangeId = (courseApplied.json['changeIds'] as List).single as String;

    final afterCourse = await runCli(['get', 'todo', todoId]);
    final data = afterCourse.json['data'] as Map;
    expect(data['isCompleted'], isTrue);
    expect((data['context'] as Map)['progress'], '完成第一部分');
    expect(data['deadline'], contains('2026-12-24'));

    final history = await runCli(['history', '--source', 'agent_cli']);
    expect(history.code, 0);
    expect((history.json['data'] as List), hasLength(2));

    final undone = await runCli(['undo', courseChangeId]);
    expect(undone.code, 0);
    final restored = await runCli(['get', 'todo', todoId]);
    expect((restored.json['data'] as Map)['deadline'], contains('2026-12-22'));
  });

  test('CLI automatically uses live bridge when desktop app is running without leaking token', () async {
    Hive.init(dir.path);
    for (final name in LocalDataService.boxNames) {
      await Hive.openBox(name);
    }
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final bridge = LocalBridgeService(
      dataDirectoryPath: dir.path,
      actions: container.read(workspaceActionServiceProvider),
    );
    await bridge.start();
    addTearDown(bridge.stop);

    final status = await runCli(['status']);
    expect(status.code, 0);
    expect(status.json['mode'], 'live_bridge');
    expect(status.raw.contains(bridge.token!), isFalse);

    final spec = jsonEncode({
      'mode': 'operations',
      'operations': [
        {
          'action': 'create_item',
          'args': {
            'type': 'todo',
            'title': '[DEMO102] Live Bridge Task',
            'category': 'DEMO102',
          },
        },
      ],
    });

    final applied = await runCli(['apply', '-', '--yes'], stdinContent: spec);
    expect(applied.code, 0);
    expect(applied.json['ok'], isTrue);
    expect(applied.raw.contains(bridge.token!), isFalse);

    final todos = container.read(todoListProvider);
    expect(todos, hasLength(1));
    expect(todos.single.title, '[DEMO102] Live Bridge Task');

    final history = await runCli(['history', '--source', 'agent_cli']);
    final entry = (history.json['data'] as List).single as Map;
    expect(entry['source'], ChangeSource.agentCli.wireName);

    final undone = await runCli(['undo', entry['changeId'] as String]);
    expect(undone.code, 0);
    expect(container.read(todoListProvider).single.isArchived, isTrue);
  });
}
