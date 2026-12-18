import 'dart:convert';

enum ZdBatchMode {
  operations('operations'),
  courseUpdate('course_update');

  const ZdBatchMode(this.wireName);
  final String wireName;
}

class ZdOperationSpec {
  final String action;
  final Map<String, dynamic> args;

  const ZdOperationSpec({required this.action, required this.args});

  Map<String, dynamic> toJson() => {'action': action, 'args': args};
}

class ZdBatchSpec {
  static const allowedActions = {
    'create_item',
    'update_item',
    'archive_item',
    'create_reminder',
    'update_reminder',
    'archive_reminder',
  };

  final ZdBatchMode mode;
  final List<ZdOperationSpec> operations;
  final List<Map<String, dynamic>> updates;

  const ZdBatchSpec({
    required this.mode,
    this.operations = const [],
    this.updates = const [],
  });

  factory ZdBatchSpec.parseJsonString(String raw) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (error) {
      throw FormatException('JSON 解析失败：${error.message}');
    }
    if (decoded is! Map) {
      throw const FormatException('规格文件必须是 JSON 对象');
    }
    return ZdBatchSpec.fromJson(
      decoded.map((key, value) => MapEntry(key.toString(), value)),
    );
  }

  factory ZdBatchSpec.fromJson(Map<String, dynamic> json) {
    final rawMode = json['mode']?.toString().trim();
    final ZdBatchMode mode;
    if (rawMode == null || rawMode.isEmpty) {
      if (json.containsKey('updates') || json.containsKey('items')) {
        mode = ZdBatchMode.courseUpdate;
      } else if (json.containsKey('operations')) {
        mode = ZdBatchMode.operations;
      } else {
        throw const FormatException('请指定 mode（operations 或 course_update）');
      }
    } else if (rawMode == ZdBatchMode.operations.wireName) {
      mode = ZdBatchMode.operations;
    } else if (rawMode == ZdBatchMode.courseUpdate.wireName) {
      mode = ZdBatchMode.courseUpdate;
    } else {
      throw FormatException('不支持的 mode：$rawMode');
    }

    if (mode == ZdBatchMode.courseUpdate) {
      final rawUpdates = json['updates'] ?? json['items'];
      if (rawUpdates is! List ||
          rawUpdates.isEmpty ||
          rawUpdates.length > 200) {
        throw const FormatException('course_update 需要 1–200 条 updates');
      }
      final updates = <Map<String, dynamic>>[];
      for (final row in rawUpdates) {
        if (row is! Map) {
          throw const FormatException('每条 update 必须是 JSON 对象');
        }
        updates.add(row.map((key, value) => MapEntry(key.toString(), value)));
      }
      return ZdBatchSpec(mode: mode, updates: updates);
    }

    final rawOps = json['operations'];
    if (rawOps is! List || rawOps.isEmpty || rawOps.length > 200) {
      throw const FormatException('operations 需要 1–200 条操作');
    }
    final operations = <ZdOperationSpec>[];
    for (var i = 0; i < rawOps.length; i++) {
      final row = rawOps[i];
      if (row is! Map) {
        throw FormatException('第 ${i + 1} 条操作必须是 JSON 对象');
      }
      final action = row['action']?.toString().trim() ?? '';
      if (!allowedActions.contains(action)) {
        throw FormatException('第 ${i + 1} 条操作不支持 action：$action');
      }
      final rawArgs = row['args'];
      if (rawArgs is! Map) {
        throw FormatException('第 ${i + 1} 条操作缺少 args 对象');
      }
      operations.add(
        ZdOperationSpec(
          action: action,
          args: rawArgs.map((key, value) => MapEntry(key.toString(), value)),
        ),
      );
    }
    return ZdBatchSpec(mode: mode, operations: operations);
  }

  Map<String, dynamic> toJson() => {
    'mode': mode.wireName,
    if (mode == ZdBatchMode.operations)
      'operations': operations.map((op) => op.toJson()).toList(),
    if (mode == ZdBatchMode.courseUpdate) 'updates': updates,
  };
}
