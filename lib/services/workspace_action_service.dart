import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cli/zd_spec.dart';
import '../models/change_record.dart';
import 'change_log_service.dart';
import 'course_update_service.dart';
import 'workspace_repository.dart';
import '../models/diary_entry.dart';
import '../models/notebook_entry.dart';
import '../models/reminder_rule.dart';
import '../models/todo_task.dart';
import '../providers/app_providers.dart';
import '../providers/notebook_provider.dart';
import '../providers/reminder_rule_provider.dart';
import 'agenda_query_service.dart';

/// Shared action boundary for the assistant and the in-app chat.
///
/// This service deliberately uses the same notifiers as the UI.  A tool call
/// therefore has the same observable behaviour as a change made in a form:
/// Riverpod is updated immediately, Hive is flushed before the result is
/// returned, and reminders are allowed to follow the existing scheduling
/// rules.  The service does not expose arbitrary Hive access, files, network,
/// credentials, recurrence overrides, or internal settings.
final workspaceActionServiceProvider = Provider<WorkspaceActionService>(
  (ref) => WorkspaceActionService(ref),
);

class WorkspaceActionService {
  WorkspaceRepository get _repo => ref.read(workspaceRepositoryProvider);
  static const _recurringSchedules = {
    'daily',
    'weekly',
    'every_n_days',
    'monthly',
  };

  final Ref ref;
  Future<void> _operationTail = Future<void>.value();

  WorkspaceActionService(this.ref);

