import 'dart:convert';
import 'dart:io';

import '../models/todo_task.dart';
import 'zd_offline_engine.dart';
import 'zd_spec.dart';

class _LiveBridgeTarget {
  final int port;
  final String token;
  final int? pid;

  const _LiveBridgeTarget({
    required this.port,
    required this.token,
    this.pid,
  });
}

Future<int> runZdCli(
  List<String> rawArgs, {
  String? stdinContent,
  StringSink? out,
  StringSink? err,
}) async {
  final stdoutSink = out ?? stdout;
  final stderrSink = err ?? stderr;

  final parsed = _parseGlobalArgs(rawArgs);
  if (parsed.error != null) {
    stderrSink.writeln(jsonEncode({'ok': false, 'error': parsed.error}));
    return 64;
  }
  if (parsed.help || parsed.args.isEmpty) {
    stdoutSink.writeln(_usageText);
    return 0;
  }

  final command = parsed.args.first;
  final rest = parsed.args.sublist(1);
  final dataDir = _resolveDataDirectory(parsed.dataDir);
  final pretty = parsed.pretty;

  void printJson(Map<String, dynamic> payload) {
    final text = pretty
        ? const JsonEncoder.withIndent('  ').convert(payload)
        : jsonEncode(payload);
    stdoutSink.writeln(text);
  }

  try {
    final bridge = await _probeLiveBridge(dataDir);

    switch (command) {
      case 'status':
        printJson({
          'ok': true,
          'mode': bridge != null ? 'live_bridge' : 'offline',
          'dataDir': dataDir,
          if (bridge?.pid != null) 'pid': bridge!.pid,
        });
        return 0;

      case 'list':
        return await _handleList(
          rest: rest,
          dataDir: dataDir,
          bridge: bridge,
          printJson: printJson,
        );

      case 'get':
        return await _handleGet(
          rest: rest,
          dataDir: dataDir,
          bridge: bridge,
          printJson: printJson,
        );

      case 'diff':
        return await _handleDiff(
          rest: rest,
          dataDir: dataDir,
          bridge: bridge,
          stdinContent: stdinContent,
          printJson: printJson,
        );

      case 'apply':
        return await _handleApply(
          rest: rest,
          dataDir: dataDir,
          bridge: bridge,
          stdinContent: stdinContent,
          printJson: printJson,
        );

      case 'history':
        return await _handleHistory(
          rest: rest,
          dataDir: dataDir,
          bridge: bridge,
          printJson: printJson,
        );

      case 'undo':
        return await _handleUndo(
          rest: rest,
          dataDir: dataDir,
          bridge: bridge,
          printJson: printJson,
        );

      default:
        printJson({'ok': false, 'error': '未知命令：$command'});
        return 64;
    }
  } on FormatException catch (error) {
    printJson({'ok': false, 'error': error.message});
    return 1;
  } catch (error) {
    printJson({'ok': false, 'error': error.toString()});
    return 1;
  }
}

Future<int> _handleList({
  required List<String> rest,
  required String dataDir,
  required _LiveBridgeTarget? bridge,
  required void Function(Map<String, dynamic>) printJson,
}) async {
  String? type;
  String? status;
  String? course;
  String? query;
  var includeArchived = false;
  var limit = 50;

  for (var i = 0; i < rest.length; i++) {
    final arg = rest[i];
    if (arg == '--include-archived') {
      includeArchived = true;
    } else if (arg == '--type') {
      type = _nextValue(rest, ++i, '--type');
    } else if (arg.startsWith('--type=')) {
      type = arg.substring('--type='.length);
    } else if (arg == '--status') {
      status = _nextValue(rest, ++i, '--status');
    } else if (arg.startsWith('--status=')) {
      status = arg.substring('--status='.length);
    } else if (arg == '--course') {
      course = _nextValue(rest, ++i, '--course');
    } else if (arg.startsWith('--course=')) {
      course = arg.substring('--course='.length);
    } else if (arg == '--query') {
      query = _nextValue(rest, ++i, '--query');
    } else if (arg.startsWith('--query=')) {
      query = arg.substring('--query='.length);
    } else if (arg == '--limit') {
      limit = int.tryParse(_nextValue(rest, ++i, '--limit')) ?? 50;
    } else if (arg.startsWith('--limit=')) {
      limit = int.tryParse(arg.substring('--limit='.length)) ?? 50;
    } else {
      throw FormatException('list 不支持的参数：$arg');
    }
  }

  if (bridge != null) {
    if (type == 'reminder') {
      final res = await _postBridge(bridge, '/v1/action', {
        'action': 'list_reminders',
        'args': {
          'status': ?status,
          if (includeArchived) 'includeArchived': true,
          'limit': limit.clamp(1, 100),
        },
      });
      printJson(res);
      return res['ok'] == true ? 0 : 1;
    }
    final courseFilter = course?.trim().toUpperCase();
    final res = await _postBridge(bridge, '/v1/action', {
      'action': 'list_items',
      'args': {
        'type': ?type,
        'status': ?status,
        'query': ?query,
        if (includeArchived) 'includeArchived': true,
        'limit': courseFilter != null && courseFilter.isNotEmpty
            ? 100
            : limit.clamp(1, 100),
      },
    });
    if (res['ok'] == true &&
        courseFilter != null &&
        courseFilter.isNotEmpty &&
        res['data'] is Map) {
      final data = Map<String, dynamic>.from(res['data'] as Map);
      final rawItems = (data['items'] as List? ?? []).whereType<Map>().toList();
      final filtered = rawItems.where((row) {
        if (row['type'] != 'todo') return false;
        final todo = TodoTask.fromJson(row);
        return todo.courseCode.toUpperCase() == courseFilter ||
            todo.category.toUpperCase() == courseFilter;
      }).take(limit).toList();
      data['items'] = filtered;
      data['total'] = filtered.length;
      res['data'] = data;
    }
    printJson(res);
    return res['ok'] == true ? 0 : 1;
  }

  final engine = ZdOfflineEngine(dataDir);
  await engine.open();
  try {
    final res = engine.listItems(
      type: type,
      status: status,
      course: course,
      query: query,
      includeArchived: includeArchived,
      limit: limit.clamp(1, 500),
    );
    printJson(res);
    return res['ok'] == true ? 0 : 1;
  } finally {
    await engine.close();
  }
}

