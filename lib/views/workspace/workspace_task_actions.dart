import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/todo_task.dart';
import '../../models/change_record.dart';
import '../../services/workspace_action_service.dart';

Future<void> toggleWorkspaceTask(
  BuildContext context,
  WidgetRef ref,
  TodoTask task,
) async {
  final service = ref.read(workspaceActionServiceProvider);
  final completing = task.isArchived || !task.isCompleted;
  final result = await service.execute('update_item', {
    'type': 'todo',
    'id': task.id,
    'isCompleted': completing,
    if (task.isArchived) 'isArchived': false,
  }, source: ChangeSource.manual);
  if (!context.mounted) return;
  final ok = result['ok'] == true;
  final changeId = result['changeId'];
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        ok
            ? (completing ? '已完成' : '已恢复为未完成')
            : (result['error']?.toString() ?? '未能保存，请重试'),
      ),
      action: ok && changeId is String
          ? SnackBarAction(
              label: '撤销',
              onPressed: () async {
                final undone = await service.undo(changeId);
                if (undone['ok'] != true && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(undone['error']?.toString() ?? '撤销失败'),
                    ),
                  );
                }
              },
            )
          : null,
    ),
  );
}

Future<void> archiveWorkspaceTask(
  BuildContext context,
  WidgetRef ref,
  TodoTask task,
) async {
  final service = ref.read(workspaceActionServiceProvider);
  final result = await service.execute('update_item', {
    'type': 'todo',
    'id': task.id,
    'isArchived': !task.isArchived,
    if (task.isArchived) 'isCompleted': false,
  }, source: ChangeSource.manual);
  if (!context.mounted) return;
  final ok = result['ok'] == true;
  final changeId = result['changeId'];
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? (task.isArchived ? '已恢复为未完成' : '已关闭事项')
              : result['error']?.toString() ?? '未能保存，请重试',
        ),
        action: ok && changeId is String
            ? SnackBarAction(
                label: '撤销',
                onPressed: () async {
                  final undone = await service.undo(changeId);
                  if (undone['ok'] != true && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(undone['error']?.toString() ?? '撤销失败'),
                      ),
                    );
                  }
                },
              )
            : null,
      ),
    );
}
