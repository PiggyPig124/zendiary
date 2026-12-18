import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/theme/zen_theme.dart';
import '../../models/todo_task.dart';

enum TaskContextSection { both, progressOnly, sourceOnly }

class TaskContextSummary extends StatelessWidget {
  final TodoTask todo;
  final VoidCallback onProgress;
  final VoidCallback onSource;
  final ValueChanged<String> onOpenResource;
  final TaskContextSection section;
  const TaskContextSummary({
    super.key,
    required this.todo,
    required this.onProgress,
    required this.onSource,
    required this.onOpenResource,
    this.section = TaskContextSection.both,
  });

  String resourceLabel(String value) {
    final uri = Uri.tryParse(value);
    final name = uri?.pathSegments.where((part) => part.isNotEmpty).lastOrNull;
    if (name != null) return Uri.decodeComponent(name);
    return value;
  }

  @override
  Widget build(BuildContext context) {
    final details = todo.context;
    final hasProgress =
        details.progress.isNotEmpty ||
        details.nextStep.isNotEmpty ||
        details.resources.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (section != TaskContextSection.sourceOnly)
          Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
          decoration: BoxDecoration(
            color: ZenTheme.backgroundMuted,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '进度与材料',
                      style: ZenTheme.headingSection.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: onProgress,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 28),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    child: const Text('记录进度', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              if (!hasProgress) Text('暂无进度记录', style: ZenTheme.labelSmall),
              if (details.progress.isNotEmpty)
                Text('上次做到：${details.progress}', style: ZenTheme.bodyMain),
              if (details.nextStep.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '下次接着：${details.nextStep}',
                    style: ZenTheme.bodyMain.copyWith(
                      color: ZenTheme.accentGreen,
                    ),
                  ),
                ),
              if (details.progressUpdatedAt != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '更新于 ${DateFormat('M/d HH:mm').format(details.progressUpdatedAt!)}',
                    style: ZenTheme.labelSmall.copyWith(fontSize: 11),
                  ),
                ),
              if (details.resources.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final resource in details.resources)
                        TextButton.icon(
                          onPressed: () => onOpenResource(resource),
                          style: TextButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: ZenTheme.textBody,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            minimumSize: const Size(0, 32),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(7),
                            ),
                          ),
                          icon: const Icon(Icons.attach_file_rounded, size: 15),
                          label: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 200),
                            child: Text(
                              resourceLabel(resource),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ZenTheme.labelSmall,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (section == TaskContextSection.both) const SizedBox(height: 10),
        if (section != TaskContextSection.progressOnly)
          ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          tilePadding: const EdgeInsets.symmetric(horizontal: 4),
          childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          leading: const Icon(
            Icons.fact_check_outlined,
            size: 18,
            color: ZenTheme.textMuted,
          ),
          title: Text('来源与核查', style: ZenTheme.bodyMain.copyWith(fontSize: 13)),
          subtitle: Text(
            details.verifiedAt != null
                ? '上次核查 ${DateFormat('M/d').format(details.verifiedAt!)}'
                : details.sourceUrl.isNotEmpty
                ? '查看信息来源'
                : '添加来源（可选）',
            style: ZenTheme.labelSmall.copyWith(fontSize: 11),
          ),
          children: [
            if (details.sourceNote.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: Text(details.sourceNote, style: ZenTheme.bodyMain),
              ),
            Wrap(
              spacing: 8,
              children: [
                if (details.sourceUrl.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => onOpenResource(details.sourceUrl),
                    icon: const Icon(Icons.open_in_new, size: 15),
                    label: const Text('查看来源'),
                  ),
                TextButton(onPressed: onSource, child: const Text('编辑核查信息')),
              ],
            ),
            if (details.changes.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('课程信息变更记录', style: ZenTheme.labelSmall),
                children: [
                  for (final change in details.changes)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SelectableText(change, style: ZenTheme.labelSmall),
                    ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
