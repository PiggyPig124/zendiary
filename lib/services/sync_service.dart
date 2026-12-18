import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:uuid/uuid.dart';
import 'sync_models.dart';

abstract class SyncTransport {
  Future<Map<String, dynamic>> exchange(Map<String, dynamic> payload);
  void close();
}

class HttpsSyncTransport implements SyncTransport {
  final SyncConnection connection;
  late final http.Client client;
  HttpsSyncTransport(this.connection) {
    final context = SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificatesBytes(utf8.encode(connection.certificate));
    client = IOClient(
      HttpClient(context: context)
        ..connectionTimeout = const Duration(seconds: 12),
    );
  }
  @override
  Future<Map<String, dynamic>> exchange(Map<String, dynamic> payload) async {
    final response = await client
        .post(
          Uri.parse(
            '${connection.endpoint.replaceFirst(RegExp(r'/$'), '')}/v1/sync',
          ),
          headers: {
            'Authorization': 'Bearer ${connection.token}',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 25));
    if (response.statusCode == 401) throw StateError('连接码已失效，请重新配对');
    if (response.statusCode != 200) {
      throw StateError('服务器暂时无法同步（${response.statusCode}），本机改动已保留');
    }
    return jsonMap(jsonDecode(utf8.decode(response.bodyBytes)));
  }

  @override
  void close() => client.close();
}

class SyncStatus {
  final bool connected;
  final bool running;
  final bool deferred;
  final DateTime? lastSuccess;
  final String? error;
  final int conflicts;
  final int pendingUploads;
  const SyncStatus({
    this.connected = false,
    this.running = false,
    this.deferred = false,
    this.lastSuccess,
    this.error,
    this.conflicts = 0,
    this.pendingUploads = 0,
  });

  bool get inSync =>
      connected &&
      !running &&
      !deferred &&
      error == null &&
      conflicts == 0 &&
      pendingUploads == 0 &&
      lastSuccess != null;
}

class SyncService {
  static SyncService? instance;
  static int settingsOverlays = 0;
  final Map<String, Box> boxes;
  final Box stateBox;
  final Future<void> Function()? backup;
  SyncTransport Function(SyncConnection) transportFactory;
  final Future<void> Function(List<Map<String, dynamic>> appliedRecords)?
  onRecordsApplied;
  void Function()? onApplied;
  bool Function()? canApply;
  Map<String, dynamic> _state;
  SyncTransport? _transport;
  SyncConnection? _connection;
  Future<void>? _flight;
  Timer? _timer, _debounce;
  final List<StreamSubscription> _subscriptions = [];
  final _events = StreamController<SyncStatus>.broadcast(sync: true);
  SyncStatus status = const SyncStatus();
  int _generation = 0;
  bool _applying = false;
  bool _started = false;

  SyncService({
    required this.boxes,
    required this.stateBox,
    this.backup,
    this.onRecordsApplied,
    SyncTransport Function(SyncConnection)? transportFactory,
  }) : transportFactory = transportFactory ?? HttpsSyncTransport.new,
       _state = stateBox.get('state') is Map
           ? jsonMap(stateBox.get('state'))
           : _empty() {
    if (_state['device'] is! String ||
        _state['cursor'] is! int ||
        _state['shadows'] is! Map ||
        _state['pending'] is! Map ||
        _state['conflicts'] is! Map) {
      _state = _empty();
    }
    String? error;
    if (stateBox.get('connection') is Map) {
      try {
        _connection = SyncConnection.fromJson(
          Map.from(stateBox.get('connection') as Map),
        );
        _transport = this.transportFactory(_connection!);
      } catch (_) {
        _connection = null;
        error = '同步配置无法读取，请重新粘贴连接码。本机数据已保留。';
      }
    }
    _emit(error: error);
  }

  static Map<String, dynamic> _empty() => {
    'device': const Uuid().v4(),
    'cursor': 0,
    'shadows': <String, dynamic>{},
    'pending': <String, dynamic>{},
    'conflicts': <String, dynamic>{},
  };
  SyncConnection? get connection => _connection;
  Stream<SyncStatus> get events => _events.stream;
  Map<String, dynamic> get conflicts => jsonMap(_state['conflicts']);