Future<int> _handleGet({
  required List<String> rest,
  required String dataDir,
  required _LiveBridgeTarget? bridge,
  required void Function(Map<String, dynamic>) printJson,
}) async {
  if (rest.length != 2) {
    throw const FormatException('用法：zd get <todo|event|note|reminder> <id>');
  }
  final type = rest[0];
  final id = rest[1];
  if (bridge != null) {
    if (type == 'reminder') {
      final res = await _postBridge(bridge, '/v1/action', {
        'action': 'list_reminders',
        'args': {'includeArchived': true, 'limit': 100},
      });
      if (res['ok'] != true) {
        printJson(res);
        return 1;
      }
      final items = ((res['data'] as Map?)?['items'] as List? ?? [])
          .whereType<Map>()
          .toList();
      final match = items.where((r) => r['id'] == id).firstOrNull;
      if (match == null) {
        printJson({'ok': false, 'error': '找不到 reminder：$id'});
        return 1;
      }
      printJson({'ok': true, 'data': match});
      return 0;
    }
    final res = await _postBridge(bridge, '/v1/action', {
      'action': 'get_item',
      'args': {'type': type, 'id': id},
    });
    printJson(res);
    return res['ok'] == true ? 0 : 1;
  }

  final engine = ZdOfflineEngine(dataDir);
  await engine.open();
  try {
    final res = engine.getItem(type, id);
    printJson(res);
    return res['ok'] == true ? 0 : 1;
  } finally {
    await engine.close();
  }
}

Future<int> _handleDiff({
  required List<String> rest,
  required String dataDir,
  required _LiveBridgeTarget? bridge,
  required String? stdinContent,
  required void Function(Map<String, dynamic>) printJson,
}) async {
  if (rest.length != 1) {
    throw const FormatException('用法：zd diff <spec.json | ->');
  }
  final spec = await _readSpec(rest[0], stdinContent: stdinContent);
  if (bridge != null) {
    final res = await _postBridge(bridge, '/v1/batch/diff', spec.toJson());
    printJson(res);
    return res['ok'] == true ? 0 : 1;
  }
  final engine = ZdOfflineEngine(dataDir);
  await engine.open();
  try {
    final res = engine.diff(spec);
    printJson(res);
    return res['ok'] == true ? 0 : 1;
  } finally {
    await engine.close();
  }
}

