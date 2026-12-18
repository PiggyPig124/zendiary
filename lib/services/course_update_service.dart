import 'dart:convert';
import 'package:intl/intl.dart';
import '../models/todo_task.dart';

class CourseUpdate {
  final TodoTask before;
  final Map<String, dynamic> fields;
  final List<String> differences;
  const CourseUpdate(this.before, this.fields, this.differences);

  TodoTask merge(TodoTask current, DateTime now) {
    final data = Map<String, dynamic>.from(current.toJson());
    final context = Map<String, dynamic>.from(current.context.toJson());
    for (final entry in fields.entries) {
      if (const ['title', 'opensAt', 'deadline'].contains(entry.key)) {
        data[entry.key] = entry.value;
      } else {
        context[entry.key] = entry.value;
      }
    }
    context['changes'] = [
      '${DateFormat('yyyy/M/d HH:mm').format(now)} · ${differences.join('；')}',
      ...current.context.changes,
    ].take(30).toList();
    data['context'] = context;
    final updated = TodoTask.fromJson(data);
    if (updated.validationMessage != null) {
      throw FormatException('${current.title}：${updated.validationMessage}');
    }
    return updated;
  }

  bool conflictsWith(TodoTask current) {
    final previous = before.toJson();
    final latest = current.toJson();
    for (final key in fields.keys) {
      final isTime = const ['title', 'opensAt', 'deadline'].contains(key);
      final a = isTime ? previous[key] : before.context.toJson()[key];
      final b = isTime ? latest[key] : current.context.toJson()[key];
      if (a != b) return true;
    }
    return current.isArchived != before.isArchived;
  }
}

/// A reviewed update only changes course facts. It cannot overwrite personal
/// completion, progress, attention dates or scheduling choices.
class CourseUpdateService {
  static const _allowed = {
    'id',
    'title',
    'opensAt',
    'deadline',
    'course',
    'informationStatus',
    'verifiedAt',
    'sourceUrl',
    'sourceNote',
  };
  static const _labels = {
    'title': '名称',
    'opensAt': '开放时间',
    'deadline': '截止时间',
    'course': '课程',
    'informationStatus': '确认程度',
    'verifiedAt': '核查日期',
    'sourceUrl': '来源',
    'sourceNote': '来源说明',
  };

  static List<CourseUpdate> preview(String input, List<TodoTask> todos) {
    final decoded = jsonDecode(input);
    final rows = decoded is Map ? decoded['updates'] : null;
    if (rows is! List || rows.isEmpty || rows.length > 200) {
      throw const FormatException('请提供 updates 列表，每次 1–200 条。');
    }
    final byId = {for (final todo in todos) todo.id: todo};
    final seen = <String>{};
    final result = <CourseUpdate>[];
    for (final row in rows) {
      if (row is! Map || row.keys.any((key) => !_allowed.contains(key))) {
        throw const FormatException('更新含不支持的字段，只能更新课程信息和日期。');
      }
      final id = row['id'];
      final before = byId[id];
      if (id is! String ||
          before == null ||
          before.isArchived ||
          !seen.add(id)) {
        throw FormatException('事项 ID 不存在、已关闭或重复：$id');
      }
      final fields = <String, dynamic>{};
      final differences = <String>[];
      for (final key in row.keys.where((key) => key != 'id')) {
        final value = row[key];
        final nullable = const [
          'opensAt',
          'deadline',
          'verifiedAt',
        ].contains(key);
        if (!(value is String || (nullable && value == null))) {
          throw FormatException('${_labels[key]}格式不正确');
        }
        if (nullable && value != null && DateTime.tryParse(value) == null) {
          throw FormatException('${_labels[key]}不是有效日期');
        }
        if (key == 'title' && (value as String).trim().isEmpty) {
          throw const FormatException('名称不能为空');
        }
        if (key == 'informationStatus' &&
            !InformationStatus.values.any((s) => s.name == value)) {
          throw const FormatException(
            '确认程度只能是 unverified / tentative / confirmed / awaiting',
          );
        }
        if (key == 'sourceUrl' && value != '' && !isWebUrl(value)) {
          throw const FormatException('来源必须是 http 或 https 链接');
        }
        final old = const ['title', 'opensAt', 'deadline'].contains(key)
            ? before.toJson()[key]
            : before.context.toJson()[key];
        if (old == value) continue;
        fields[key as String] = value;
        String display(dynamic v) {
          if (key == 'informationStatus') {
            return InformationStatus.parse(v).label;
          }
          if (nullable && v != null) {
            return DateFormat(
              'yyyy/M/d HH:mm',
            ).format(DateTime.parse(v.toString()).toLocal());
          }
          return v?.toString() ?? '未设置';
        }

        differences.add('${_labels[key]}：${display(old)} → ${display(value)}');
      }
      if (fields.isEmpty) continue;
      final update = CourseUpdate(before, fields, differences);
      final merged = update.merge(before, DateTime.now());
      final dateFactsChanged = fields.keys.any(
        const ['title', 'opensAt', 'deadline'].contains,
      );
      if (dateFactsChanged &&
          before.context.informationStatus == InformationStatus.confirmed &&
          merged.context.informationStatus == InformationStatus.confirmed &&
          merged.context.verifiedAt == before.context.verifiedAt) {
        throw const FormatException('已确认的课程信息有变化，请补充本次核查日期，或先标为待核实。');
      }
      if (merged.context.informationStatus == InformationStatus.confirmed &&
          (merged.context.verifiedAt == null ||
              (merged.context.sourceUrl.isEmpty &&
                  merged.context.sourceNote.isEmpty))) {
        throw const FormatException('已确认的信息需要核查日期和来源链接或说明');
      }
      result.add(update);
    }
    return result;
  }

  static bool isWebUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        const ['http', 'https'].contains(uri.scheme) &&
        uri.host.isNotEmpty;
  }
}