  int _countPendingUploads() {
    if (_connection == null) return 0;
    final pending = _state['pending'] as Map;
    final shadows = _state['shadows'] as Map;
    final conflicts = _state['conflicts'] as Map;
    final snapshot = _snapshot();
    final keys = <String>{
      for (final key in pending.keys) key.toString(),
    };
    for (final key in {...snapshot.keys, ...shadows.keys}) {
      final stringKey = key.toString();
      if (conflicts.containsKey(stringKey) || keys.contains(stringKey)) {
        continue;
      }
      final base = shadows[stringKey] as Map?;
      final local = _data(stringKey, snapshot);
      if (!syncEqual(local, base?['data'])) {
        keys.add(stringKey);
      }
    }
    return keys.length;
  }

  void _emit({bool running = false, bool deferred = false, String? error}) {
    status = SyncStatus(
      connected: _connection != null,
      running: running,
      deferred: deferred,
      error: error,
      lastSuccess: DateTime.tryParse(_state['lastSuccess']?.toString() ?? ''),
      conflicts: (_state['conflicts'] as Map).length,
      pendingUploads: _countPendingUploads(),
    );
    if (!_events.isClosed) _events.add(status);
  }

  void start() {
    if (_started) return;
    _started = true;
    for (final box in boxes.values) {
      _subscriptions.add(
        box.watch().listen((_) {
          if (!_applying) {
            _emit();
            requestSync();
          }
        }),
      );
    }
    _timer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(syncNow()),
    );
    requestSync();
  }

  void requestSync() {
    if (_connection == null || !_started) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () => unawaited(syncNow()));
  }

  Future<void> connect(SyncConnection connection) async {
    await _flight;
    final transport = transportFactory(connection);
    try {
      final check = await transport.exchange({
        'device': _state['device'],
        'cursor': 0,
        'changes': [],
      });
      if (check['protocol'] != 1 || check['resetRequired'] == true) {
        throw StateError('服务器协议不匹配');
      }
    } catch (_) {
      transport.close();
      rethrow;
    }
    _generation++;
    _transport?.close();
    _transport = transport;
    _connection = connection;
    _state = _empty();
    await stateBox.put('connection', connection.toJson());
    await stateBox.put('state', _state);
    await stateBox.flush();
    _emit();
    requestSync();
  }

  Future<void> disconnect() async {
    _generation++;
    _connection = null;
    _debounce?.cancel();
    _transport?.close();
    _transport = null;
    await _flight;
    _state = _empty();
    await stateBox.delete('connection');
    await stateBox.put('state', _state);
    await stateBox.flush();
    _emit();
  }

  Future<void> dispose() async {
    _started = false;
    _timer?.cancel();
    _debounce?.cancel();
    await disconnectTransport();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _events.close();
  }

  Future<void> disconnectTransport() async {
    _generation++;
    _transport?.close();
    await _flight;
  }

  Map<String, dynamic> _snapshot() => {
    for (final box in boxes.entries)
      for (final entry in box.value.toMap().entries)
        recordKey(box.key, entry.key.toString()): {
          'box': box.key,
          'id': entry.key.toString(),
          'data': entry.value == null ? null : jsonMap(entry.value),
        },
  };
  dynamic _data(String key, Map<String, dynamic> snapshot) =>
      (snapshot[key] as Map?)?['data'];
  Future<void> syncNow() {
    if (_connection == null || _transport == null) return Future.value();
    return _flight ??= _run().whenComplete(() => _flight = null);
  }

  Future<void> _run() async {
    final generation = _generation;
    _emit(running: true);
    try {
      await recover();
      for (var pass = 0; pass < 8; pass++) {
        if (generation != _generation || _transport == null) return;
        final snapshot = _snapshot();
        final pending = _state['pending'] as Map;
        final shadows = _state['shadows'] as Map;
        final conflicts = _state['conflicts'] as Map;
        for (final key in {...snapshot.keys, ...shadows.keys}) {
          if (conflicts.containsKey(key) || pending.containsKey(key)) continue;
          final base = shadows[key] as Map?;
          final local = _data(key.toString(), snapshot);
          if (syncEqual(local, base?['data'])) continue;
          final identity = snapshot[key] ?? base;
          pending[key] = {
            'opId': const Uuid().v4(),
            'box': identity['box'],
            'id': identity['id'],
            'baseRevision': base?['revision'] ?? 0,
            'data': local,
          };
        }
        await stateBox.put('state', _state);
        await stateBox.flush();
        final batch = <Map<String, dynamic>>[];
        var size = 0;
        for (final op in pending.values.take(40)) {
          final dataSize = utf8.encode(jsonEncode(op)).length;
          if (dataSize > 2 * 1024 * 1024) {
            throw StateError('有一条记录超过同步大小限制；本机内容已保留');
          }
          if (size + dataSize > 4 * 1024 * 1024) break;
          batch.add(jsonMap(op));
          size += dataSize;
        }
        final response = await _transport!.exchange({
          'device': _state['device'],
          'cursor': _state['cursor'],
          'changes': batch,
        });
        if (generation != _generation) return;
        if (response['resetRequired'] == true) {
          throw StateError('服务器恢复了较旧备份，已停止覆盖；请重新连接并核对差异');
        }
        if (response['protocol'] != 1 ||
            response['cursor'] is! int ||
            response['records'] is! List ||
            response['acks'] is! List) {
          throw const FormatException('同步响应格式不正确');
        }
        if (canApply?.call() == false) {
          _emit(deferred: true);
          return;
        }
        var prepared = _prepare(response, batch);
        if ((prepared['after'] as Map).isNotEmpty) {
          await backup?.call();
          if (canApply?.call() == false || generation != _generation) {
            _emit(deferred: true);
            return;
          }
          prepared = _prepare(
            response,
            batch,
          ); // Re-read edits made during backup.
        }
        if (!await _commit(prepared)) {
          _emit(deferred: true);
          return;
        }
        if (response['hasMore'] != true && (_state['pending'] as Map).isEmpty) {
          // A merge or an edit during the request may still need uploading.
          final latest = _snapshot();
          final dirty = {...latest.keys, ...(_state['shadows'] as Map).keys}
              .any(
                (key) =>
                    !(_state['conflicts'] as Map).containsKey(key) &&
                    !syncEqual(
                      _data(key.toString(), latest),
                      ((_state['shadows'] as Map)[key] as Map?)?['data'],
                    ),
              );
          if (!dirty) break;
        }
      }
      _emit();
    } on HandshakeException {
      _emit(error: '连接证书不匹配或已过期，请核对连接码');
    } on SocketException {
      _emit(error: '暂时离线，本机改动已保留');
    } on TimeoutException {
      _emit(error: '连接超时，本机改动已保留');
    } catch (error) {
      _emit(
        error: error is StateError
            ? error.message.toString()
            : '暂时无法同步，本机改动已保留',
      );
    }
  }

  Map<String, dynamic> _checkedRecord(dynamic value) {
    final record = jsonMap(value);
    if (!syncBoxes.contains(record['box']) ||
        !boxes.containsKey(record['box']) ||
        record['id'] is! String ||
        record['revision'] is! int ||
        record['revision'] < 0 ||
        (record['data'] != null &&
            (record['data'] is! Map ||
                (record['data'] as Map)['id'] != record['id']))) {
      throw const FormatException('服务器记录格式不正确');
    }
    return record;
  }

  Map<String, dynamic> _prepare(
    Map<String, dynamic> response,
    List<Map<String, dynamic>> batch,
  ) {
    final next = jsonMap(_state),
        before = <String, dynamic>{},
        after = <String, dynamic>{};
    final records = <String, Map<String, dynamic>>{},
        acknowledged = <String, Map<String, dynamic>>{},
        failed = <String, List>{};
    final live = _snapshot();
    for (final ackValue in response['acks'] as List) {
      final ack = jsonMap(ackValue);
      final op = batch.where((op) => op['opId'] == ack['opId']).firstOrNull;
      if (op == null) throw const FormatException('未知同步回执');
      final record = _checkedRecord(ack['record']);
      final key = recordKey(record['box'], record['id']);
      if (op['box'] != record['box'] || op['id'] != record['id']) {
        throw const FormatException('同步回执不匹配');
      }
      records[key] = record;
      (next['pending'] as Map).remove(key);
      if (ack['status'] == 'ok') {
        acknowledged[key] = op;
      } else if (ack['status'] == 'conflict') {
        failed[key] = ack['fields'] as List? ?? ['record'];
      } else {
        throw const FormatException('未知同步状态');
      }
    }
    for (final value in response['records'] as List) {
      final record = _checkedRecord(value),
          key = recordKey(record['box'], record['id']);
      if (records[key] == null ||
          record['revision'] >= records[key]!['revision']) {
        records[key] = record;
      }
    }
    for (final entry in records.entries) {
      final key = entry.key, remote = entry.value;
      final local = _data(key, live);
      final shadow = (next['shadows'] as Map)[key] as Map?;
      if (shadow != null && shadow['revision'] > remote['revision']) continue;
      final existingConflict = (next['conflicts'] as Map).containsKey(key);
      final base = acknowledged[key] != null
          ? acknowledged[key]!['data']
          : shadow?['data'];
      final merged =
          shadow == null &&
              acknowledged[key] == null &&
              local != null &&
              !syncEqual(local, remote['data'])
          ? MergeResult(local, ['record'])
          : mergeSyncData(base, local, remote['data']);
      if (failed.containsKey(key) ||
          existingConflict ||
          merged.conflicts.isNotEmpty) {
        (next['conflicts'] as Map)[key] = {
          'local': local,
          'remote': remote,
          'fields': failed[key] ?? merged.conflicts,
        };
      } else if (!syncEqual(local, merged.data)) {
        before[key] = {'box': remote['box'], 'id': remote['id'], 'data': local};
        after[key] = {
          'box': remote['box'],
          'id': remote['id'],
          'data': merged.data,
        };
      }
      (next['shadows'] as Map)[key] = remote;
    }
    next['cursor'] = response['cursor'];
    next['lastSuccess'] = DateTime.now().toUtc().toIso8601String();
    return {'before': before, 'after': after, 'state': next};
  }

  Future<bool> _commit(Map<String, dynamic> journal) async {
    if ((journal['after'] as Map).isEmpty) {
      _state = jsonMap(journal['state']);
      await stateBox.put('state', _state);
      await stateBox.flush();
      return true;
    }
    await stateBox.put('journal', journal);
    await stateBox.flush();
    final live = _snapshot();
    if ((journal['before'] as Map).entries.any(
      (e) => !syncEqual(_data(e.key, live), (e.value as Map)['data']),
    )) {
      await stateBox.put('journal', {'aborted': true});
      await stateBox.flush();
      await stateBox.delete('journal');
      return false;
    }
    await recover();
    return true;
  }

  Future<void> recover() async {
    final raw = stateBox.get('journal');
    if (raw is! Map) return;
    final journal = jsonMap(raw);
    if (journal['aborted'] == true) {
      await stateBox.delete('journal');
      return;
    }
    _applying = true;
    try {
      final writes = <Future>[];
      final applied = <Map<String, dynamic>>[];
      for (final entry in (journal['after'] as Map).entries) {
        final record = jsonMap(entry.value), box = boxes[record['box']]!;
        final current = box.get(record['id']);
        final old = (journal['before'] as Map)[entry.key]['data'];
        // A later local edit is never replayed over during crash recovery.
        if (!syncEqual(current, old) && !syncEqual(current, record['data'])) {
          continue;
        }
        if (!syncEqual(old, record['data'])) {
          applied.add({
            'box': record['box'],
            'id': record['id'],
            'before': old,
            'after': record['data'],
          });
        }
        writes.add(
          record['data'] == null
              ? box.delete(record['id'])
              : box.put(record['id'], record['data']),
        );
      }
      onApplied
          ?.call(); // Publish new in-memory boxes before yielding to other edits.
      await Future.wait(writes);
      for (final box in boxes.values) {
        await box.flush();
      }
      _state = jsonMap(journal['state']);
      await stateBox.put('state', _state);
      await stateBox.flush();
      await stateBox.delete('journal');
      await stateBox.flush();
      if (applied.isNotEmpty && onRecordsApplied != null) {
        try {
          await onRecordsApplied!(applied);
        } catch (error, stack) {
          developer.log(
            'Unable to record applied sync changes',
            name: 'SyncService',
            error: error,
            stackTrace: stack,
          );
        }
      }
    } finally {
      _applying = false;
    }
  }

  Future<void> resolve(String key, {required bool useLocal}) async {
    await _flight;
    final conflict = (_state['conflicts'] as Map)[key] as Map?;
    if (conflict == null) return;
    final remote = _checkedRecord(conflict['remote']);
    final next = jsonMap(_state);
    (next['conflicts'] as Map).remove(key);
    (next['pending'] as Map).remove(key);
    (next['shadows'] as Map)[key] = remote;
    final current = _data(key, _snapshot());
    if (!useLocal && !syncEqual(current, remote['data'])) {
      await backup?.call();
      await _commit({
        'before': {
          key: {
            'box': remote['box'],
            'id': remote['id'],
            'data': _data(key, _snapshot()),
          },
        },
        'after': {key: remote},
        'state': next,
      });
    } else {
      _state = next;
      await stateBox.put('state', _state);
      await stateBox.flush();
    }
    _emit();
    requestSync();
  }
}