  /// OpenAI Responses/Chat Completions compatible function-tool definitions.
  ///
  /// The descriptions intentionally tell an agent to list/get an id before
  /// changing anything.  IDs are opaque and the tool layer never guesses one.
  static List<Map<String, dynamic>> get toolDefinitions => [
    {
      'type': 'function',
      'function': {
        'name': 'list_items',
        'description': '列出 ZenDiary 条目。需要修改前先用此工具找到准确的 type 和 id。',
        'parameters': {
          'type': 'object',
          'properties': {
            'type': {
              'type': 'string',
              'enum': ['todo', 'event', 'note'],
              'description': '可选的条目类型。',
            },
            'query': {'type': 'string', 'description': '按标题或内容搜索。'},
            'status': {
              'type': 'string',
              'enum': [
                'active',
                'completed',
                'upcoming',
                'overdue',
                'archived',
              ],
            },
            'includeArchived': {'type': 'boolean'},
            'summaryOnly': {
              'type': 'boolean',
              'description': '只返回标题、状态、完成元数据和有效日期，适合先判断是否已完成。',
            },
            'offset': {'type': 'integer', 'minimum': 0},
            'limit': {'type': 'integer', 'minimum': 1, 'maximum': 100},
          },
          'additionalProperties': false,
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'get_item',
        'description': '先查找条目 id，再读取该条目的完整可编辑字段。',
        'parameters': {
          'type': 'object',
          'required': ['type', 'id'],
          'properties': {
            'type': {
              'type': 'string',
              'enum': ['todo', 'event', 'note'],
            },
            'id': {'type': 'string'},
          },
          'additionalProperties': false,
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'create_item',
        'description':
            '创建待办、事件或笔记。待办的开放/截止时间可能按应用默认规则自动同步提醒；结果 data.reminders 会列出当前关联提醒。若用户要求确切提醒数量，创建后用 list_reminders 查询全部，再按指令调整。创建后返回真实 id。',
        'parameters': {
          'type': 'object',
          'required': ['type'],
          'properties': {
            'type': {
              'type': 'string',
              'enum': ['todo', 'event', 'note'],
            },
            'title': {'type': 'string'},
            'content': {'type': 'string'},
            'category': {'type': 'string'},
            'progress': {'type': 'string', 'description': '用户提供的当前进度，不自动猜测。'},
            'nextStep': {'type': 'string', 'description': '用户自己指定的下一步，不自动推荐。'},
            'resources': {
              'type': 'array',
              'items': {'type': 'string'},
            },
            'subNotes': {
              'type': 'array',
              'items': {'type': 'string'},
            },
            'priority': {
              'type': 'string',
              'enum': ['A', 'B', 'C'],
            },
            'taskKind': {
              'type': 'string',
              'enum': ['ordinary', 'timed', 'preparation'],
            },
            'opensAt': {
              'type': 'string',
              'description': 'ISO 8601 时间；调用方应提供当前本地时间语义。',
            },
            'scheduledAt': {
              'type': 'string',
              'description': 'ISO 8601 时间；调用方应提供当前本地时间语义。',
            },
            'attentionDate': {'type': 'string', 'description': 'ISO 8601 日期。'},
            'deadline': {
              'type': 'string',
              'description': 'ISO 8601 时间；调用方应提供当前本地时间语义。',
            },
            'tags': {
              'type': 'array',
              'items': {'type': 'string'},
            },
            'isCompleted': {'type': 'boolean'},
            'isArchived': {'type': 'boolean'},
            'eventTime': {
              'type': 'string',
              'description': 'ISO 8601 时间；调用方应提供当前本地时间语义。',
            },
            'durationMinutes': {
              'type': 'integer',
              'minimum': 1,
              'maximum': 1440,
            },
            'location': {'type': 'string'},
          },
          'additionalProperties': false,
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'update_item',
        'description':
            '先用 list_items 或 get_item 找到准确 id，再修改条目。可选字段传 null 表示清空；事件 eventTime 必须保留时间，不能清空。修改待办或事件时间可能自动同步默认提醒；结果 data.reminders 会列出最新关联提醒。若用户要求确切提醒数量，修改后用 list_reminders 查询全部，再按指令调整。',
        'parameters': {
          'type': 'object',
          'required': ['type', 'id'],
          'properties': {
            'type': {
              'type': 'string',
              'enum': ['todo', 'event', 'note'],
            },
            'id': {'type': 'string'},
            'progress': {
              'type': ['string', 'null'],
              'description': '仅记录用户提供的进度。',
            },
            'nextStep': {
              'type': ['string', 'null'],
              'description': '仅记录用户自己指定的下一步。',
            },
            'resources': {
              'type': ['array', 'null'],
              'items': {'type': 'string'},
            },
            'title': {
              'type': ['string', 'null'],
            },
            'content': {
              'type': ['string', 'null'],
            },
            'category': {
              'type': ['string', 'null'],
            },
            'subNotes': {
              'type': ['array', 'null'],
              'items': {'type': 'string'},
            },
            'priority': {
              'type': ['string', 'null'],
              'enum': ['A', 'B', 'C', null],
            },
            'taskKind': {
              'type': ['string', 'null'],
              'enum': ['ordinary', 'timed', 'preparation', null],
            },
            'opensAt': {
              'type': ['string', 'null'],
            },
            'scheduledAt': {
              'type': ['string', 'null'],
            },
            'attentionDate': {
              'type': ['string', 'null'],
            },
            'deadline': {
              'type': ['string', 'null'],
            },
            'tags': {
              'type': ['array', 'null'],
              'items': {'type': 'string'},
            },
            'isCompleted': {
              'type': ['boolean', 'null'],
            },
            'isArchived': {
              'type': ['boolean', 'null'],
            },
            'eventTime': {
              'type': 'string',
              'description': 'ISO 8601 时间；事件必须保留时间，不能传 null。',
            },
            'durationMinutes': {
              'type': ['integer', 'null'],
              'minimum': 1,
              'maximum': 1440,
            },
            'location': {
              'type': ['string', 'null'],
            },
          },
          'additionalProperties': false,
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'archive_item',
        'description': '先用 list_items 或 get_item 找到准确 id，再归档或恢复条目。',
        'parameters': {
          'type': 'object',
          'required': ['type', 'id'],
          'properties': {
            'type': {
              'type': 'string',
              'enum': ['todo', 'event', 'note'],
            },
            'id': {'type': 'string'},
            'archived': {
              'type': 'boolean',
              'description': '默认 true；传 false 可恢复。',
            },
          },
          'additionalProperties': false,
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'list_reminders',
        'description': '列出提醒规则；需要修改前先用此工具找到准确 reminder id。',
        'parameters': {
          'type': 'object',
          'properties': {
            'targetType': {
              'type': 'string',
              'enum': ['standalone', 'todo', 'event'],
            },
            'targetId': {'type': 'string'},
            'status': {
              'type': 'string',
              'enum': ['active', 'paused', 'archived'],
            },
            'includeArchived': {'type': 'boolean'},
            'offset': {'type': 'integer', 'minimum': 0},
            'limit': {'type': 'integer', 'minimum': 1, 'maximum': 100},
          },
          'additionalProperties': false,
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'create_reminder',
        'description':
            '创建独立提醒。targetType 为 todo/event 时必须先找到目标 id；每次调用都会新增一条独立提醒，不会替换已有提醒。',
        'parameters': {
          'type': 'object',
          'required': ['title', 'targetType', 'anchorTime'],
          'properties': {
            'title': {'type': 'string'},
            'targetType': {
              'type': 'string',
              'enum': ['standalone', 'todo', 'event'],
            },
            'targetId': {
              'type': ['string', 'null'],
            },
            'anchorTime': {
              'type': 'string',
              'description': 'ISO 8601 时间；调用方应提供当前本地时间语义。',
            },
            'advanceMinutes': {
              'type': 'array',
              'items': {'type': 'integer', 'minimum': 0, 'maximum': 10080},
            },
            'scheduleType': {
              'type': 'string',
              'enum': ['once', 'daily', 'weekly', 'monthly', 'every_n_days'],
            },
            'scheduleInterval': {
              'type': 'integer',
              'minimum': 1,
              'maximum': 365,
            },
            'byDay': {
              'type': 'array',
              'items': {'type': 'integer', 'minimum': 1, 'maximum': 7},
            },
            'byMonthDay': {
              'type': 'array',
              'items': {'type': 'integer', 'minimum': 1, 'maximum': 31},
            },
            'endDate': {
              'type': ['string', 'null'],
              'description': 'ISO 8601 日期。',
            },
            'status': {
              'type': 'string',
              'enum': ['active', 'paused', 'archived'],
            },
            'disturbanceLevel': {
              'type': 'string',
              'enum': ['normal', 'silent'],
            },
          },
          'additionalProperties': false,
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'update_reminder',
        'description':
            '先用 list_reminders 找到准确 reminder id，再修改提醒。可选字段（anchorTime 除外）传 null 表示清空；anchorTime 必须保留一个时间，停止提醒请使用 archive_reminder。一次性自动提醒显式修改 anchorTime、targetType 或 targetId 后会转成独立自定义提醒；重复课程提醒保留其周期语义，修改 anchorTime 会改变课程周期。',
        'parameters': {
          'type': 'object',
          'required': ['id'],
          'properties': {
            'id': {'type': 'string'},
            'title': {
              'type': ['string', 'null'],
            },
            'targetType': {
              'type': ['string', 'null'],
              'enum': ['standalone', 'todo', 'event', null],
            },
            'targetId': {
              'type': ['string', 'null'],
            },
            'anchorTime': {
              'type': 'string',
              'description': 'ISO 8601 时间；不能传 null 清空。调用方应提供当前本地时间语义。',
            },
            'advanceMinutes': {
              'type': ['array', 'null'],
              'items': {'type': 'integer'},
            },
            'scheduleType': {
              'type': ['string', 'null'],
              'enum': [
                'once',
                'daily',
                'weekly',
                'monthly',
                'every_n_days',
                null,
              ],
            },
            'scheduleInterval': {
              'type': ['integer', 'null'],
              'minimum': 1,
              'maximum': 365,
            },
            'byDay': {
              'type': ['array', 'null'],
              'items': {'type': 'integer'},
            },
            'byMonthDay': {
              'type': ['array', 'null'],
              'items': {'type': 'integer'},
            },
            'endDate': {
              'type': ['string', 'null'],
            },
            'status': {
              'type': ['string', 'null'],
              'enum': ['active', 'paused', 'archived', null],
            },
            'disturbanceLevel': {
              'type': ['string', 'null'],
              'enum': ['normal', 'silent', null],
            },
          },
          'additionalProperties': false,
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'archive_reminder',
        'description': '先用 list_reminders 找到准确 id，再归档或恢复提醒。',
        'parameters': {
          'type': 'object',
          'required': ['id'],
          'properties': {
            'id': {'type': 'string'},
            'archived': {'type': 'boolean'},
          },
          'additionalProperties': false,
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'query_agenda',
        'description':
            '查询日期范围内的真实日程、待办日期和提醒触发。范围是半开区间 [startDate, endDate)，endDate 不包含在内，最长 62 天；startDate/endDate 使用本地语义的 ISO 8601 时间。返回按实际发生或触发时间排序的精简记录，包含 source type/id、occurrenceTime/date、title、location 和匹配时间字段；重复课程使用实际课次，独立提醒使用实际触发时间。未定日期待办不会混入 items，只在 undatedTodoCount 返回。',
        'parameters': {
          'type': 'object',
          'required': ['startDate', 'endDate'],
          'properties': {
            'startDate': {
              'type': 'string',
              'description': 'ISO 8601 本地时间；范围起点（包含）。',
            },
            'endDate': {
              'type': 'string',
              'description': 'ISO 8601 本地时间；范围终点（不包含），与 startDate 最多相差 62 天。',
            },
            'offset': {
              'type': 'integer',
              'minimum': 0,
              'description': '分页偏移，默认 0。',
            },
            'limit': {
              'type': 'integer',
              'minimum': 1,
              'maximum': 30,
              'description': '每页条数，默认 15，最多 30。',
            },
          },
          'additionalProperties': false,
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'query_next_class',
        'description':
            '只读查询今天下一节真实课程。仅从 event 条目及其非自定义重复课程规则投影，排除提醒本身；只返回今天未来且本次未完成的最早课次。同一最早时刻有多门课时返回全部候选并标记 ambiguous，不能自行猜选；今天没有课程时返回空 items，不会擅自查询明天。',
        'parameters': {
          'type': 'object',
          'properties': <String, dynamic>{},
          'additionalProperties': false,
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'list_changes',
        'description': '列出最近的可撤销改动，供多轮对话显示撤销选项。',
        'parameters': {
          'type': 'object',
          'properties': {
            'source': {
              'type': 'string',
              'enum': ['all', ...ChangeSource.values.map((s) => s.wireName)],
            },
            'limit': {'type': 'integer', 'minimum': 1, 'maximum': 100},
          },
          'additionalProperties': false,
        },
      },
    },
  ];

  Future<Map<String, dynamic>> execute(
    String name,
    Map<String, dynamic> arguments, {
    ChangeSource source = ChangeSource.appAi,
  }) => _enqueue(() async {
    await _repo.drainPendingWrites();
    return _repo.runInActionScope(source, () => _execute(name, arguments));
  });

  Future<Map<String, dynamic>> _execute(
    String name,
    Map<String, dynamic> arguments,
  ) async {
    switch (name) {
      case 'list_items':
        return _success(data: _listItems(arguments));
      case 'get_item':
        return _success(data: _getItem(arguments));
      case 'create_item':
        return await _createItem(arguments);
      case 'update_item':
        return await _updateItem(arguments);
      case 'archive_item':
        return await _archiveItem(arguments);
      case 'list_reminders':
        return _success(data: _listReminders(arguments));
      case 'create_reminder':
        return await _createReminder(arguments);
      case 'update_reminder':
        return await _updateReminder(arguments);
      case 'archive_reminder':
        return await _archiveReminder(arguments);
      case 'query_agenda':
        return _success(data: _queryAgenda(arguments));
      case 'query_next_class':
        return _success(data: _queryNextClass(arguments));
      case 'list_changes':
        return _success(data: _publicChanges(arguments));
      default:
        return _failure('未知工具：$name');
    }
  }

  Future<Map<String, dynamic>> undo(String changeId) => _enqueue(() async {
    await _repo.drainPendingWrites();
    return _repo.restoreSnapshots(() => _undo(changeId));
  });

  Future<Map<String, dynamic>> diffBatch(Map<String, dynamic> rawSpec) =>
      _enqueue(() async {
        await _repo.drainPendingWrites();
        return _diffBatch(rawSpec);
      });

  Future<Map<String, dynamic>> applyBatch(
    Map<String, dynamic> rawSpec, {
    ChangeSource source = ChangeSource.agentCli,
    Future<void> Function()? backup,
  }) => _enqueue(() async {
    await _repo.drainPendingWrites();
    final preview = _diffBatch(rawSpec);
    if (preview['ok'] != true) return preview;
    final spec = ZdBatchSpec.fromJson(rawSpec);
    if (spec.mode == ZdBatchMode.courseUpdate) {
      final updates = CourseUpdateService.preview(
        jsonEncode({'updates': spec.updates}),
        ref.read(todoListProvider),
      );
      if (updates.isEmpty) {
        return {
          'ok': true,
          'mode': spec.mode.wireName,
          'appliedCount': 0,
          'changeIds': const <String>[],
          'results': const <Map<String, dynamic>>[],
          'summary': '没有需要更新的内容',
        };
      }
      final currentById = {
        for (final todo in ref.read(todoListProvider)) todo.id: todo,
      };
      for (final update in updates) {
        final current = currentById[update.before.id];
        if (current == null || update.conflictsWith(current)) {
          throw _ActionError('事项在核对期间已被修改：${update.before.title}');
        }
      }
      if (backup != null) await backup();
      return _repo.runInActionScope(source, () async {
        final now = DateTime.now();
        final changeIds = <String>[];
        final results = <Map<String, dynamic>>[];
        final notifier = ref.read(todoListProvider.notifier);
        for (final update in updates) {
          final current = _findTodo(update.before.id);
          if (current == null || update.conflictsWith(current)) {
            throw _ActionError('事项在写入前已被修改：${update.before.title}');
          }
          final before = current.toJson();
          final relatedBefore = _captureRelatedReminders('todo', current.id);
          final merged = update.merge(current, now);
          await notifier.saveTodo(merged);
          final after = _captureItem('todo', current.id);
          if (after == null) {
            throw _ActionError('更新后无法读取待办：${current.id}');
          }
          final records = _buildRecords(
            resource: 'item',
            type: 'todo',
            id: current.id,
            before: before,
            after: after,
            relatedBefore: relatedBefore,
            relatedAfter: _captureRelatedReminders('todo', current.id),
          );
          await _flushDataBoxes();
          if (records.isNotEmpty) {
            final changeId = await _commitChange(
              operation: 'course_update',
              type: 'todo',
              id: current.id,
              before: before,
              after: after,
              records: records,
              summary: '课程核对更新：${merged.title}',
            );
            changeIds.add(changeId);
            results.add({
              'id': current.id,
              'title': merged.title,
              'changeId': changeId,
              'differences': update.differences,
            });
          }
        }
        return {
          'ok': true,
          'mode': spec.mode.wireName,
          'appliedCount': results.length,
          'changeIds': changeIds,
          'results': results,
          'summary': '已应用 ${results.length} 项课程更新',
        };
      });
    }

    if (backup != null) await backup();
    return _repo.runInActionScope(source, () async {
      final changeIds = <String>[];
      final results = <Map<String, dynamic>>[];
      for (final op in spec.operations) {
        final res = await _execute(op.action, op.args);
        if (res['ok'] != true) {
          return {
            'ok': false,
            'mode': spec.mode.wireName,
            'error': res['error']?.toString() ?? '批量操作失败',
            'appliedCount': results.length,
            'changeIds': changeIds,
            'results': results,
          };
        }
        final cid = res['changeId']?.toString();
        if (cid != null) changeIds.add(cid);
        results.add({'action': op.action, ...res});
      }
      return {
        'ok': true,
        'mode': spec.mode.wireName,
        'appliedCount': results.length,
        'changeIds': changeIds,
        'results': results,
        'summary': '已应用 ${results.length} 项操作',
      };
    });
  });

  Map<String, dynamic> _diffBatch(Map<String, dynamic> rawSpec) {
    final ZdBatchSpec spec;
    try {
      spec = ZdBatchSpec.fromJson(rawSpec);
    } on FormatException catch (error) {
      return {
        'ok': false,
        'error': error.message,
        'errors': [error.message],
      };
    }
    if (spec.mode == ZdBatchMode.courseUpdate) {
      try {
        final updates = CourseUpdateService.preview(
          jsonEncode({'updates': spec.updates}),
          ref.read(todoListProvider),
        );
        return {
          'ok': true,
          'mode': spec.mode.wireName,
          'summary': {
            'totalUpdates': spec.updates.length,
            'changedCount': updates.length,
            'unchangedCount': spec.updates.length - updates.length,
          },
          'changes': [
            for (final u in updates)
              {
                'type': 'todo',
                'id': u.before.id,
                'title': u.before.title,
                'differences': u.differences,
                'fields': _safeJson(u.fields),
              },
          ],
          'errors': const <String>[],
        };
      } on FormatException catch (error) {
        return {
          'ok': false,
          'mode': spec.mode.wireName,
          'error': error.message,
          'errors': [error.message],
        };
      }
    }

    final changes = <Map<String, dynamic>>[];
    final errors = <String>[];
    for (var i = 0; i < spec.operations.length; i++) {
      final op = spec.operations[i];
      try {
        changes.add(_previewOperation(op));
      } on _ActionError catch (error) {
        errors.add('第 ${i + 1} 条 (${op.action})：${error.message}');
      }
    }
    if (errors.isNotEmpty) {
      return {
        'ok': false,
        'mode': spec.mode.wireName,
        'summary': {
          'totalOperations': spec.operations.length,
          'validCount': changes.length,
          'errorCount': errors.length,
        },
        'changes': changes,
        'errors': errors,
        'error': errors.first,
      };
    }
    return {
      'ok': true,
      'mode': spec.mode.wireName,
      'summary': {
        'totalOperations': spec.operations.length,
        'changedCount': changes.length,
      },
      'changes': changes,
      'errors': const <String>[],
    };
  }

  Map<String, dynamic> _previewOperation(ZdOperationSpec op) {
    switch (op.action) {
      case 'create_item':
        return _previewCreateItem(op.args);
      case 'update_item':
        return _previewUpdateItem(op.args);
      case 'archive_item':
        return _previewArchiveItem(op.args);
      case 'create_reminder':
        return _previewCreateReminder(op.args);
      case 'update_reminder':
        return _previewUpdateReminder(op.args);
      case 'archive_reminder':
        return _previewArchiveReminder(op.args);
      default:
        throw _ActionError('不支持的批量操作：${op.action}');
    }
  }

  Map<String, dynamic> _previewCreateItem(Map<String, dynamic> args) {
    _requireType(args, 'create_item');
    final type = _requiredEnum(args, 'type', const ['todo', 'event', 'note']);
    final allowed = switch (type) {
      'todo' => const {
        'type',
        'title',
        'category',
        'subNotes',
        'progress',
        'nextStep',
        'resources',
        'priority',
        'taskKind',
        'opensAt',
        'scheduledAt',
        'attentionDate',
        'deadline',
        'tags',
        'isCompleted',
        'isArchived',
      },
      'event' => const {
        'type',
        'title',
        'content',
        'eventTime',
        'durationMinutes',
        'location',
        'tags',
        'isCompleted',
        'isArchived',
      },
      _ => const {'type', 'title', 'content', 'tags', 'isArchived'},
    };
    _checkKeys(args, allowed);
    if (type == 'todo') {
      final title = _requiredString(args, 'title');
      final taskKind = _taskKind(args['taskKind']);
      final opensAt = _date(args, 'opensAt');
      final scheduledAt = _date(args, 'scheduledAt');
      final attentionDate = _date(args, 'attentionDate');
      final deadline = _date(args, 'deadline');
      _optionalString(args, 'category');
      _optionalEnum(args, 'priority', const ['A', 'B', 'C']);
      _stringList(args, 'tags');
      _optionalBool(args, 'isCompleted');
      _optionalBool(args, 'isArchived');
      _stringList(args, 'subNotes');
      _progressContext(args, const TaskContext());
      final validation = TodoTask(
        id: 'preview',
        title: title,
        createdAt: DateTime.now(),
        taskKind: taskKind,
        opensAt: opensAt,
        scheduledAt: scheduledAt,
        attentionDate: attentionDate,
        deadline: deadline,
      ).validationMessage;
      if (validation != null) throw _ActionError(validation);
      return {
        'action': 'create_item',
        'type': 'todo',
        'title': title,
        'fields': _safeJson(args),
      };
    } else if (type == 'event') {
      final title =
          _optionalString(args, 'title') ?? _optionalString(args, 'content');
      if (title == null || title.trim().isEmpty) {
        throw _ActionError('event 需要非空 title');
      }
      if (_date(args, 'eventTime') == null) {
        throw _ActionError('event 需要 eventTime');
      }
      _optionalInt(args, 'durationMinutes', min: 1, max: 1440);
      _optionalString(args, 'location');
      _stringList(args, 'tags');
      _optionalBool(args, 'isCompleted');
      _optionalBool(args, 'isArchived');
      return {
        'action': 'create_item',
        'type': 'event',
        'title': title,
        'fields': _safeJson(args),
      };
    } else {
      final title = _optionalString(args, 'title') ?? '';
      final content = _optionalString(args, 'content') ?? '';
      if (title.trim().isEmpty && content.trim().isEmpty) {
        throw _ActionError('note 至少需要 title 或 content');
      }
      _stringList(args, 'tags');
      _optionalBool(args, 'isArchived');
      return {
        'action': 'create_item',
        'type': 'note',
        'title': title.isNotEmpty ? title : content,
        'fields': _safeJson(args),
      };
    }
  }

  Map<String, dynamic> _previewUpdateItem(Map<String, dynamic> args) {
    _requireType(args, 'update_item');
    final type = _requiredEnum(args, 'type', const ['todo', 'event', 'note']);
    final id = _requiredString(args, 'id');
    final allowed = <String>{'type', 'id'};
    allowed.addAll(switch (type) {
      'todo' => const {
        'title',
        'category',
        'subNotes',
        'progress',
        'nextStep',
        'resources',
        'priority',
        'taskKind',
        'opensAt',
        'scheduledAt',
        'attentionDate',
        'deadline',
        'tags',
        'isCompleted',
        'isArchived',
      },
      'event' => const {
        'title',
        'content',
        'eventTime',
        'durationMinutes',
        'location',
        'tags',
        'isCompleted',
        'isArchived',
      },
      _ => const {'title', 'content', 'tags', 'isArchived'},
    });
    _checkKeys(args, allowed);
    final before = _captureItem(type, id);
    if (before == null) throw _ActionError('找不到$type 条目：$id');
    late final Map<String, dynamic> after;
    if (type == 'todo') {
      final old = TodoTask.fromJson(before);
      final taskKindWasProvided = args.containsKey('taskKind');
      final nextTaskKind = taskKindWasProvided && args['taskKind'] == null
          ? TaskKind.ordinary
          : _optionalTaskKind(args, 'taskKind', old.taskKind);
      final taskKindChanged =
          taskKindWasProvided && nextTaskKind != old.taskKind;
      final attentionDateWasProvided = args.containsKey('attentionDate');
      final parsedAttentionDate = _dateOrOld(
        args,
        'attentionDate',
        old.attentionDate,
      );
      final clearAttentionDateForKindChange =
          taskKindChanged && !attentionDateWasProvided;
      final nextAttentionDate = clearAttentionDateForKindChange
          ? null
          : parsedAttentionDate;
      final nextAttentionConfirmed = attentionDateWasProvided
          ? nextAttentionDate != null
          : taskKindChanged
          ? nextTaskKind != TaskKind.preparation
          : old.attentionConfirmed;
      final updated = old.copyWith(
        title: _optionalRequiredString(args, 'title', old.title),
        category: args.containsKey('category')
            ? (_optionalString(args, 'category') ?? 'general')
            : old.category,
        subNotes: _listOrOld(args, 'subNotes', old.subNotes),
        context: _progressContext(args, old.context),
        priority: args.containsKey('priority')
            ? (_optionalEnum(args, 'priority', const ['A', 'B', 'C']) ?? 'B')
            : old.priority,
        taskKind: nextTaskKind,
        opensAt: _dateOrOld(args, 'opensAt', old.opensAt),
        clearOpensAt: args.containsKey('opensAt') && args['opensAt'] == null,
        scheduledAt: _dateOrOld(args, 'scheduledAt', old.scheduledAt),
        clearScheduledAt:
            args.containsKey('scheduledAt') && args['scheduledAt'] == null,
        attentionDate: nextAttentionDate,
        clearAttentionDate:
            clearAttentionDateForKindChange ||
            (attentionDateWasProvided && args['attentionDate'] == null),
        attentionConfirmed: nextAttentionConfirmed,
        deadline: _dateOrOld(args, 'deadline', old.deadline),
        clearDeadline: args.containsKey('deadline') && args['deadline'] == null,
        tags: _listOrOld(args, 'tags', old.tags),
        isCompleted: _boolOrOld(args, 'isCompleted', old.isCompleted),
        isArchived: _boolOrOld(args, 'isArchived', old.isArchived),
      );
      final validation = updated.validationMessage;
      final statusOnly = args.keys.every(
        const {'type', 'id', 'isCompleted', 'isArchived'}.contains,
      );
      if (validation != null && !statusOnly) throw _ActionError(validation);
      after = updated.toJson();
    } else if (type == 'event') {
      final old = DiaryEntry.fromJson(before);
      if (args.containsKey('eventTime') && args['eventTime'] == null) {
        throw _ActionError('事件 eventTime 不能清空；如需移出日程请使用待办或草稿入口');
      }
      final title = _optionalRequiredString(
        args,
        'title',
        _optionalRequiredString(args, 'content', old.content),
      );
      final duration = _intOrOld(
        args,
        'durationMinutes',
        old.durationMinutes,
        min: 1,
        max: 1440,
      );
      after = old
          .copyWith(
            content: title,
            eventTime: _dateOrOld(args, 'eventTime', old.eventTime),
            durationMinutes: duration,
            clearDurationMinutes:
                args.containsKey('durationMinutes') &&
                args['durationMinutes'] == null,
            location: _stringOrOld(args, 'location', old.location),
            clearLocation:
                args.containsKey('location') && args['location'] == null,
            tags: _listOrOld(args, 'tags', old.tags),
            isCompleted: _boolOrOld(args, 'isCompleted', old.isCompleted),
            isArchived: _boolOrOld(args, 'isArchived', old.isArchived),
          )
          .toJson();
    } else {
      final oldNotebook = _findNotebook(id);
      if (oldNotebook != null) {
        final title = _stringOrOld(args, 'title', oldNotebook.title) ?? '';
        final content =
            _stringOrOld(args, 'content', oldNotebook.content) ?? '';
        if (title.trim().isEmpty && content.trim().isEmpty) {
          throw _ActionError('note 至少需要 title 或 content');
        }
        after = oldNotebook
            .copyWith(
              title: title,
              content: content,
              tags: _listOrOld(args, 'tags', oldNotebook.tags),
              isArchived: _boolOrOld(
                args,
                'isArchived',
                oldNotebook.isArchived,
              ),
            )
            .toJson();
      } else {
        final oldDiary = _findDiaryNote(id);
        if (oldDiary == null) throw _ActionError('找不到note 条目：$id');
        final title = _stringOrOld(args, 'title', oldDiary.content) ?? '';
        after = oldDiary
            .copyWith(
              content: _stringOrOld(args, 'content', title) ?? '',
              tags: _listOrOld(args, 'tags', oldDiary.tags),
              isArchived: _boolOrOld(args, 'isArchived', oldDiary.isArchived),
            )
            .toJson();
      }
    }
    final changedFields = <String, dynamic>{};
    for (final key in {...before.keys, ...after.keys}) {
      if (key == 'updatedAt') continue;
      if (!_sameJson(before[key], after[key])) {
        changedFields[key] = {'before': before[key], 'after': after[key]};
      }
    }
    return {
      'action': 'update_item',
      'type': type,
      'id': id,
      'title': _titleFromSnapshot(type, after),
      'changedFields': _safeJson(changedFields),
    };
  }

  Map<String, dynamic> _previewArchiveItem(Map<String, dynamic> args) {
    _checkKeys(args, {'type', 'id', 'archived'});
    final type = _requiredEnum(args, 'type', const ['todo', 'event', 'note']);
    final id = _requiredString(args, 'id');
    final archived = _optionalBool(args, 'archived') ?? true;
    final before = _captureItem(type, id);
    if (before == null) throw _ActionError('找不到$type 条目：$id');
    return {
      'action': 'archive_item',
      'type': type,
      'id': id,
      'title': _titleFromSnapshot(type, before),
      'archived': archived,
    };
  }

  Map<String, dynamic> _previewCreateReminder(Map<String, dynamic> args) {
    _checkKeys(args, {
      'title',
      'targetType',
      'targetId',
      'anchorTime',
      'advanceMinutes',
      'scheduleType',
      'scheduleInterval',
      'byDay',
      'byMonthDay',
      'endDate',
      'status',
      'disturbanceLevel',
    });
    final title = _requiredString(args, 'title');
    final targetType = _requiredEnum(args, 'targetType', const [
      'standalone',
      'todo',
      'event',
    ]);
    final targetId = _optionalString(args, 'targetId');
    _validateReminderTarget(targetType, targetId);
    final anchorTime = _date(args, 'anchorTime');
    if (anchorTime == null) throw _ActionError('提醒需要 anchorTime');
    final scheduleType =
        _optionalEnum(args, 'scheduleType', const [
          'once',
          'daily',
          'weekly',
          'monthly',
          'every_n_days',
        ]) ??
        'once';
    final rule = ReminderRule(
      title: title,
      targetType: targetType,
      targetId: targetType == 'standalone' ? null : targetId,
      anchorTime: anchorTime,
      advanceMinutes: _advanceList(args, 'advanceMinutes') ?? const [0],
      scheduleType: scheduleType,
      scheduleInterval:
          _optionalInt(args, 'scheduleInterval', min: 1, max: 365) ?? 1,
      byDay: _dayList(args, 'byDay'),
      byMonthDay: _monthDayList(args, 'byMonthDay'),
      endDate: _date(args, 'endDate'),
      status:
          _optionalEnum(args, 'status', const [
            'active',
            'paused',
            'archived',
          ]) ??
          'active',
      disturbanceLevel:
          _optionalEnum(args, 'disturbanceLevel', const ['normal', 'silent']) ??
          'normal',
      note: '自定义提醒',
    );
    _validateReminderShape(rule);
    return {
      'action': 'create_reminder',
      'type': 'reminder',
      'title': title,
      'fields': _safeJson(args),
    };
  }

  Map<String, dynamic> _previewUpdateReminder(Map<String, dynamic> args) {
    _checkKeys(args, {
      'id',
      'title',
      'targetType',
      'targetId',
      'anchorTime',
      'advanceMinutes',
      'scheduleType',
      'scheduleInterval',
      'byDay',
      'byMonthDay',
      'endDate',
      'status',
      'disturbanceLevel',
    });
    final id = _requiredString(args, 'id');
    final old = _findReminder(id);
    if (old == null) throw _ActionError('找不到提醒：$id');
    final targetType = _enumOrOld(args, 'targetType', old.targetType, const [
      'standalone',
      'todo',
      'event',
    ]);
    final targetId = args.containsKey('targetId')
        ? _optionalString(args, 'targetId')
        : old.targetId;
    final effectiveTargetId = targetType == 'standalone' ? null : targetId;
    _validateReminderTarget(targetType, effectiveTargetId);
    if (args.containsKey('anchorTime') && args['anchorTime'] == null) {
      throw _ActionError('提醒 anchorTime 不能清空；如需停止提醒请使用 archive_reminder');
    }
    final updated = old.copyWith(
      title: _optionalRequiredString(args, 'title', old.title),
      targetType: targetType,
      targetId: effectiveTargetId,
      clearTargetId:
          targetType == 'standalone' ||
          (args.containsKey('targetId') && args['targetId'] == null),
      anchorTime: _dateOrOld(args, 'anchorTime', old.anchorTime),
      advanceMinutes: args.containsKey('advanceMinutes')
          ? (_advanceList(args, 'advanceMinutes') ?? const [])
          : old.advanceMinutes,
      scheduleType: _enumOrOld(args, 'scheduleType', old.scheduleType, const [
        'once',
        'daily',
        'weekly',
        'monthly',
        'every_n_days',
      ]),
      scheduleInterval:
          _intOrOld(
            args,
            'scheduleInterval',
            old.scheduleInterval,
            min: 1,
            max: 365,
          ) ??
          1,
      byDay: _dayList(args, 'byDay'),
      clearByDay: args.containsKey('byDay') && args['byDay'] == null,
      byMonthDay: _monthDayList(args, 'byMonthDay'),
      clearByMonthDay:
          args.containsKey('byMonthDay') && args['byMonthDay'] == null,
      endDate: _dateOrOld(args, 'endDate', old.endDate),
      clearEndDate: args.containsKey('endDate') && args['endDate'] == null,
      status: _enumOrOld(args, 'status', old.status, const [
        'active',
        'paused',
        'archived',
      ]),
      disturbanceLevel: args.containsKey('disturbanceLevel')
          ? (_optionalEnum(args, 'disturbanceLevel', const [
                  'normal',
                  'silent',
                ]) ??
                'normal')
          : old.disturbanceLevel,
    );
    _validateReminderShape(updated, requireAnchor: false);
    final before = old.toJson();
    final after = updated.toJson();
    final changedFields = <String, dynamic>{};
    for (final key in {...before.keys, ...after.keys}) {
      if (key == 'updatedAt') continue;
      if (!_sameJson(before[key], after[key])) {
        changedFields[key] = {'before': before[key], 'after': after[key]};
      }
    }
    return {
      'action': 'update_reminder',
      'type': 'reminder',
      'id': id,
      'title': updated.title,
      'changedFields': _safeJson(changedFields),
    };
  }

  Map<String, dynamic> _previewArchiveReminder(Map<String, dynamic> args) {
    _checkKeys(args, {'id', 'archived'});
    final id = _requiredString(args, 'id');
    final old = _findReminder(id);
    if (old == null) throw _ActionError('找不到提醒：$id');
    final archived = _optionalBool(args, 'archived') ?? true;
    return {
      'action': 'archive_reminder',
      'type': 'reminder',
      'id': id,
      'title': old.title,
      'archived': archived,
    };
  }

  Future<Map<String, dynamic>> _undo(String changeId) async {
    final changes = ChangeLogService.readAll(_repo.settingsBox);
    final index = changes.indexWhere((change) => change.changeId == changeId);
    if (index == -1) return _failure('找不到可撤销的改动：$changeId');
    final change = changes[index];
    if (change.undone) return _failure('这项改动已经撤销');
    final records = change.records.map((r) => r.toJson()).toList();
    if (records.isEmpty) {
      return _failure('改动记录不完整，无法安全撤销');
    }

    // Check every affected record before writing anything. This is what
    // prevents an undo from overwriting a later manual UI edit.
    for (final record in records) {
      final current = _captureRecord(record);
      final after = _nullableMap(record['after']);
      if (!_sameJson(current, after)) {
        return _failure('撤销已停止：相关内容后来被手动修改了');
      }
    }

    // Restore the primary record first, then related reminder records. The
    // existing todo notifier may synchronize automatic rules during restore;
    // applying the captured reminder records afterwards makes the inverse
    // operation exact.
    for (final record in records) {
      await _restoreRecord(record);
    }
    await _flushDataBoxes();
    await ChangeLogService.markUndone(
      settingsBox: _repo.settingsBox,
      changeId: changeId,
    );
    return _success(changeId: changeId, summary: '已撤销：${change.summary}');
  }

  Future<Map<String, dynamic>> _enqueue(
    Future<Map<String, dynamic>> Function() action,
  ) {
    final completer = Completer<Map<String, dynamic>>();
    final previous = _operationTail;
    _operationTail = previous.catchError((_) {}).then<void>((_) async {
      try {
        completer.complete(await action());
      } on _ActionError catch (error) {
        completer.complete(_failure(error.message));
      } catch (_) {
        if (!completer.isCompleted) {
          completer.complete(_failure('操作失败，请稍后重试'));
        }
      }
    });
    return completer.future;
  }

  Map<String, dynamic> _listItems(Map<String, dynamic> args) {
    _checkKeys(args, {
      'type',
      'query',
      'status',
      'includeArchived',
      'summaryOnly',
      'offset',
      'limit',
    });
    final type = _optionalEnum(args, 'type', const ['todo', 'event', 'note']);
    final query = _optionalString(args, 'query')?.toLowerCase();
    final status = _optionalEnum(args, 'status', const [
      'active',
      'completed',
      'upcoming',
      'overdue',
      'archived',
    ]);
    final includeArchived = _optionalBool(args, 'includeArchived') ?? false;
    final summaryOnly = _optionalBool(args, 'summaryOnly') ?? false;
    final offset = _optionalInt(args, 'offset', min: 0, max: 1000000) ?? 0;
    final limit = _optionalInt(args, 'limit', min: 1, max: 100) ?? 50;
    final items = <Map<String, dynamic>>[];

    if (type == null || type == 'todo') {
      for (final todo in ref.read(todoListProvider)) {
        final item = _todoMap(todo);
        if (_matchesItem(item, type, query, status, includeArchived)) {
          items.add(item);
        }
      }
    }
    if (type == null || type == 'event') {
      for (final event in ref.read(allEntriesProvider)) {
        if (event.category != 'event') continue;
        final item = _eventMap(event);
        if (_matchesItem(item, type, query, status, includeArchived)) {
          items.add(item);
        }
      }
    }
    if (type == null || type == 'note') {
      for (final note in ref.read(notebookListProvider)) {
        final item = _noteMap(note);
        if (_matchesItem(item, type, query, status, includeArchived)) {
          items.add(item);
        }
      }
      // Diary-backed notes can exist in old workspaces. Keep them addressable
      // through the same note tools until the user promotes them in the UI.
      for (final note in ref.read(allEntriesProvider)) {
        if (note.category != 'note') continue;
        final item = _diaryNoteMap(note);
        if (_matchesItem(item, type, query, status, includeArchived)) {
          items.add(item);
        }
      }
    }
    items.sort(
      (left, right) => (right['updatedAt'] ?? right['createdAt'] ?? '')
          .toString()
          .compareTo((left['updatedAt'] ?? left['createdAt'] ?? '').toString()),
    );
    final page = items
        .skip(offset)
        .take(limit)
        .map((item) => summaryOnly ? _summaryItem(item) : item)
        .toList();
    final nextOffset = offset + page.length < items.length
        ? offset + page.length
        : null;
    return {
      'items': page,
      'total': items.length,
      'offset': offset,
      'limit': limit,
      'hasMore': nextOffset != null,
      'nextOffset': nextOffset,
    };
  }

  Map<String, dynamic> _queryAgenda(Map<String, dynamic> args) {
    _checkKeys(args, {'startDate', 'endDate', 'offset', 'limit'});
    final startDate = _requiredDate(args, 'startDate');
    final endDate = _requiredDate(args, 'endDate');
    final offset = _optionalInt(args, 'offset', min: 0, max: 1000000) ?? 0;
    final limit = _optionalInt(args, 'limit', min: 1, max: 30) ?? 15;
    if (!endDate.isAfter(startDate)) {
      throw _ActionError('endDate 必须晚于 startDate');
    }
    if (endDate.difference(startDate) > const Duration(days: 62)) {
      throw _ActionError('日期范围不能超过 62 天');
    }
    try {
      return AgendaQueryService.query(
        startDate: startDate,
        endDate: endDate,
        events: ref.read(allEntriesProvider),
        todos: ref.read(todoListProvider),
        rules: ref.read(reminderRuleProvider),
        offset: offset,
        limit: limit,
      );
    } on ArgumentError catch (error) {
      throw _ActionError(error.message?.toString() ?? '日期范围无效');
    }
  }

  Map<String, dynamic> _queryNextClass(Map<String, dynamic> args) {
    _checkKeys(args, const {});
    return AgendaQueryService.queryNextClass(
      now: ref.read(currentTimeProvider),
      events: ref.read(allEntriesProvider),
      rules: ref.read(reminderRuleProvider),
    );
  }

  Map<String, dynamic> _getItem(Map<String, dynamic> args) {
    _checkKeys(args, {'type', 'id'});
    final type = _requiredEnum(args, 'type', const ['todo', 'event', 'note']);
    final id = _requiredString(args, 'id');
    final item = _captureItem(type, id);
    if (item == null) throw _ActionError('找不到$type 条目：$id');
    return _publicItemFromSnapshot(type, item);
  }

  Future<Map<String, dynamic>> _createItem(Map<String, dynamic> args) async {
    _requireType(args, 'create_item');
    final type = _requiredEnum(args, 'type', const ['todo', 'event', 'note']);
    final allowed = switch (type) {
      'todo' => {
        'type',
        'title',
        'category',
        'subNotes',
        'progress',
        'nextStep',
        'resources',
        'priority',
        'taskKind',
        'opensAt',
        'scheduledAt',
        'attentionDate',
        'deadline',
        'tags',
        'isCompleted',
        'isArchived',
      },
      'event' => {
        'type',
        'title',
        'content',
        'eventTime',
        'durationMinutes',
        'location',
        'tags',
        'isCompleted',
        'isArchived',
      },
      _ => {'type', 'title', 'content', 'tags', 'isArchived'},
    };
    _checkKeys(args, allowed);

    final beforeRelated = <Map<String, dynamic>>[];
    String id;
    if (type == 'todo') {
      final title = _requiredString(args, 'title');
      final taskKind = _taskKind(args['taskKind']);
      final opensAt = _date(args, 'opensAt');
      final scheduledAt = _date(args, 'scheduledAt');
      final attentionDate = _date(args, 'attentionDate');
      final deadline = _date(args, 'deadline');
      final category = _optionalString(args, 'category') ?? 'general';
      final priority =
          _optionalEnum(args, 'priority', const ['A', 'B', 'C']) ?? 'B';
      final tags = _stringList(args, 'tags') ?? const <String>[];
      final completed = _optionalBool(args, 'isCompleted');
      final archived = _optionalBool(args, 'isArchived');
      final subNotes = _stringList(args, 'subNotes');
      final validation = TodoTask(
        id: 'validation',
        title: title,
        createdAt: DateTime.now(),
        taskKind: taskKind,
        opensAt: opensAt,
        scheduledAt: scheduledAt,
        attentionDate: attentionDate,
        deadline: deadline,
      ).validationMessage;
      if (validation != null) throw _ActionError(validation);
      final notifier = ref.read(todoListProvider.notifier);
      final todo = notifier.addTodo(
        title,
        category: category,
        priority: priority,
        taskKind: taskKind,
        opensAt: opensAt,
        scheduledAt: scheduledAt,
        attentionDate: attentionDate,
        deadline: deadline,
        tags: tags,
      );
      var created = todo;
      if (completed != null ||
          archived != null ||
          subNotes != null ||
          args.keys.any(const ['progress', 'nextStep', 'resources'].contains)) {
        created = todo.copyWith(
          isCompleted: completed,
          isArchived: archived,
          subNotes: subNotes,
          context: _progressContext(args, todo.context),
        );
        notifier.updateTodo(created);
      }
      id = created.id;
    } else if (type == 'event') {
      final title =
          _optionalString(args, 'title') ?? _optionalString(args, 'content');
      if (title == null || title.trim().isEmpty) {
        throw _ActionError('event 需要非空 title');
      }
      final eventTime = _date(args, 'eventTime');
      if (eventTime == null) throw _ActionError('event 需要 eventTime');
      final duration = _optionalInt(args, 'durationMinutes', min: 1, max: 1440);
      final location = _optionalString(args, 'location');
      final tags = _stringList(args, 'tags');
      final completed = _optionalBool(args, 'isCompleted');
      final archived = _optionalBool(args, 'isArchived');
      final event = ref
          .read(allEntriesProvider.notifier)
          .addEvent(
            title,
            eventTime,
            location: location,
            durationMinutes: duration,
          );
      if (event == null) throw _ActionError('事件创建失败');
      var created = event;
      if (tags != null || completed != null || archived != null) {
        created = event.copyWith(
          tags: tags,
          isCompleted: completed,
          isArchived: archived,
        );
        ref.read(allEntriesProvider.notifier).editEntryFull(created);
      }
      id = created.id;
    } else {
      final title = _optionalString(args, 'title') ?? '';
      final content = _optionalString(args, 'content') ?? '';
      if (title.trim().isEmpty && content.trim().isEmpty) {
        throw _ActionError('note 至少需要 title 或 content');
      }
      final note = NotebookEntry(
        title: title,
        content: content,
        tags: _stringList(args, 'tags') ?? const [],
        isArchived: _optionalBool(args, 'isArchived') ?? false,
      );
      ref.read(notebookListProvider.notifier).addNote(note);
      id = note.id;
    }

    final after = _captureItem(type, id);
    if (after == null) throw _ActionError('创建后无法读取真实条目：$id');
    final records = _buildRecords(
      resource: 'item',
      type: type,
      id: id,
      before: null,
      after: after,
      relatedBefore: beforeRelated,
      relatedAfter: _captureRelatedReminders(type, id),
    );
    await _flushDataBoxes();
    final changeId = await _commitChange(
      operation: 'create',
      type: type,
      id: id,
      before: null,
      after: after,
      records: records,
      summary: '创建$type：${_titleFromSnapshot(type, after)}',
    );
    return _success(
      data: _itemResultData(type, after, id),
      changeId: changeId,
      summary: _itemMutationSummary(
        operation: '创建',
        type: type,
        id: id,
        title: _titleFromSnapshot(type, after),
      ),
    );
  }

  Future<Map<String, dynamic>> _updateItem(Map<String, dynamic> args) async {
    _requireType(args, 'update_item');
    final type = _requiredEnum(args, 'type', const ['todo', 'event', 'note']);
    final id = _requiredString(args, 'id');
    // Keep this whitelist in step with visible editors. Planner-only fields
    // (estimatedMinutes/monthVisibility/attentionConfirmed) and notebook
    // folders are persisted, but have no manual editor and therefore stay
    // unchanged when an action updates the record.
    final allowed = <String>{'type', 'id'};
    allowed.addAll(switch (type) {
      'todo' => {
        'title',
        'category',
        'subNotes',
        'progress',
        'nextStep',
        'resources',
        'priority',
        'taskKind',
        'opensAt',
        'scheduledAt',
        'attentionDate',
        'deadline',
        'tags',
        'isCompleted',
        'isArchived',
      },
      'event' => {
        'title',
        'content',
        'eventTime',
        'durationMinutes',
        'location',
        'tags',
        'isCompleted',
        'isArchived',
      },
      _ => {'title', 'content', 'tags', 'isArchived'},
    });
    _checkKeys(args, allowed);
    final before = _captureItem(type, id);
    if (before == null) throw _ActionError('找不到$type 条目：$id');
    final relatedBefore = _captureRelatedReminders(type, id);

    if (type == 'todo') {
      final old = TodoTask.fromJson(before);
      final taskKindWasProvided = args.containsKey('taskKind');
      final nextTaskKind = taskKindWasProvided && args['taskKind'] == null
          ? TaskKind.ordinary
          : _optionalTaskKind(args, 'taskKind', old.taskKind);
      final taskKindChanged =
          taskKindWasProvided && nextTaskKind != old.taskKind;
      final attentionDateWasProvided = args.containsKey('attentionDate');
      final parsedAttentionDate = _dateOrOld(
        args,
        'attentionDate',
        old.attentionDate,
      );
      // The form clears the old attention date when the task kind changes,
      // then confirms it only after a new date is selected. If both fields
      // arrive in one tool call, the explicit date is the final user intent.
      final clearAttentionDateForKindChange =
          taskKindChanged && !attentionDateWasProvided;
      final nextAttentionDate = clearAttentionDateForKindChange
          ? null
          : parsedAttentionDate;
      final nextAttentionConfirmed = attentionDateWasProvided
          ? nextAttentionDate != null
          : taskKindChanged
          ? nextTaskKind != TaskKind.preparation
          : old.attentionConfirmed;
      final updated = old.copyWith(
        title: _optionalRequiredString(args, 'title', old.title),
        category: args.containsKey('category')
            ? (_optionalString(args, 'category') ?? 'general')
            : old.category,
        subNotes: _listOrOld(args, 'subNotes', old.subNotes),
        context: _progressContext(args, old.context),
        priority: args.containsKey('priority')
            ? (_optionalEnum(args, 'priority', const ['A', 'B', 'C']) ?? 'B')
            : old.priority,
        taskKind: nextTaskKind,
        opensAt: _dateOrOld(args, 'opensAt', old.opensAt),
        clearOpensAt: args.containsKey('opensAt') && args['opensAt'] == null,
        scheduledAt: _dateOrOld(args, 'scheduledAt', old.scheduledAt),
        clearScheduledAt:
            args.containsKey('scheduledAt') && args['scheduledAt'] == null,
        attentionDate: nextAttentionDate,
        clearAttentionDate:
            clearAttentionDateForKindChange ||
            (attentionDateWasProvided && args['attentionDate'] == null),
        attentionConfirmed: nextAttentionConfirmed,
        deadline: _dateOrOld(args, 'deadline', old.deadline),
        clearDeadline: args.containsKey('deadline') && args['deadline'] == null,
        tags: _listOrOld(args, 'tags', old.tags),
        isCompleted: _boolOrOld(args, 'isCompleted', old.isCompleted),
        isArchived: _boolOrOld(args, 'isArchived', old.isArchived),
      );
      final validation = updated.validationMessage;
      final statusOnly = args.keys.every(
        const {'type', 'id', 'isCompleted', 'isArchived'}.contains,
      );
      if (validation != null && !statusOnly) throw _ActionError(validation);
      ref.read(todoListProvider.notifier).updateTodo(updated);
    } else if (type == 'event') {
      final old = DiaryEntry.fromJson(before);
      if (args.containsKey('eventTime') && args['eventTime'] == null) {
        throw _ActionError('事件 eventTime 不能清空；如需移出日程请使用待办或草稿入口');
      }
      final title = _optionalRequiredString(
        args,
        'title',
        _optionalRequiredString(args, 'content', old.content),
      );
      final duration = _intOrOld(
        args,
        'durationMinutes',
        old.durationMinutes,
        min: 1,
        max: 1440,
      );
      final updated = old.copyWith(
        content: title,
        eventTime: _dateOrOld(args, 'eventTime', old.eventTime),
        clearEventTime:
            args.containsKey('eventTime') && args['eventTime'] == null,
        durationMinutes: duration,
        clearDurationMinutes:
            args.containsKey('durationMinutes') &&
            args['durationMinutes'] == null,
        location: _stringOrOld(args, 'location', old.location),
        clearLocation: args.containsKey('location') && args['location'] == null,
        tags: _listOrOld(args, 'tags', old.tags),
        isCompleted: _boolOrOld(args, 'isCompleted', old.isCompleted),
        isArchived: _boolOrOld(args, 'isArchived', old.isArchived),
      );
      ref.read(allEntriesProvider.notifier).editEntryFull(updated);
      if (args.containsKey('eventTime')) {
        _syncEventTimeForAutomaticRules(id, updated.eventTime);
      }
    } else {
      final oldNotebook = _findNotebook(id);
      if (oldNotebook != null) {
        final title = _stringOrOld(args, 'title', oldNotebook.title) ?? '';
        final content =
            _stringOrOld(args, 'content', oldNotebook.content) ?? '';
        if (title.trim().isEmpty && content.trim().isEmpty) {
          throw _ActionError('note 至少需要 title 或 content');
        }
        ref
            .read(notebookListProvider.notifier)
            .updateNote(
              oldNotebook.copyWith(
                title: title,
                content: content,
                tags: _listOrOld(args, 'tags', oldNotebook.tags),
                isArchived: _boolOrOld(
                  args,
                  'isArchived',
                  oldNotebook.isArchived,
                ),
              ),
            );
      } else {
        final oldDiary = _findDiaryNote(id);
        if (oldDiary == null) throw _ActionError('找不到note 条目：$id');
        final title = _stringOrOld(args, 'title', oldDiary.content) ?? '';
        final updated = oldDiary.copyWith(
          content: _stringOrOld(args, 'content', title) ?? '',
          tags: _listOrOld(args, 'tags', oldDiary.tags),
          isArchived: _boolOrOld(args, 'isArchived', oldDiary.isArchived),
        );
        ref.read(allEntriesProvider.notifier).editEntryFull(updated);
      }
    }

    final after = _captureItem(type, id);
    if (after == null) throw _ActionError('修改后无法读取真实条目：$id');
    final records = _buildRecords(
      resource: 'item',
      type: type,
      id: id,
      before: before,
      after: after,
      relatedBefore: relatedBefore,
      relatedAfter: _captureRelatedReminders(type, id),
    );
    await _flushDataBoxes();
    if (records.isEmpty) {
      return _success(
        data: _itemResultData(type, after, id),
        summary: '没有需要修改的内容',
      );
    }
    final changeId = await _commitChange(
      operation: 'update',
      type: type,
      id: id,
      before: before,
      after: after,
      records: records,
      summary: '修改$type：${_titleFromSnapshot(type, after)}',
    );
    return _success(
      data: _itemResultData(type, after, id),
      changeId: changeId,
      summary: _itemMutationSummary(
        operation: '修改',
        type: type,
        id: id,
        title: _titleFromSnapshot(type, after),
      ),
    );
  }

  TaskContext _progressContext(Map<String, dynamic> args, TaskContext old) {
    if (!args.keys.any(const ['progress', 'nextStep', 'resources'].contains)) {
      return old;
    }
    return old.copyWith(
      progress: args.containsKey('progress')
          ? (_optionalString(args, 'progress') ?? '')
          : old.progress,
      nextStep: args.containsKey('nextStep')
          ? (_optionalString(args, 'nextStep') ?? '')
          : old.nextStep,
      resources: args.containsKey('resources')
          ? (_stringList(args, 'resources') ?? [])
          : old.resources,
      progressUpdatedAt: DateTime.now(),
    );
  }

  Future<Map<String, dynamic>> _archiveItem(Map<String, dynamic> args) async {
    _checkKeys(args, {'type', 'id', 'archived'});
    final type = _requiredEnum(args, 'type', const ['todo', 'event', 'note']);
    final id = _requiredString(args, 'id');
    final archived = _optionalBool(args, 'archived') ?? true;
    final before = _captureItem(type, id);
    if (before == null) throw _ActionError('找不到$type 条目：$id');
    final relatedBefore = _captureRelatedReminders(type, id);
    if (type == 'todo') {
      ref.read(todoListProvider.notifier).archiveTodo(id, archived: archived);
    } else if (type == 'event') {
      ref
          .read(allEntriesProvider.notifier)
          .archiveEntry(id, archived: archived);
    } else if (_findNotebook(id) != null) {
      ref
          .read(notebookListProvider.notifier)
          .archiveNote(id, archived: archived);
    } else {
      ref
          .read(allEntriesProvider.notifier)
          .archiveEntry(id, archived: archived);
    }
    final after = _captureItem(type, id);
    if (after == null) throw _ActionError('归档后无法读取真实条目：$id');
    final records = _buildRecords(
      resource: 'item',
      type: type,
      id: id,
      before: before,
      after: after,
      relatedBefore: relatedBefore,
      relatedAfter: _captureRelatedReminders(type, id),
    );
    await _flushDataBoxes();
    if (records.isEmpty) {
      return _success(
        data: _publicItemFromSnapshot(type, after),
        summary: archived ? '条目已经归档' : '条目已经恢复',
      );
    }
    final changeId = await _commitChange(
      operation: archived ? 'archive' : 'restore',
      type: type,
      id: id,
      before: before,
      after: after,
      records: records,
      summary: archived
          ? '归档$type：${_titleFromSnapshot(type, after)}'
          : '恢复$type',
    );
    return _success(
      data: _publicItemFromSnapshot(type, after),
      changeId: changeId,
      summary: archived ? '已归档条目' : '已恢复条目',
    );
  }

  Map<String, dynamic> _listReminders(Map<String, dynamic> args) {
    _checkKeys(args, {
      'targetType',
      'targetId',
      'status',
      'includeArchived',
      'offset',
      'limit',
    });
    final targetType = _optionalEnum(args, 'targetType', const [
      'standalone',
      'todo',
      'event',
    ]);
    final targetId = _optionalString(args, 'targetId');
    final status = _optionalEnum(args, 'status', const [
      'active',
      'paused',
      'archived',
    ]);
    final includeArchived = _optionalBool(args, 'includeArchived') ?? false;
    final offset = _optionalInt(args, 'offset', min: 0, max: 1000000) ?? 0;
    final limit = _optionalInt(args, 'limit', min: 1, max: 100) ?? 50;
    final result = <Map<String, dynamic>>[];
    for (final rule in ref.read(reminderRuleProvider)) {
      if (rule.status == 'disabled') continue;
      if (targetType != null && rule.targetType != targetType) continue;
      if (targetId != null && rule.targetId != targetId) continue;
      if (!includeArchived &&
          status != 'archived' &&
          rule.status == 'archived') {
        continue;
      }
      if (status != null && rule.status != status) continue;
      result.add(_reminderMap(rule));
    }
    result.sort(
      (a, b) => (a['anchorTime'] ?? a['createdAt'] ?? '').toString().compareTo(
        (b['anchorTime'] ?? b['createdAt'] ?? '').toString(),
      ),
    );
    final page = result.skip(offset).take(limit).toList();
    final nextOffset = offset + page.length < result.length
        ? offset + page.length
        : null;
    return {
      'items': page,
      'total': result.length,
      'offset': offset,
      'limit': limit,
      'hasMore': nextOffset != null,
      'nextOffset': nextOffset,
    };
  }

  Future<Map<String, dynamic>> _createReminder(
    Map<String, dynamic> args,
  ) async {
    _checkKeys(args, {
      'title',
      'targetType',
      'targetId',
      'anchorTime',
      'advanceMinutes',
      'scheduleType',
      'scheduleInterval',
      'byDay',
      'byMonthDay',
      'endDate',
      'status',
      'disturbanceLevel',
    });
    final title = _requiredString(args, 'title');
    final targetType = _requiredEnum(args, 'targetType', const [
      'standalone',
      'todo',
      'event',
    ]);
    final targetId = _optionalString(args, 'targetId');
    _validateReminderTarget(targetType, targetId);
    final anchorTime = _date(args, 'anchorTime');
    if (anchorTime == null) throw _ActionError('提醒需要 anchorTime');
    final scheduleType =
        _optionalEnum(args, 'scheduleType', const [
          'once',
          'daily',
          'weekly',
          'monthly',
          'every_n_days',
        ]) ??
        'once';
    final rule = ReminderRule(
      title: title,
      targetType: targetType,
      targetId: targetType == 'standalone' ? null : targetId,
      anchorTime: anchorTime,
      advanceMinutes: _advanceList(args, 'advanceMinutes') ?? const [0],
      scheduleType: scheduleType,
      scheduleInterval:
          _optionalInt(args, 'scheduleInterval', min: 1, max: 365) ?? 1,
      byDay: _dayList(args, 'byDay'),
      byMonthDay: _monthDayList(args, 'byMonthDay'),
      endDate: _date(args, 'endDate'),
      status:
          _optionalEnum(args, 'status', const [
            'active',
            'paused',
            'archived',
          ]) ??
          'active',
      disturbanceLevel:
          _optionalEnum(args, 'disturbanceLevel', const ['normal', 'silent']) ??
          'normal',
      note: '自定义提醒',
    );
    _validateReminderShape(rule);
    ref.read(reminderRuleProvider.notifier).addRule(rule);
    final after = _captureReminder(rule.id);
    if (after == null) throw _ActionError('创建后无法读取真实提醒：${rule.id}');
    final records = _buildRecords(
      resource: 'reminder',
      type: 'reminder',
      id: rule.id,
      before: null,
      after: after,
    );
    await _flushDataBoxes();
    final changeId = await _commitChange(
      operation: 'create',
      type: 'reminder',
      id: rule.id,
      before: null,
      after: after,
      records: records,
      summary: '创建提醒：${rule.title}',
    );
    return _success(
      data: _reminderMap(ReminderRule.fromJson(after)),
      changeId: changeId,
      summary: '已新增提醒',
    );
  }

  Future<Map<String, dynamic>> _updateReminder(
    Map<String, dynamic> args,
  ) async {
    _checkKeys(args, {
      'id',
      'title',
      'targetType',
      'targetId',
      'anchorTime',
      'advanceMinutes',
      'scheduleType',
      'scheduleInterval',
      'byDay',
      'byMonthDay',
      'endDate',
      'status',
      'disturbanceLevel',
    });
    final id = _requiredString(args, 'id');
    final old = _findReminder(id);
    if (old == null) throw _ActionError('找不到提醒：$id');
    final targetType = _enumOrOld(args, 'targetType', old.targetType, const [
      'standalone',
      'todo',
      'event',
    ]);
    final targetId = args.containsKey('targetId')
        ? _optionalString(args, 'targetId')
        : old.targetId;
    final effectiveTargetId = targetType == 'standalone' ? null : targetId;
    _validateReminderTarget(targetType, effectiveTargetId);
    if (args.containsKey('anchorTime') && args['anchorTime'] == null) {
      throw _ActionError('提醒 anchorTime 不能清空；如需停止提醒请使用 archive_reminder');
    }
    final becomesCustom =
        old.scheduleType == 'once' &&
        old.note != '自定义提醒' &&
        (args.containsKey('anchorTime') ||
            args.containsKey('targetType') ||
            args.containsKey('targetId'));
    final updated = old.copyWith(
      title: _optionalRequiredString(args, 'title', old.title),
      targetType: targetType,
      targetId: effectiveTargetId,
      clearTargetId:
          targetType == 'standalone' ||
          (args.containsKey('targetId') && args['targetId'] == null),
      anchorTime: _dateOrOld(args, 'anchorTime', old.anchorTime),
      clearAnchorTime:
          args.containsKey('anchorTime') && args['anchorTime'] == null,
      advanceMinutes: args.containsKey('advanceMinutes')
          ? (_advanceList(args, 'advanceMinutes') ?? const [])
          : old.advanceMinutes,
      scheduleType: _enumOrOld(args, 'scheduleType', old.scheduleType, const [
        'once',
        'daily',
        'weekly',
        'monthly',
        'every_n_days',
      ]),
      scheduleInterval:
          _intOrOld(
            args,
            'scheduleInterval',
            old.scheduleInterval,
            min: 1,
            max: 365,
          ) ??
          1,
      byDay: _dayList(args, 'byDay'),
      clearByDay: args.containsKey('byDay') && args['byDay'] == null,
      byMonthDay: _monthDayList(args, 'byMonthDay'),
      clearByMonthDay:
          args.containsKey('byMonthDay') && args['byMonthDay'] == null,
      endDate: _dateOrOld(args, 'endDate', old.endDate),
      clearEndDate: args.containsKey('endDate') && args['endDate'] == null,
      status: _enumOrOld(args, 'status', old.status, const [
        'active',
        'paused',
        'archived',
      ]),
      disturbanceLevel: args.containsKey('disturbanceLevel')
          ? (_optionalEnum(args, 'disturbanceLevel', const [
                  'normal',
                  'silent',
                ]) ??
                'normal')
          : old.disturbanceLevel,
      note: becomesCustom ? '自定义提醒' : old.note,
    );
    _validateReminderShape(updated, requireAnchor: false);
    final before = old.toJson();
    ref.read(reminderRuleProvider.notifier).updateRule(updated);
    final after = _captureReminder(id);
    if (after == null) throw _ActionError('修改后无法读取真实提醒：$id');
    final records = _buildRecords(
      resource: 'reminder',
      type: 'reminder',
      id: id,
      before: before,
      after: after,
    );
    await _flushDataBoxes();
    if (records.isEmpty) {
      return _success(data: _reminderMap(updated), summary: '没有需要修改的内容');
    }
    final changeId = await _commitChange(
      operation: 'update',
      type: 'reminder',
      id: id,
      before: before,
      after: after,
      records: records,
      summary: '修改提醒：${updated.title}',
    );
    return _success(
      data: _reminderMap(ReminderRule.fromJson(after)),
      changeId: changeId,
      summary: '已修改提醒',
    );
  }

  Future<Map<String, dynamic>> _archiveReminder(
    Map<String, dynamic> args,
  ) async {
    _checkKeys(args, {'id', 'archived'});
    final id = _requiredString(args, 'id');
    final old = _findReminder(id);
    if (old == null) throw _ActionError('找不到提醒：$id');
    final archived = _optionalBool(args, 'archived') ?? true;
    final updated = old.copyWith(status: archived ? 'archived' : 'active');
    ref.read(reminderRuleProvider.notifier).updateRule(updated);
    final after = _captureReminder(id);
    if (after == null) throw _ActionError('归档后无法读取真实提醒：$id');
    final before = old.toJson();
    final records = _buildRecords(
      resource: 'reminder',
      type: 'reminder',
      id: id,
      before: before,
      after: after,
    );
    await _flushDataBoxes();
    if (records.isEmpty) {
      return _success(
        data: _reminderMap(updated),
        summary: archived ? '提醒已经归档' : '提醒已经恢复',
      );
    }
    final changeId = await _commitChange(
      operation: archived ? 'archive' : 'restore',
      type: 'reminder',
      id: id,
      before: before,
      after: after,
      records: records,
      summary: archived ? '归档提醒：${old.title}' : '恢复提醒：${old.title}',
    );
    return _success(
      data: _reminderMap(ReminderRule.fromJson(after)),
      changeId: changeId,
      summary: archived ? '已归档提醒' : '已恢复提醒',
    );
  }

  List<Map<String, dynamic>> _publicChanges(Map<String, dynamic> args) {
    _checkKeys(args, {'limit', 'source'});
    final limit = _optionalInt(args, 'limit', min: 1, max: 100) ?? 20;
    final source = _optionalEnum(args, 'source', [
      'all',
      ...ChangeSource.values.map((s) => s.wireName),
    ]);
    return ChangeLogService.list(
          settingsBox: _repo.settingsBox,
          source: source == null || source == 'all'
              ? null
              : ChangeSource.fromWire(source),
          limit: limit,
        )
        .map(
          (entry) => <String, dynamic>{
            'changeId': entry.changeId,
            'operation': entry.operation,
            'type': entry.type,
            'id': entry.id,
            'summary': entry.summary,
            'createdAt': entry.createdAt.toIso8601String(),
            'undone': entry.undone,
            'source': entry.source.wireName,
            'sourceLabel': entry.source.label,
          },
        )
        .toList();
  }

  Map<String, dynamic>? _captureRecord(Map<String, dynamic> record) {
    final snapshot =
        _nullableMap(record['after']) ?? _nullableMap(record['before']);
    final box = switch (record['type']) {
      'todo' => _repo.todoBox,
      'reminder' => _repo.reminderBox,
      'note' when snapshot?.containsKey('folder') == true => _repo.noteBox,
      _ => _repo.diaryBox,
    };
    return _nullableMap(box.get(record['id']));
  }

  Future<void> _restoreRecord(Map<String, dynamic> record) async {
    final resource = record['resource']?.toString();
    final type = record['type']?.toString();
    final id = record['id']?.toString() ?? '';
    final before = _nullableMap(record['before']);
    if (resource == 'reminder') {
      final notifier = ref.read(reminderRuleProvider.notifier);
      if (before == null) {
        final current = _findReminder(id);
        if (current != null) {
          notifier.updateRule(current.copyWith(status: 'archived'));
        }
      } else {
        final restored = ReminderRule.fromJson(before);
        if (_findReminder(id) == null) {
          notifier.addRule(restored);
        } else {
          notifier.updateRule(restored);
        }
      }
      return;
    }
    if (before == null) {
      if (type == 'todo') {
        ref.read(todoListProvider.notifier).archiveTodo(id);
      } else if (type == 'note' &&
          _nullableMap(record['after'])?.containsKey('folder') == true) {
        ref.read(notebookListProvider.notifier).archiveNote(id);
      } else {
        ref.read(allEntriesProvider.notifier).archiveEntry(id);
      }
      return;
    }
    if (type == 'todo') {
      final restored = TodoTask.fromJson(before);
      final notifier = ref.read(todoListProvider.notifier);
      if (_findTodo(id) == null) {
        notifier.restoreTodo(restored);
      } else {
        notifier.updateTodo(restored);
      }
    } else if (type == 'note' && before.containsKey('folder')) {
      final restored = NotebookEntry.fromJson(before);
      final notifier = ref.read(notebookListProvider.notifier);
      if (_findNotebook(id) == null) {
        await notifier.addNotePersisted(restored);
      } else {
        notifier.updateNote(restored);
      }
    } else {
      final restored = DiaryEntry.fromJson(before);
      final notifier = ref.read(allEntriesProvider.notifier);
      if (!ref.read(allEntriesProvider).any((entry) => entry.id == id)) {
        notifier.restoreEntry(restored);
      } else {
        notifier.editEntryFull(restored);
      }
    }
  }

  List<Map<String, dynamic>> _buildRecords({
    required String resource,
    required String type,
    required String id,
    required Map<String, dynamic>? before,
    required Map<String, dynamic>? after,
    List<Map<String, dynamic>>? relatedBefore,
    List<Map<String, dynamic>>? relatedAfter,
  }) {
    final records = <Map<String, dynamic>>[];
    if (!_sameJson(before, after)) {
      records.add({
        'resource': resource,
        'type': type,
        'id': id,
        'before': before,
        'after': after,
      });
    }
    final beforeById = <String, Map<String, dynamic>>{
      for (final value in relatedBefore ?? const <Map<String, dynamic>>[])
        value['id'].toString(): value,
    };
    final afterById = <String, Map<String, dynamic>>{
      for (final value in relatedAfter ?? const <Map<String, dynamic>>[])
        value['id'].toString(): value,
    };
    for (final reminderId in {...beforeById.keys, ...afterById.keys}) {
      final old = beforeById[reminderId];
      final current = afterById[reminderId];
      if (_sameJson(old, current)) continue;
      records.add({
        'resource': 'reminder',
        'type': 'reminder',
        'id': reminderId,
        'before': old,
        'after': current,
      });
    }
    return records;
  }

  Future<String> _commitChange({
    required String operation,
    required String type,
    required String id,
    required Map<String, dynamic>? before,
    required Map<String, dynamic>? after,
    required List<Map<String, dynamic>> records,
    required String summary,
  }) async {
    final entry = await ChangeLogService.append(
      settingsBox: _repo.settingsBox,
      source: _repo.currentActionSource ?? ChangeSource.appAi,
      operation: operation,
      type: type,
      id: id,
      before: before,
      after: after,
      records: records,
      summary: summary,
    );
    return entry.changeId;
  }

  List<Map<String, dynamic>> _captureRelatedReminders(String type, String id) {
    if (type != 'todo' && type != 'event') return const [];
    return _relatedReminderRules(
      type,
      id,
    ).map((rule) => rule.toJson()).toList();
  }

  List<ReminderRule> _relatedReminderRules(String type, String id) {
    if (type != 'todo' && type != 'event') return const [];
    return ref
        .read(reminderRuleProvider)
        .where((rule) => rule.targetType == type && rule.targetId == id)
        .toList();
  }

  List<Map<String, dynamic>> _publicRelatedReminders(String type, String id) {
    final reminders = _relatedReminderRules(
      type,
      id,
    ).map(_reminderMap).toList();
    reminders.sort(
      (left, right) =>
          (left['anchorTime'] ?? left['createdAt'] ?? '').toString().compareTo(
            (right['anchorTime'] ?? right['createdAt'] ?? '').toString(),
          ),
    );
    return reminders;
  }

  Map<String, dynamic> _itemResultData(
    String type,
    Map<String, dynamic> snapshot,
    String id,
  ) {
    final data = _publicItemFromSnapshot(type, snapshot);
    if (type == 'todo' || type == 'event') {
      data['reminders'] = _publicRelatedReminders(type, id);
    }
    return data;
  }

  String _itemMutationSummary({
    required String operation,
    required String type,
    required String id,
    required String title,
  }) {
    final itemLabel = switch (type) {
      'todo' => '待办',
      'event' => '事件',
      _ => '笔记',
    };
    final base = '$operation$itemLabel：$title';
    if (type != 'todo' && type != 'event') return base;

    final related = _relatedReminderRules(type, id);
    if (related.isEmpty) return '$base；当前没有关联提醒';
    final automaticCounts = <String, int>{};
    for (final rule in related.where((rule) => rule.note != '自定义提醒')) {
      final label = _automaticReminderLabel(rule);
      automaticCounts[label] = (automaticCounts[label] ?? 0) + 1;
    }
    if (automaticCounts.isEmpty) {
      return '$base；当前关联提醒共 ${related.length} 条（详情见 data.reminders）';
    }
    final details = automaticCounts.entries
        .map((entry) => '${entry.key}${entry.value}条')
        .join('、');
    return '$base；包含自动提醒：$details（关联提醒共 ${related.length} 条，详情见 data.reminders）';
  }

  String _automaticReminderLabel(ReminderRule rule) {
    if (rule.note == '开放提醒') return '开放';
    if (rule.targetType == 'event' && rule.scheduleType == 'once') {
      return '事件时间';
    }
    if (rule.note == '事项提醒') return '执行';
    if (rule.note == '自定义提醒') return '自定义';
    if (rule.scheduleType != 'once') return '例行';
    return '截止';
  }

  Map<String, dynamic>? _captureItem(String type, String id) {
    if (type == 'todo') {
      for (final todo in ref.read(todoListProvider)) {
        if (todo.id == id) return todo.toJson();
      }
      return null;
    }
    if (type == 'event') {
      for (final event in ref.read(allEntriesProvider)) {
        if (event.id == id && event.category == 'event') return event.toJson();
      }
      return null;
    }
    if (type == 'note') {
      final note = _findNotebook(id);
      if (note != null) return note.toJson();
      final diary = _findDiaryNote(id);
      if (diary != null) return diary.toJson();
    }
    return null;
  }

  Map<String, dynamic>? _captureReminder(String id) {
    final rule = _findReminder(id);
    return rule?.toJson();
  }

  TodoTask? _findTodo(String id) {
    for (final todo in ref.read(todoListProvider)) {
      if (todo.id == id) return todo;
    }
    return null;
  }

  DiaryEntry? _findEvent(String id) {
    for (final entry in ref.read(allEntriesProvider)) {
      if (entry.id == id && entry.category == 'event') return entry;
    }
    return null;
  }

  NotebookEntry? _findNotebook(String id) {
    for (final note in ref.read(notebookListProvider)) {
      if (note.id == id) return note;
    }
    return null;
  }

  DiaryEntry? _findDiaryNote(String id) {
    for (final entry in ref.read(allEntriesProvider)) {
      if (entry.id == id && entry.category == 'note') return entry;
    }
    return null;
  }

  ReminderRule? _findReminder(String id) {
    for (final rule in ref.read(reminderRuleProvider)) {
      if (rule.id == id) return rule;
    }
    return null;
  }

  Map<String, dynamic> _todoMap(TodoTask todo) {
    final recurring = _hasRecurringRule('todo', todo.id);
    final completionKnown =
        !recurring || !todo.isCompleted || todo.completedAt != null;
    final map = <String, dynamic>{
      ...todo.toJson(),
      'type': 'todo',
      'title': todo.title,
      'status': todo.isArchived
          ? 'archived'
          : completionKnown && todo.isCompleted
          ? 'completed'
          : switch (todo.lifecycleAt(DateTime.now())) {
              TodoLifecycle.upcoming => 'upcoming',
              TodoLifecycle.overdue => 'overdue',
              _ => 'active',
            },
      'isCompleted': completionKnown ? todo.isCompleted : null,
      'completionScope': recurring ? 'occurrence' : 'item',
    };
    if (recurring && todo.completedAt != null) {
      map['scopeDate'] = _dateString(todo.completedAt!);
    }
    if (recurring && !completionKnown) {
      map['requiresOccurrenceQuery'] = true;
    }
    return _safeMap(map);
  }

  Map<String, dynamic> _eventMap(DiaryEntry event) {
    final recurring = _hasRecurringRule('event', event.id);
    final map = <String, dynamic>{
      ...event.toJson(),
      'type': 'event',
      'title': event.content,
      'status': event.isArchived
          ? 'archived'
          : recurring
          ? 'active'
          : event.isCompleted
          ? 'completed'
          : 'active',
      // DiaryEntry predates completion timestamps. A recurring source is a
      // template, so its source bit cannot answer any one occurrence; expose
      // an unknown value instead of fabricating a timestamp or date.
      'completedAt': null,
      'isCompleted': recurring ? null : event.isCompleted,
      'completionScope': recurring ? 'template' : 'item',
      if (!recurring && event.eventTime != null)
        'scopeDate': _dateString(event.eventTime!),
      if (recurring) 'requiresOccurrenceQuery': true,
    };
    return _safeMap(map);
  }

  bool _hasRecurringRule(String targetType, String targetId) {
    return ref
        .read(reminderRuleProvider)
        .any(
          (rule) =>
              !rule.isCustomReminder &&
              rule.targetType == targetType &&
              rule.targetId == targetId &&
              _recurringSchedules.contains(rule.scheduleType),
        );
  }

  static String _dateString(DateTime value) {
    final local = value.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  static Map<String, dynamic> _summaryItem(Map<String, dynamic> item) {
    const keys = {
      'id',
      'type',
      'title',
      'name',
      'status',
      'isArchived',
      'isCompleted',
      'completedAt',
      'completionScope',
      'scopeDate',
      'requiresOccurrenceQuery',
      'deadline',
      'opensAt',
      'scheduledAt',
      'attentionDate',
      'eventTime',
      'occurrenceTime',
      'occurrenceDate',
      'endTime',
    };
    return <String, dynamic>{
      for (final key in keys)
        if (item.containsKey(key)) key: item[key],
    };
  }

  Map<String, dynamic> _noteMap(NotebookEntry note) {
    return _safeMap({
      ...note.toJson(),
      'type': 'note',
      'status': note.isArchived ? 'archived' : 'active',
    });
  }

  Map<String, dynamic> _diaryNoteMap(DiaryEntry note) {
    return _safeMap({
      ...note.toJson(),
      'type': 'note',
      'title': note.aiSummary?.trim().isNotEmpty == true
          ? note.aiSummary
          : note.content,
      'status': note.isArchived ? 'archived' : 'active',
    });
  }

  Map<String, dynamic> _reminderMap(ReminderRule rule) {
    return _safeMap({
      'id': rule.id,
      'title': rule.title,
      'targetType': rule.targetType,
      'targetId': rule.targetId,
      'anchorTime': rule.anchorTime?.toIso8601String(),
      'advanceMinutes': rule.advanceMinutes,
      'scheduleType': rule.scheduleType,
      'scheduleInterval': rule.scheduleInterval,
      'byDay': rule.byDay,
      'byMonthDay': rule.byMonthDay,
      'endDate': rule.endDate?.toIso8601String(),
      'status': rule.status,
      'disturbanceLevel': rule.disturbanceLevel,
      'createdAt': rule.createdAt.toIso8601String(),
      'updatedAt': rule.updatedAt.toIso8601String(),
      'type': 'reminder',
      'isCustomReminder': rule.note == '自定义提醒',
    });
  }

  Map<String, dynamic> _publicItemFromSnapshot(
    String type,
    Map<String, dynamic> snapshot,
  ) {
    if (type == 'todo') return _todoMap(TodoTask.fromJson(snapshot));
    if (type == 'event') return _eventMap(DiaryEntry.fromJson(snapshot));
    if (snapshot.containsKey('folder')) {
      return _noteMap(NotebookEntry.fromJson(snapshot));
    }
    return _diaryNoteMap(DiaryEntry.fromJson(snapshot));
  }

  String _titleFromSnapshot(String type, Map<String, dynamic> snapshot) {
    if (type == 'todo') return snapshot['title']?.toString() ?? '';
    if (type == 'event') return snapshot['content']?.toString() ?? '';
    return snapshot['title']?.toString() ??
        snapshot['content']?.toString() ??
        '';
  }

  bool _matchesItem(
    Map<String, dynamic> item,
    String? type,
    String? query,
    String? status,
    bool includeArchived,
  ) {
    if (type != null && item['type'] != type) return false;
    if (!includeArchived &&
        status != 'archived' &&
        item['status'] == 'archived') {
      return false;
    }
    if (status != null && item['status'] != status) return false;
    if (query != null && query.isNotEmpty) {
      final searchable = '${item['title'] ?? ''} ${item['content'] ?? ''}'
          .toLowerCase();
      if (!searchable.contains(query)) return false;
    }
    return true;
  }

  void _validateReminderTarget(String targetType, String? targetId) {
    if (targetType == 'standalone') {
      if (targetId != null && targetId.isNotEmpty) {
        throw _ActionError('standalone 提醒不能有 targetId');
      }
      return;
    }
    if (targetId == null || targetId.trim().isEmpty) {
      throw _ActionError('$targetType 提醒需要 targetId');
    }
    if (targetType == 'todo' && _findTodo(targetId) == null) {
      throw _ActionError('找不到提醒目标 todo：$targetId');
    }
    if (targetType == 'event' && _findEvent(targetId) == null) {
      throw _ActionError('找不到提醒目标 event：$targetId');
    }
  }

  /// A source event's time is the source of truth for ordinary one-off event
  /// reminders. Independent reminders created by the tool are marked with
  /// the custom role and intentionally keep their own anchor.
  void _syncEventTimeForAutomaticRules(String eventId, DateTime? eventTime) {
    final notifier = ref.read(reminderRuleProvider.notifier);
    final matching = ref
        .read(reminderRuleProvider)
        .where(
          (rule) =>
              rule.targetType == 'event' &&
              rule.targetId == eventId &&
              rule.scheduleType == 'once' &&
              rule.note != '自定义提醒',
        )
        .toList();
    for (final rule in matching) {
      notifier.updateRule(
        eventTime == null
            ? rule.copyWith(clearAnchorTime: true)
            : rule.copyWith(anchorTime: eventTime),
      );
    }
  }

  void _validateReminderShape(ReminderRule rule, {bool requireAnchor = true}) {
    if (rule.title.trim().isEmpty) throw _ActionError('提醒 title 不能为空');
    if (requireAnchor && rule.anchorTime == null) {
      throw _ActionError('提醒 anchorTime 不能为空');
    }
    if (rule.scheduleInterval < 1 || rule.scheduleInterval > 365) {
      throw _ActionError('scheduleInterval 必须在 1 到 365 之间');
    }
    if (rule.anchorTime != null &&
        rule.endDate != null &&
        rule.endDate!.isBefore(rule.anchorTime!)) {
      throw _ActionError('endDate 不能早于 anchorTime');
    }
    if (rule.scheduleType == 'weekly' && rule.byDay != null) {
      if (rule.byDay!.any((day) => day < 1 || day > 7)) {
        throw _ActionError('byDay 必须是 1 到 7');
      }
    }
    if (rule.scheduleType == 'monthly' && rule.byMonthDay != null) {
      if (rule.byMonthDay!.any((day) => day < 1 || day > 31)) {
        throw _ActionError('byMonthDay 必须是 1 到 31');
      }
    }
  }

  TaskKind _taskKind(dynamic value) {
    if (value == null) return TaskKind.ordinary;
    if (value is! String ||
        !TaskKind.values.any((kind) => kind.name == value)) {
      throw _ActionError('taskKind 无效');
    }
    return TaskKind.values.firstWhere((kind) => kind.name == value);
  }

  TaskKind _optionalTaskKind(
    Map<String, dynamic> args,
    String key,
    TaskKind old,
  ) {
    if (!args.containsKey(key)) return old;
    if (args[key] == null) throw _ActionError('$key 不能清空');
    return _taskKind(args[key]);
  }

  DateTime? _date(Map<String, dynamic> args, String key) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value == null) return null;
    if (value is DateTime) return value.toLocal();
    if (value is! String) throw _ActionError('$key 必须是 ISO 8601 字符串或 null');
    final parsed = DateTime.tryParse(value);
    if (parsed == null) throw _ActionError('$key 不是有效的 ISO 8601 时间');
    return parsed.toLocal();
  }

  DateTime _requiredDate(Map<String, dynamic> args, String key) {
    if (!args.containsKey(key) || args[key] == null) {
      throw _ActionError('$key 需要 ISO 8601 时间');
    }
    final value = _date(args, key);
    if (value == null) throw _ActionError('$key 需要 ISO 8601 时间');
    return value;
  }

  DateTime? _dateOrOld(Map<String, dynamic> args, String key, DateTime? old) {
    return args.containsKey(key) ? _date(args, key) : old;
  }

  List<String>? _stringList(Map<String, dynamic> args, String key) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value == null) return null;
    if (value is! List || value.any((item) => item is! String)) {
      throw _ActionError('$key 必须是字符串数组或 null');
    }
    return value
        .cast<String>()
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
  }

  List<String> _listOrOld(
    Map<String, dynamic> args,
    String key,
    List<String> old,
  ) {
    if (!args.containsKey(key)) return old;
    return _stringList(args, key) ?? const [];
  }

  List<int>? _advanceList(Map<String, dynamic> args, String key) {
    final values = _intList(args, key, min: 0, max: 10080);
    if (values == null) return null;
    return values;
  }

  List<int>? _dayList(Map<String, dynamic> args, String key) =>
      _intList(args, key, min: 1, max: 7);

  List<int>? _monthDayList(Map<String, dynamic> args, String key) =>
      _intList(args, key, min: 1, max: 31);

  List<int>? _intList(
    Map<String, dynamic> args,
    String key, {
    required int min,
    required int max,
  }) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value == null) return null;
    if (value is! List || value.any((item) => item is! int)) {
      throw _ActionError('$key 必须是整数数组或 null');
    }
    final result = value.cast<int>();
    if (result.any((item) => item < min || item > max)) {
      throw _ActionError('$key 超出允许范围');
    }
    return result.toSet().toList()..sort();
  }

  int? _optionalInt(
    Map<String, dynamic> args,
    String key, {
    required int min,
    required int max,
  }) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value == null) return null;
    if (value is! int || value < min || value > max) {
      throw _ActionError('$key 必须是 $min 到 $max 之间的整数');
    }
    return value;
  }

  int? _intOrOld(
    Map<String, dynamic> args,
    String key,
    int? old, {
    required int min,
    required int max,
  }) {
    if (!args.containsKey(key)) return old;
    return _optionalInt(args, key, min: min, max: max);
  }

  bool? _optionalBool(Map<String, dynamic> args, String key) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value != null && value is! bool) {
      throw _ActionError('$key 必须是 boolean 或 null');
    }
    return value as bool?;
  }

  bool _boolOrOld(Map<String, dynamic> args, String key, bool old) {
    if (!args.containsKey(key)) return old;
    return _optionalBool(args, key) ?? false;
  }

  String? _optionalString(Map<String, dynamic> args, String key) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value != null && value is! String) {
      throw _ActionError('$key 必须是字符串或 null');
    }
    return (value as String?)?.trim();
  }

