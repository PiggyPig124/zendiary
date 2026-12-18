import 'dart:convert';

const syncBoxes = {
  'todo_box_v2',
  'diary_box_v2',
  'note_box_v2',
  'reminder_rule_box_v2',
};
const syncStateBoxName = 'sync_state_box_v1';

dynamic canonical(dynamic value) => value is Map
    ? {
        for (final key
            in (value.keys.map((k) => k.toString()).toList()..sort()))
          key: canonical(value[key]),
      }
    : value is List
    ? value.map(canonical).toList()
    : value;
bool syncEqual(dynamic a, dynamic b) =>
    jsonEncode(canonical(a)) == jsonEncode(canonical(b));
Map<String, dynamic> jsonMap(dynamic value) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);
String recordKey(String box, String id) =>
    '$box:${base64Url.encode(utf8.encode(id))}';

class SyncConnection {
  final String endpoint;
  final String token;
  final String certificate;
  const SyncConnection({
    required this.endpoint,
    required this.token,
    required this.certificate,
  });
  factory SyncConnection.fromJson(Map value) {
    final result = SyncConnection(
      endpoint: value['endpoint']?.toString() ?? '',
      token: value['token']?.toString() ?? '',
      certificate: value['certificate']?.toString() ?? '',
    );
    final uri = Uri.tryParse(result.endpoint);
    if (value['protocol'] != 1 ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !['', '/'].contains(uri.path) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(result.token) ||
        result.certificate.length > 16000 ||
        !result.certificate.contains('-----BEGIN CERTIFICATE-----')) {
      throw const FormatException('连接码格式不正确');
    }
    return result;
  }
  Map<String, dynamic> toJson() => {
    'protocol': 1,
    'endpoint': endpoint,
    'token': token,
    'certificate': certificate,
  };
  String get code =>
      'ZD1.${base64Url.encode(utf8.encode(jsonEncode(toJson())))}';
  factory SyncConnection.fromCode(String value) {
    try {
      final code = value.trim();
      if (!code.startsWith('ZD1.') || code.length > 30000) {
        throw const FormatException();
      }
      return SyncConnection.fromJson(
        jsonDecode(
              utf8.decode(
                base64Url.decode(base64Url.normalize(code.substring(4))),
              ),
            )
            as Map,
      );
    } catch (_) {
      throw const FormatException('连接码格式不正确');
    }
  }
}

class MergeResult {
  final dynamic data;
  final List<String> conflicts;
  const MergeResult(this.data, this.conflicts);
}

final _missing = Object();
MergeResult mergeSyncData(
  dynamic base,
  dynamic local,
  dynamic remote, [
  String path = '',
]) {
  if (syncEqual(local, remote) || syncEqual(remote, base)) {
    return MergeResult(local, []);
  }
  if (syncEqual(local, base)) return MergeResult(remote, []);
  if (base is! Map || local is! Map || remote is! Map) {
    return MergeResult(local, [path.isEmpty ? 'record' : path]);
  }
  final result = <String, dynamic>{};
  final conflicts = <String>[];
  final keys = {...base.keys, ...local.keys, ...remote.keys}.cast<String>();
  if (path.isEmpty &&
      keys.intersection({
        'isCompleted',
        'completedAt',
        'isArchived',
      }).isNotEmpty) {
    const status = {'isCompleted', 'completedAt', 'isArchived'};
    Map state(Map value) => {
      for (final key in status)
        if (value.containsKey(key)) key: value[key],
    };
    final b = state(base), l = state(local), r = state(remote);
    if (syncEqual(l, r) || syncEqual(r, b)) {
      result.addAll(Map<String, dynamic>.from(l));
    } else if (syncEqual(l, b)) {
      result.addAll(Map<String, dynamic>.from(r));
    } else {
      result.addAll(Map<String, dynamic>.from(l));
      conflicts.add('completion');
    }
    keys.removeAll(status);
  }
  for (final key in keys) {
    final b = base.containsKey(key) ? base[key] : _missing;
    final l = local.containsKey(key) ? local[key] : _missing;
    final r = remote.containsKey(key) ? remote[key] : _missing;
    bool same(dynamic a, dynamic b) =>
        identical(a, _missing) || identical(b, _missing)
        ? identical(a, b)
        : syncEqual(a, b);
    final field = path.isEmpty ? key : '$path.$key';
    dynamic value;
    if (same(l, r) || same(r, b)) {
      value = l;
    } else if (same(l, b)) {
      value = r;
    } else if ([b, l, r].any((v) => identical(v, _missing))) {
      value = l;
      conflicts.add(field);
    } else {
      final merged = mergeSyncData(b, l, r, field);
      value = merged.data;
      conflicts.addAll(merged.conflicts);
    }
    if (!identical(value, _missing)) result[key] = value;
  }
  return MergeResult(result, conflicts);
}
