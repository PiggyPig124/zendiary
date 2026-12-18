import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zendiary/models/change_record.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/providers/app_providers.dart';
import 'package:zendiary/providers/change_log_provider.dart';
import 'package:zendiary/providers/reminder_rule_provider.dart';
import 'package:zendiary/services/local_bridge_service.dart';
import 'package:zendiary/services/local_data_service.dart';
import 'package:zendiary/services/workspace_action_service.dart';

void main() {
  late Directory dir;
  late ProviderContainer container;
  late LocalBridgeService bridge;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('zendiary-bridge-test-');
    Hive.init(dir.path);
    for (final name in LocalDataService.boxNames) {
      await Hive.openBox(name);
    }
    container = ProviderContainer();
    bridge = LocalBridgeService(
      dataDirectoryPath: dir.path,
      actions: container.read(workspaceActionServiceProvider),
      backup: () async {
        final snapshots = Directory(
          '${dir.path}${Platform.pathSeparator}zendiary_backups${Platform.pathSeparator}before_cli',
        );
        await LocalDataService.exportBackup(backupDirectory: snapshots);
      },
    );
    await bridge.start();
  });

  tearDown(() async {
    await bridge.stop();
    container.dispose();
    await Hive.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  Future<({int status, Map<String, dynamic> body})> request(
    String method,
    String path, {
    String? token,
    Map<String, dynamic>? jsonBody,
  }) async {
    final client = HttpClient();
    try {
      final req = await client.open(
        method,
        InternetAddress.loopbackIPv4.address,
        bridge.port!,
        path,
      );
      if (token != null) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (jsonBody != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(jsonBody));
      }
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(text) as Map;
      return (
        status: res.statusCode,
        body: decoded.map((k, v) => MapEntry(k.toString(), v)),
      );
    } finally {
      client.close(force: true);
    }
  }

  test('writes discovery file, rejects bad tokens, and cleans up on stop', () async {
    expect(bridge.discoveryFile.existsSync(), isTrue);

    final unauth = await request('GET', '/v1/health');
    expect(unauth.status, HttpStatus.unauthorized);

    final wrong = await request('GET', '/v1/health', token: 'wrong-token');
    expect(wrong.status, HttpStatus.unauthorized);

    final ok = await request('GET', '/v1/health', token: bridge.token);
    expect(ok.status, HttpStatus.ok);
    expect(ok.body['ok'], isTrue);
    expect(ok.body['dataDir'], dir.path);

    await bridge.stop();
    expect(bridge.discoveryFile.existsSync(), isFalse);
  });

  test('batch diff makes zero mutations and batch apply logs agent_cli with backup', () async {
    final existing = TodoTask(
      id: 'demo-task-1',
      title: '[DEMO101] Homework 1',
      createdAt: DateTime(2026, 12, 1),
      isCompleted: true,
      completedAt: DateTime(2026, 12, 2, 10),
      context: const TaskContext(
        course: 'DEMO101',
        progress: '已完成第1题',
        informationStatus: InformationStatus.unverified,
      ),
    );
    await container.read(todoListProvider.notifier).createTodo(existing);

    final diffSpec = {
      'mode': 'course_update',
      'updates': [
        {
          'id': existing.id,
          'deadline': '2026-12-20T23:59:00+08:00',
          'informationStatus': 'confirmed',
          'verifiedAt': '2026-12-14T21:00:00+08:00',
          'sourceNote': 'DEMO syllabus',
        },
      ],
    };

    final diffRes = await request(
      'POST',
      '/v1/batch/diff',
      token: bridge.token,
      jsonBody: diffSpec,
    );
    expect(diffRes.status, HttpStatus.ok);
    expect((diffRes.body['summary'] as Map)['changedCount'], 1);
    expect(container.read(todoListProvider).single.deadline, isNull);

    final applyRes = await request(
      'POST',
      '/v1/batch/apply',
      token: bridge.token,
      jsonBody: diffSpec,
    );
    expect(applyRes.status, HttpStatus.ok);
    expect(applyRes.body['appliedCount'], 1);

    final updated = container.read(todoListProvider).single;
    expect(updated.deadline, isNotNull);
    expect(updated.isCompleted, isTrue);
    expect(updated.context.progress, '已完成第1题');
    expect(updated.context.informationStatus, InformationStatus.confirmed);

    final backupDir = Directory(
      '${dir.path}${Platform.pathSeparator}zendiary_backups${Platform.pathSeparator}before_cli',
    );
    expect(backupDir.existsSync(), isTrue);
    expect(backupDir.listSync().whereType<File>(), isNotEmpty);

    final logs = container.read(changeLogProvider);
    expect(logs.first.source, ChangeSource.agentCli);
    final changeId = (applyRes.body['changeIds'] as List).single as String;

    final undoRes = await request(
      'POST',
      '/v1/action',
      token: bridge.token,
      jsonBody: {'action': 'undo', 'changeId': changeId},
    );
    expect(undoRes.status, HttpStatus.ok);
    expect(container.read(todoListProvider).single.deadline, isNull);
    expect(
      container
          .read(reminderRuleProvider)
          .where((r) => r.targetId == existing.id && r.status == 'active'),
      isEmpty,
    );
  });
}
