import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../models/change_record.dart';
import 'workspace_action_service.dart';

class LocalBridgeService {
  static LocalBridgeService? instance;
  static const String discoveryFileName = '.zendiary_bridge.json';

  final String dataDirectoryPath;
  final WorkspaceActionService actions;
  final Future<void> Function()? backup;

  HttpServer? _server;
  String? _token;
  DateTime? _startedAt;

  LocalBridgeService({
    required this.dataDirectoryPath,
    required this.actions,
    this.backup,
  });

  bool get isRunning => _server != null;
  int? get port => _server?.port;
  String? get token => _token;

  File get discoveryFile => File(
    '$dataDirectoryPath${Platform.pathSeparator}$discoveryFileName',
  );

  Future<void> start() async {
    if (_server != null) return;
    final dir = Directory(dataDirectoryPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _token = _generateToken();
    _startedAt = DateTime.now().toUtc();
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handleRequest);
    await _writeDiscoveryFile();
  }

  Future<void> stop() async {
    final server = _server;
    final token = _token;
    _server = null;
    _token = null;
    _startedAt = null;
    if (server != null) {
      await server.close(force: true);
    }
    await _removeDiscoveryFileIfOwned(token);
  }

  Future<void> _writeDiscoveryFile() async {
    final payload = {
      'version': 1,
      'pid': pid,
      'port': _server!.port,
      'token': _token,
      'dataDir': dataDirectoryPath,
      'startedAt': _startedAt!.toIso8601String(),
    };
    await discoveryFile.writeAsString(
      jsonEncode(payload),
      encoding: utf8,
      flush: true,
    );
  }

  Future<void> _removeDiscoveryFileIfOwned(String? token) async {
    try {
      if (!await discoveryFile.exists()) return;
      if (token != null) {
        final raw = await discoveryFile.readAsString(encoding: utf8);
        final decoded = jsonDecode(raw);
        if (decoded is Map && decoded['token']?.toString() != token) {
          return;
        }
      }
      await discoveryFile.delete();
    } catch (_) {
      // Best-effort cleanup during shutdown.
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      final remote = request.connectionInfo?.remoteAddress;
      if (remote == null || !remote.isLoopback) {
        await _sendJson(request.response, HttpStatus.forbidden, {
          'ok': false,
          'error': '仅允许本机回环访问',
        });
        return;
      }

      final expected = _token;
      final authHeader = request.headers.value(HttpHeaders.authorizationHeader);
      if (expected == null ||
          authHeader == null ||
          !authHeader.startsWith('Bearer ') ||
          !_constantTimeEquals(authHeader.substring(7), expected)) {
        await _sendJson(request.response, HttpStatus.unauthorized, {
          'ok': false,
          'error': '缺少或无效的本机桥接凭据',
        });
        return;
      }

      final path = request.uri.path;
      if (request.method == 'GET' && path == '/v1/health') {
        await _sendJson(request.response, HttpStatus.ok, {
          'ok': true,
          'pid': pid,
          'port': _server?.port,
          'dataDir': dataDirectoryPath,
          'startedAt': _startedAt?.toIso8601String(),
        });
        return;
      }

      if (request.method == 'POST' && path == '/v1/action') {
        final body = await _readJsonBody(request);
        final action = body['action']?.toString().trim() ?? '';
        if (action.isEmpty) {
          await _sendJson(request.response, HttpStatus.badRequest, {
            'ok': false,
            'error': '缺少 action 字段',
          });
          return;
        }
        if (action == 'undo') {
          final changeId = body['changeId']?.toString().trim() ?? '';
          if (changeId.isEmpty) {
            await _sendJson(request.response, HttpStatus.badRequest, {
              'ok': false,
              'error': 'undo 需要 changeId',
            });
            return;
          }
          final result = await actions.undo(changeId);
          await _sendJson(
            request.response,
            result['ok'] == true ? HttpStatus.ok : HttpStatus.badRequest,
            result,
          );
          return;
        }
        final rawArgs = body['args'];
        final args = rawArgs is Map
            ? rawArgs.map((k, v) => MapEntry(k.toString(), v))
            : const <String, dynamic>{};
        final result = await actions.execute(
          action,
          args,
          source: ChangeSource.agentCli,
        );
        await _sendJson(
          request.response,
          result['ok'] == true ? HttpStatus.ok : HttpStatus.badRequest,
          result,
        );
        return;
      }

      if (request.method == 'POST' && path == '/v1/batch/diff') {
        final body = await _readJsonBody(request);
        final result = await actions.diffBatch(body);
        await _sendJson(
          request.response,
          result['ok'] == true ? HttpStatus.ok : HttpStatus.badRequest,
          result,
        );
        return;
      }

      if (request.method == 'POST' && path == '/v1/batch/apply') {
        final body = await _readJsonBody(request);
        final shouldBackup = body['backup'] != false;
        final spec = Map<String, dynamic>.from(body)..remove('backup');
        final result = await actions.applyBatch(
          spec,
          source: ChangeSource.agentCli,
          backup: shouldBackup ? backup : null,
        );
        await _sendJson(
          request.response,
          result['ok'] == true ? HttpStatus.ok : HttpStatus.badRequest,
          result,
        );
        return;
      }

      await _sendJson(request.response, HttpStatus.notFound, {
        'ok': false,
        'error': '未知接口：$path',
      });
    } on FormatException catch (error) {
      await _sendJson(request.response, HttpStatus.badRequest, {
        'ok': false,
        'error': error.message,
      });
    } catch (_) {
      await _sendJson(request.response, HttpStatus.internalServerError, {
        'ok': false,
        'error': '本地桥接服务处理失败',
      });
    }
  }

  Future<Map<String, dynamic>> _readJsonBody(HttpRequest request) async {
    final bytes = await request.fold<List<int>>(
      <int>[],
      (buffer, chunk) => buffer..addAll(chunk),
    );
    if (bytes.length > 4 * 1024 * 1024) {
      throw const FormatException('请求体超过 4MB 限制');
    }
    final raw = utf8.decode(bytes);
    if (raw.trim().isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('请求体必须是 JSON 对象');
    }
    return decoded.map((key, value) => MapEntry(key.toString(), value));
  }

  Future<void> _sendJson(
    HttpResponse response,
    int statusCode,
    Map<String, dynamic> payload,
  ) async {
    response.statusCode = statusCode;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(payload));
    await response.close();
  }

  static String _generateToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static bool _constantTimeEquals(String left, String right) {
    final a = utf8.encode(left);
    final b = utf8.encode(right);
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