  String? _stringOrOld(Map<String, dynamic> args, String key, String? old) {
    if (!args.containsKey(key)) return old;
    return _optionalString(args, key);
  }

  String _requiredString(Map<String, dynamic> args, String key) {
    final value = _optionalString(args, key);
    if (value == null || value.isEmpty) throw _ActionError('$key 不能为空');
    return value;
  }

  String? _optionalRequiredString(
    Map<String, dynamic> args,
    String key,
    String? old,
  ) {
    if (!args.containsKey(key)) return old;
    final value = _optionalString(args, key);
    if (value == null || value.isEmpty) throw _ActionError('$key 不能为空');
    return value;
  }

  String _requiredEnum(
    Map<String, dynamic> args,
    String key,
    List<String> values,
  ) {
    final value = _requiredString(args, key);
    if (!values.contains(value)) {
      throw _ActionError('$key 无效，可选值：${values.join(', ')}');
    }
    return value;
  }

  String? _optionalEnum(
    Map<String, dynamic> args,
    String key,
    List<String> values,
  ) {
    if (!args.containsKey(key)) return null;
    final value = _optionalString(args, key);
    if (value == null) return null;
    if (!values.contains(value)) {
      throw _ActionError('$key 无效，可选值：${values.join(', ')}');
    }
    return value;
  }

