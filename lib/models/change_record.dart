enum ChangeSource {
  manual('manual', '手动'),
  appAi('app_ai', 'AI 对话'),
  agentCli('agent_cli', '外部 Agent'),
  sync('sync', '同步');

  const ChangeSource(this.wireName, this.label);
  final String wireName;
  final String label;

  static ChangeSource fromWire(String? value) => values.firstWhere(
    (source) => source.wireName == value,
    orElse: () => appAi,
  );
}

Map<String, dynamic>? _snapshot(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : null;

class ChangeRecordItem {
  final String resource;
  final String type;
  final String id;
  final Map<String, dynamic>? before;
  final Map<String, dynamic>? after;

  const ChangeRecordItem({
    required this.resource,
    required this.type,
    required this.id,
    this.before,
    this.after,
  });

  factory ChangeRecordItem.fromJson(Map json) => ChangeRecordItem(
    resource: json['resource'] as String,
    type: json['type'] as String,
    id: json['id'] as String,
    before: _snapshot(json['before']),
    after: _snapshot(json['after']),
  );

  Map<String, dynamic> toJson() => {
    'resource': resource,
    'type': type,
    'id': id,
    'before': before,
    'after': after,
  };
}

class ChangeLogEntry {
  final String changeId;
  final ChangeSource source;
  final String operation;
  final String type;
  final String id;
  final Map<String, dynamic>? before;
  final Map<String, dynamic>? after;
  final List<ChangeRecordItem> records;
  final String summary;
  final DateTime createdAt;
  final bool undone;
  final DateTime? undoneAt;

  const ChangeLogEntry({
    required this.changeId,
    required this.source,
    required this.operation,
    required this.type,
    required this.id,
    this.before,
    this.after,
    required this.records,
    required this.summary,
    required this.createdAt,
    this.undone = false,
    this.undoneAt,
  });

  factory ChangeLogEntry.fromJson(Map json) => ChangeLogEntry(
    changeId: json['changeId'] as String,
    source: ChangeSource.fromWire(json['source'] as String?),
    operation: json['operation'] as String,
    type: json['type'] as String,
    id: json['id'] as String,
    before: _snapshot(json['before']),
    after: _snapshot(json['after']),
    records: (json['records'] as List? ?? [])
        .whereType<Map>()
        .map(ChangeRecordItem.fromJson)
        .toList(),
    summary: json['summary'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String),
    undone: json['undone'] == true,
    undoneAt: DateTime.tryParse(json['undoneAt']?.toString() ?? ''),
  );

  Map<String, dynamic> toJson() => {
    'changeId': changeId,
    'source': source.wireName,
    'operation': operation,
    'type': type,
    'id': id,
    'before': before,
    'after': after,
    'records': records.map((r) => r.toJson()).toList(),
    'summary': summary,
    'createdAt': createdAt.toIso8601String(),
    'undone': undone,
    'undoneAt': undoneAt?.toIso8601String(),
  };
}
