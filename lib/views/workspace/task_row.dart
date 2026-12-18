import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/theme/zen_theme.dart';
import '../../models/todo_task.dart';
import '../../services/workbench_service.dart';

class WorkspaceTaskRow extends StatefulWidget {
  final TodoTask task;
  final DateTime now;
  final VoidCallback onOpen;
  final Future<void> Function()? onToggle;
  final Future<void> Function()? onArchive;
  final bool showGroup;
  const WorkspaceTaskRow({
    super.key,
    required this.task,
    required this.now,
    required this.onOpen,
    this.onToggle,
    this.onArchive,
    this.showGroup = false,
  });

  @override
  State<WorkspaceTaskRow> createState() => _WorkspaceTaskRowState();
}

class _WorkspaceTaskRowState extends State<WorkspaceTaskRow> {
  bool busy = false;
  Future<void> perform(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final now = widget.now;
    final onOpen = widget.onOpen;
    final opening = task.opensAt;
    final locked = opening != null && opening.isAfter(now);
    final due = task.deadline;
    final information = <String>[
      if (task.isArchived) '已关闭',
      if (task.isCompleted && !task.isArchived)
        task.completedAt == null
            ? '已完成 · 未记录完成日期'
            : '${DateFormat('M/d HH:mm').format(task.completedAt!)} 完成',
      if (widget.showGroup)
        WorkbenchService.groupLabel(WorkbenchService.groupKey(task)),
      if (locked) '${DateFormat('M/d HH:mm').format(opening)} 开放',
      if (due != null) '${DateFormat('M/d HH:mm').format(due)} 截止',
      if (due != null &&
          !due.isAfter(now) &&
          !task.isCompleted &&
          !task.isArchived)
        '已过截止时间',
      if (task.validationMessage != null) task.validationMessage!,
      if (task.context.informationStatus == InformationStatus.tentative) '日期暂定',
      if (task.context.informationStatus == InformationStatus.awaiting) '日期待公布',
    ];
    return InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(9),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 40,
              height: 40,
              child: busy
                  ? const Padding(
                      padding: EdgeInsets.all(11),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Tooltip(
                      message: task.isArchived
                          ? '标记完成并移入已完成'
                          : task.isCompleted
                          ? '恢复为未完成'
                          : '标记完成',
                      child: Checkbox(
                        value: task.isCompleted && !task.isArchived,
                        onChanged: widget.onToggle == null
                            ? null
                            : (_) => perform(widget.onToggle!),
                      ),
                    ),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    WorkbenchService.displayTitle(task),
                    semanticsLabel: task.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ZenTheme.bodyMain.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: task.isCompleted
                          ? ZenTheme.textMuted
                          : ZenTheme.textBody,
                      decoration: task.isCompleted
                          ? TextDecoration.lineThrough
                          : null,
                    ),
                  ),
                  if (!task.isCompleted && task.context.progress.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        task.context.progress,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ZenTheme.labelSmall,
                      ),
                    ),
                  if (!task.isCompleted && task.context.nextStep.isNotEmpty)
                    Text(
                      '接着：${task.context.nextStep}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ZenTheme.labelSmall.copyWith(
                        color: ZenTheme.accentGreen,
                      ),
                    ),
                  if (information.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        information.join(' · '),
                        style: ZenTheme.labelSmall.copyWith(fontSize: 11),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 5),
            if (widget.onArchive != null)
              PopupMenuButton<String>(
                tooltip: '处理事项',
                enabled: !busy,
                onSelected: (action) {
                  if (action == 'details') {
                    onOpen();
                  } else {
                    perform(widget.onArchive!);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'details', child: Text('查看与编辑')),
                  PopupMenuItem(
                    value: 'archive',
                    child: Text(task.isArchived ? '恢复为未完成' : '关闭事项'),
                  ),
                ],
                icon: const Icon(
                  Icons.more_horiz,
                  size: 19,
                  color: ZenTheme.textMuted,
                ),
              )
            else
              const Padding(
                padding: EdgeInsets.only(top: 7),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: ZenTheme.textMuted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