Future<int> _handleApply({
  required List<String> rest,
  required String dataDir,
  required _LiveBridgeTarget? bridge,
  required String? stdinContent,
  required void Function(Map<String, dynamic>) printJson,
}) async {
  String? sourceArg;
  var yes = false;
  var noBackup = false;
  for (final arg in rest) {
    if (arg == '--yes' || arg == '-y') {
      yes = true;
    } else if (arg == '--no-backup') {
      noBackup = true;
    } else if (arg.startsWith('-') && arg != '-') {
      throw FormatException('apply 不支持的参数：$arg');
    } else if (sourceArg == null) {
      sourceArg = arg;
    } else {
      throw const FormatException('用法：zd apply <spec.json | -> [--yes] [--no-backup]');
    }
  }
  if (sourceArg == null) {
    throw const FormatException('用法：zd apply <spec.json | -> [--yes] [--no-backup]');
  }

  final spec = await _readSpec(sourceArg, stdinContent: stdinContent);

  if (!yes) {
    late final Map<String, dynamic> preview;
    if (bridge != null) {
      preview = await _postBridge(bridge, '/v1/batch/diff', spec.toJson());
    } else {
      final engine = ZdOfflineEngine(dataDir);
      await engine.open();
      try {
        preview = engine.diff(spec);
      } finally {
        await engine.close();
      }
    }
    printJson({
      'ok': false,
      'requiresConfirmation': true,
      'error': '写入前必须先预览差异并确认，请查看 preview 后加 --yes 执行。',
      'preview': preview,
    });
    return 2;
  }

  if (bridge != null) {
    final res = await _postBridge(bridge, '/v1/batch/apply', {
      ...spec.toJson(),
      'backup': !noBackup,
    });
    printJson(res);
    return res['ok'] == true ? 0 : 1;
  }

  final engine = ZdOfflineEngine(dataDir);
  await engine.open();
  try {
    final res = await engine.apply(spec, backup: !noBackup);
    printJson(res);
    return res['ok'] == true ? 0 : 1;
  } finally {
    await engine.close();
  }
}

Future<int> _handleHistory({
  required List<String> rest,
  required String dataDir,
  required _LiveBridgeTarget? bridge,
  required void Function(Map<String, dynamic>) printJson,
}) async {
  String? source;
  var limit = 20;
  for (var i = 0; i < rest.length; i++) {
    final arg = rest[i];
    if (arg == '--source') {
      source = _nextValue(rest, ++i, '--source');
    } else if (arg.startsWith('--source=')) {
      source = arg.substring('--source='.length);
    } else if (arg == '--limit') {
      limit = int.tryParse(_nextValue(rest, ++i, '--limit')) ?? 20;
    } else if (arg.startsWith('--limit=')) {
      limit = int.tryParse(arg.substring('--limit='.length)) ?? 20;
    } else {
      throw FormatException('history 不支持的参数：$arg');
    }
  }

  if (bridge != null) {
    final res = await _postBridge(bridge, '/v1/action', {
      'action': 'list_changes',
      'args': {
        'source': ?source,
        'limit': limit.clamp(1, 100),
      },
    });
    printJson(res);
    return res['ok'] == true ? 0 : 1;
  }

  final engine = ZdOfflineEngine(dataDir);
  await engine.open();
  try {
    final res = engine.history(source: source, limit: limit.clamp(1, 200));
    printJson(res);
    return 0;
  } finally {
    await engine.close();
  }
}

Future<int> _handleUndo({
  required List<String> rest,
  required String dataDir,
  required _LiveBridgeTarget? bridge,
  required void Function(Map<String, dynamic>) printJson,
}) async {
  if (rest.length != 1) {
    throw const FormatException('用法：zd undo <changeId>');
  }
  final changeId = rest[0].trim();
  if (changeId.isEmpty) {
    throw const FormatException('changeId 不能为空');
  }

  if (bridge != null) {
    final res = await _postBridge(bridge, '/v1/action', {
      'action': 'undo',
      'changeId': changeId,
    });
    printJson(res);
    return res['ok'] == true ? 0 : 1;
  }

  final engine = ZdOfflineEngine(dataDir);
  await engine.open();
  try {
    final res = await engine.undo(changeId);
    printJson(res);
    return res['ok'] == true ? 0 : 1;
  } finally {
    await engine.close();
  }
}

Future<ZdBatchSpec> _readSpec(
  String pathOrDash, {
  String? stdinContent,
}) async {
  final String raw;
  if (pathOrDash == '-') {
    raw = stdinContent ?? await stdin.transform(utf8.decoder).join();
  } else {
    final file = File(pathOrDash);
    if (!await file.exists()) {
      throw FormatException('找不到规格文件：$pathOrDash');
    }
    raw = await file.readAsString(encoding: utf8);
  }
  return ZdBatchSpec.parseJsonString(raw);
}

Future<_LiveBridgeTarget?> _probeLiveBridge(String dataDir) async {
  final file = File('$dataDir${Platform.pathSeparator}.zendiary_bridge.json');
  if (!await file.exists()) return null;
  try {
    final decoded = jsonDecode(await file.readAsString(encoding: utf8));
    if (decoded is! Map) return null;
    final port = decoded['port'];
    final token = decoded['token']?.toString() ?? '';
    final targetPid = decoded['pid'] is int ? decoded['pid'] as int : null;
    if (port is! int || port <= 0 || token.isEmpty) return null;

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await client
          .get(InternetAddress.loopbackIPv4.address, port, '/v1/health')
          .timeout(const Duration(seconds: 2));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final res = await req.close().timeout(const Duration(seconds: 2));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) return null;
      final health = jsonDecode(body);
      if (health is Map && health['ok'] == true) {
        return _LiveBridgeTarget(port: port, token: token, pid: targetPid);
      }
      return null;
    } finally {
      client.close(force: true);
    }
  } catch (_) {
    return null;
  }
}

