import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:zendiary/services/sync_models.dart';
import 'package:zendiary/services/sync_service.dart';

class MemoryServer {
  final records = <String, Map<String, dynamic>>{},
      operations = <String, Map<String, dynamic>>{};
  final history = <int, Map<String, dynamic>>{};
  int revision = 0;
  bool loseReply = false;
  Future<void> Function()? beforeReply;
  Future<Map<String, dynamic>> exchange(Map<String, dynamic> request) async {
    if ((request['cursor'] as int) > revision) {
      return {
        'resetRequired': true,
        'cursor': revision,
        'acks': [],
        'records': [],
      };
    }
    final acks = [];
    for (final raw in request['changes'] as List) {
      final op = jsonMap(raw), key = recordKey(op['box'], op['id']);
      if (operations.containsKey(op['opId'])) {
        acks.add(operations[op['opId']]);
        continue;
      }
      final current =
          records[key] ??
          {'box': op['box'], 'id': op['id'], 'revision': 0, 'data': null};
      final base = history[op['baseRevision']];
      final merged =
          syncEqual(op['data'], current['data']) ||
              current['revision'] == op['baseRevision']
          ? MergeResult(op['data'], [])
          : base == null
          ? MergeResult(op['data'], ['record'])
          : mergeSyncData(base['data'], op['data'], current['data']);
      Map<String, dynamic> result;
      if (merged.conflicts.isNotEmpty) {
        result = {
          'opId': op['opId'],
          'status': 'conflict',
          'record': current,
          'fields': merged.conflicts,
        };
      } else {
        var accepted = current;
        if (!syncEqual(current['data'], merged.data)) {
          accepted = {
            'box': op['box'],
            'id': op['id'],
            'revision': ++revision,
            'data': merged.data,
          };
          records[key] = jsonMap(accepted);
          history[revision] = jsonMap(accepted);
        }
        result = {'opId': op['opId'], 'status': 'ok', 'record': accepted};
      }
      operations[op['opId']] = jsonMap(result);
      acks.add(result);
    }
    final changed =
        records.values.where((r) => r['revision'] > request['cursor']).toList()
          ..sort(
            (a, b) => (a['revision'] as int).compareTo(b['revision'] as int),
          );
    final response = jsonMap({
      'protocol': 1,
      'cursor': revision,
      'acks': acks,
      'records': changed,
      'hasMore': false,
    });
    final hook = beforeReply;
    beforeReply = null;
    await hook?.call();
    if (loseReply) {
      loseReply = false;
      throw const SocketException('reply lost');
    }
    return response;
  }
}

class MemoryTransport implements SyncTransport {
  final MemoryServer server;
  MemoryTransport(this.server);
  @override
  Future<Map<String, dynamic>> exchange(Map<String, dynamic> payload) =>
      server.exchange(payload);
  @override
  void close() {}
}