  String _enumOrOld(
    Map<String, dynamic> args,
    String key,
    String old,
    List<String> values,
  ) {
    if (!args.containsKey(key)) return old;
    final value = _optionalEnum(args, key, values);
    if (value == null) throw _ActionError('$key 不能清空');
    return value;
  }

  void _requireType(Map<String, dynamic> args, String operation) {
    if (!args.containsKey('type')) throw _ActionError('$operation 需要 type');
  }

  void _checkKeys(Map<String, dynamic> args, Set<String> allowed) {
    final unknown = args.keys.where((key) => !allowed.contains(key)).toList();
    if (unknown.isNotEmpty) throw _ActionError('不支持的字段：${unknown.join(', ')}');
  }

  Map<String, dynamic> _success({
    dynamic data,
    String? changeId,
    String? summary,
  }) {
    final result = <String, dynamic>{'ok': true};
    if (data != null) result['data'] = _safeJson(data);
    if (changeId != null) result['changeId'] = changeId;
    if (summary != null) result['summary'] = summary;
    return result;
  }

  Map<String, dynamic> _failure(String error) => {'ok': false, 'error': error};

  Future<void> _flushDataBoxes() => _repo.flushAll();
  static final _nullableMap = ChangeLogService.nullableMap;
  static final _sameJson = ChangeLogService.sameJson;
  static final _safeJson = ChangeLogService.safeJson;
  static final _safeMap = ChangeLogService.stringMap;
}

class _ActionError implements Exception {
  final String message;

  const _ActionError(this.message);

  @override
  String toString() => message;
}