Future<Map<String, dynamic>> _postBridge(
  _LiveBridgeTarget bridge,
  String path,
  Map<String, dynamic> body,
) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final req = await client
        .post(InternetAddress.loopbackIPv4.address, bridge.port, path)
        .timeout(const Duration(seconds: 15));
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${bridge.token}');
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
    final res = await req.close().timeout(const Duration(seconds: 30));
    final raw = await res.transform(utf8.decoder).join();
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    }
    return {'ok': false, 'error': '本地桥接响应格式错误'};
  } finally {
    client.close(force: true);
  }
}

String _resolveDataDirectory(String? explicit) {
  if (explicit != null && explicit.trim().isNotEmpty) {
    return Directory(explicit.trim()).absolute.path;
  }
  final env = Platform.environment['ZENDIARY_DATA_DIR']?.trim();
  if (env != null && env.isNotEmpty) {
    return Directory(env).absolute.path;
  }
  if (Platform.isWindows) {
    final appData = Platform.environment['APPDATA'];
    if (appData != null && appData.isNotEmpty) {
      final prefsFile = File(
        '$appData${Platform.pathSeparator}com.example${Platform.pathSeparator}zendiary${Platform.pathSeparator}shared_preferences.json',
      );
      if (prefsFile.existsSync()) {
        try {
          final decoded = jsonDecode(prefsFile.readAsStringSync(encoding: utf8));
          if (decoded is Map) {
            final configured =
                decoded['flutter.zendiary_data_directory']?.toString().trim();
            if (configured != null && configured.isNotEmpty) {
              return Directory(configured).absolute.path;
            }
          }
        } catch (_) {}
      }
    }
    final profile = Platform.environment['USERPROFILE'];
    if (profile != null && profile.isNotEmpty) {
      return Directory('$profile${Platform.pathSeparator}Documents').path;
    }
  }
  final home = Platform.environment['HOME'];
  if (home != null && home.isNotEmpty) {
    return Directory('$home${Platform.pathSeparator}Documents').path;
  }
  return Directory.current.path;
}

String _nextValue(List<String> args, int index, String flag) {
  if (index >= args.length) {
    throw FormatException('$flag 需要参数值');
  }
  return args[index];
}

class _ParsedGlobal {
  final String? dataDir;
  final bool pretty;
  final bool help;
  final List<String> args;
  final String? error;

  const _ParsedGlobal({
    this.dataDir,
    this.pretty = false,
    this.help = false,
    this.args = const [],
    this.error,
  });
}

_ParsedGlobal _parseGlobalArgs(List<String> rawArgs) {
  String? dataDir;
  var pretty = false;
  var help = false;
  final remaining = <String>[];

  for (var i = 0; i < rawArgs.length; i++) {
    final arg = rawArgs[i];
    if (arg == '--pretty') {
      pretty = true;
    } else if (arg == '--help' || arg == '-h') {
      help = true;
    } else if (arg == '--data-dir') {
      if (i + 1 >= rawArgs.length || rawArgs[i + 1].trim().isEmpty) {
        return const _ParsedGlobal(error: '--data-dir 必须指定路径');
      }
      dataDir = rawArgs[++i].trim();
    } else if (arg.startsWith('--data-dir=')) {
      final candidate = arg.substring('--data-dir='.length).trim();
      if (candidate.isEmpty) {
        return const _ParsedGlobal(error: '--data-dir= 必须指定路径');
      }
      dataDir = candidate;
    } else {
      remaining.add(arg);
    }
  }

  return _ParsedGlobal(
    dataDir: dataDir,
    pretty: pretty,
    help: help,
    args: remaining,
  );
}

const _usageText = '''ZenDiary CLI (zd)

用法:
  dart run bin/zd.dart [--data-dir <path>] [--pretty] <command> [args]

命令:
  status                                    查看连接模式 (live_bridge / offline)
  list [--type todo|event|note|reminder]    列出条目
       [--status active|completed|upcoming|overdue|archived]
       [--course <CODE>] [--query <TEXT>] [--include-archived] [--limit N]
  get <todo|event|note|reminder> <id>       获取单条完整详情
  diff <spec.json | ->                      干跑校验并预览差异 (不写入)
  apply <spec.json | -> [--yes] [--no-backup]  预览并通过后写入 (--yes 必需)
  history [--source all|manual|app_ai|agent_cli|sync] [--limit N]
  undo <changeId>                           撤销指定改动''';