void main() {
  late Directory directory;
  late MemoryServer server;
  final clients = <SyncService>[];
  final connection = SyncConnection(
    endpoint: 'https://example.invalid:18443',
    token: List.filled(64, 'a').join(),
    certificate: '-----BEGIN CERTIFICATE-----\ntest\n-----END CERTIFICATE-----',
  );
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('zen-sync-');
    Hive.init(directory.path);
    server = MemoryServer();
  });
  tearDown(() async {
    for (final client in clients) {
      await client.dispose();
    }
    clients.clear();
    SyncService.instance = null;
    await Hive.close();
    await directory.delete(recursive: true);
  });
  Future<SyncService> client(
    String name, {
    Future<void> Function()? backup,
  }) async {
    final boxes = <String, Box>{};
    for (final box in syncBoxes) {
      boxes[box] = await Hive.openBox('${name}_$box');
    }
    final state = await Hive.openBox('${name}_sync_state');
    final result = SyncService(
      boxes: boxes,
      stateBox: state,
      backup: backup,
      transportFactory: (_) => MemoryTransport(server),
    );
    clients.add(result);
    await result.connect(connection);
    return result;
  }

  Box todos(SyncService client) => client.boxes['todo_box_v2']!;
  Map<String, dynamic> task(String title) => {
    'id': 'task',
    'title': title,
    'isCompleted': false,
    'isArchived': false,
    'completedAt': null,
    'context': {'progress': '', 'nextStep': ''},
  };
  Future<void> seed(SyncService pc, SyncService phone) async {
    await todos(pc).put('task', task('original'));
    await pc.syncNow();
    await phone.syncNow();
  }

  test(
    'pairing requires encrypted transport and round trips without embedding credentials',
    () {
      expect(
        SyncConnection.fromCode(connection.code).toJson(),
        connection.toJson(),
      );
      expect(
        () => SyncConnection.fromJson({
          ...connection.toJson(),
          'endpoint': 'http://example.invalid',
        }),
        throwsFormatException,
      );
      expect(
        () => SyncConnection.fromCode('not a pairing code'),
        throwsFormatException,
      );
    },
  );
  test(
    'an empty phone receives every box without erasing the existing desktop data',
    () async {
      final pc = await client('pc'), phone = await client('phone');
      for (final box in syncBoxes) {
        await pc.boxes[box]!.put('record', {
          'id': 'record',
          'title': box,
          'isCompleted': true,
          'completedAt': '2026-11-14T21:00:00',
        });
      }
      await pc.syncNow();
      await phone.syncNow();
      for (final box in syncBoxes) {
        expect(phone.boxes[box]!.toMap(), pc.boxes[box]!.toMap());
      }
      expect(server.records.length, 4);
      expect(phone.status.error, isNull);
    },
  );
  test(
    'offline progress and title changes merge without losing either field',
    () async {
      final pc = await client('pc'), phone = await client('phone');
      await seed(pc, phone);
      await todos(pc).put('task', {
        ...task('renamed'),
        'context': {'progress': '', 'nextStep': ''},
      });
      final local = jsonMap(todos(phone).get('task'));
      local['context']['progress'] = 'phone progress';
      await todos(phone).put('task', local);
      await pc.syncNow();
      await phone.syncNow();
      await pc.syncNow();
      expect(todos(pc).get('task')['title'], 'renamed');
      expect(todos(pc).get('task')['context']['progress'], 'phone progress');
      expect(todos(phone).get('task'), todos(pc).get('task'));
    },
  );
  test(
    'same field conflicts keep both versions and a local choice propagates explicitly',
    () async {
      final pc = await client('pc'), phone = await client('phone');
      await seed(pc, phone);
      await todos(pc).put('task', task('pc version'));
      await pc.syncNow();
      await todos(phone).put('task', task('phone version'));
      await phone.syncNow();
      expect(phone.status.conflicts, 1);
      expect(todos(phone).get('task')['title'], 'phone version');
      expect(
        phone.conflicts.values.single['remote']['data']['title'],
        'pc version',
      );
      await phone.resolve(phone.conflicts.keys.single, useLocal: true);
      await phone.syncNow();
      await pc.syncNow();
      expect(todos(pc).get('task')['title'], 'phone version');
      expect(phone.status.conflicts, 0);
    },
  );
  test(
    'delete versus offline edit requires a choice and saves a backup before adopting deletion',
    () async {
      var backups = 0;
      final pc = await client('pc'),
          phone = await client(
            'phone',
            backup: () async {
              backups++;
            },
          );
      await seed(pc, phone);
      await todos(pc).delete('task');
      await pc.syncNow();
      await todos(phone).put('task', task('offline edit'));
      await phone.syncNow();
      expect(phone.status.conflicts, 1);
      expect(todos(phone).containsKey('task'), isTrue);
      final before = backups;
      await phone.resolve(phone.conflicts.keys.single, useLocal: false);
      expect(todos(phone).containsKey('task'), isFalse);
      expect(backups, greaterThan(before));
    },
  );
  test(
    'lost acknowledgement retries the durable operation without creating another revision',
    () async {
      final pc = await client('pc');
      await todos(pc).put('task', task('durable'));
      server.loseReply = true;
      await pc.syncNow();
      final head = server.revision;
      expect(pc.status.error, isNotNull);
      await pc.syncNow();
      expect(server.revision, head);
      expect(pc.status.error, isNull);
      expect((pc.stateBox.get('state') as Map)['pending'], isEmpty);
    },
  );
  test(
    'a local edit during the network request is not overwritten by its older acknowledgement',
    () async {
      final pc = await client('pc');
      await todos(pc).put('task', task('sent'));
      server.beforeReply = () async {
        await todos(pc).put('task', task('newer local edit'));
      };
      await pc.syncNow();
      expect(todos(pc).get('task')['title'], 'newer local edit');
      expect(server.records.values.single['data']['title'], 'newer local edit');
      expect(pc.status.conflicts, 0);
    },
  );
  test(
    'deferring incoming data during editing does not create a self conflict after another local edit',
    () async {
      final pc = await client('pc'), phone = await client('phone');
      await seed(pc, phone);
      phone.canApply = () => false;
      await todos(phone).put('task', task('first edit'));
      await phone.syncNow();
      expect(phone.status.deferred, isTrue);
      await todos(phone).put('task', task('second edit'));
      phone.canApply = () => true;
      await phone.syncNow();
      expect(phone.status.conflicts, 0);
      expect(server.records.values.single['data']['title'], 'second edit');
    },
  );
  test(
    'recovering an interrupted apply preserves a newer local value',
    () async {
      final pc = await client('pc');
      final key = recordKey('todo_box_v2', 'task');
      await todos(pc).put('task', task('newer local'));
      final state = jsonMap(pc.stateBox.get('state'));
      state['shadows'][key] = {
        'box': 'todo_box_v2',
        'id': 'task',
        'revision': 1,
        'data': task('incoming'),
      };
      await pc.stateBox.put('journal', {
        'before': {
          key: {'box': 'todo_box_v2', 'id': 'task', 'data': task('old')},
        },
        'after': {
          key: {'box': 'todo_box_v2', 'id': 'task', 'data': task('incoming')},
        },
        'state': state,
      });
      await pc.recover();
      expect(todos(pc).get('task')['title'], 'newer local');
      expect(pc.stateBox.containsKey('journal'), isFalse);
    },
  );
  test(
    'disconnect and clear this device leave the server and the other device intact',
    () async {
      final pc = await client('pc'), phone = await client('phone');
      await seed(pc, phone);
      await phone.disconnect();
      await todos(phone).clear();
      await phone.syncNow();
      await pc.syncNow();
      expect(todos(pc).get('task')['title'], 'original');
      expect(server.records.values.single['data']['title'], 'original');
      await phone.connect(connection);
      await phone.syncNow();
      expect(todos(phone).get('task')['title'], 'original');
    },
  );
  test(
    'restoring an older server pauses instead of clearing or silently reseeding records',
    () async {
      final pc = await client('pc');
      await todos(pc).put('task', task('keep local'));
      await pc.syncNow();
      server.revision = 0;
      server.records.clear();
      server.history.clear();
      await pc.syncNow();
      expect(pc.status.error, contains('较旧备份'));
      expect(todos(pc).get('task')['title'], 'keep local');
      expect(server.records, isEmpty);
    },
  );
  test(
    'completion and archive choices cannot produce a mixed completion timestamp',
    () {
      final base = task('base');
      final a = {...base, 'isCompleted': true, 'completedAt': 'first'};
      final b = {...base, 'isArchived': true};
      expect(mergeSyncData(base, a, b).conflicts, contains('completion'));
    },
  );
}
