import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/zen_theme.dart';
import '../../models/change_record.dart';
import '../../providers/change_log_provider.dart';
import '../../services/workspace_action_service.dart';
import 'workspace_shared_helpers.dart';

class ChangeHistoryView extends ConsumerStatefulWidget {
  const ChangeHistoryView({super.key});

  @override
  ConsumerState<ChangeHistoryView> createState() => _ChangeHistoryViewState();
}

class _ChangeHistoryViewState extends ConsumerState<ChangeHistoryView> {
  ChangeSource? _selectedSource;
  final Set<String> _expandedIds = <String>{};
  String? _undoingChangeId;

  Future<void> _handleUndo(ChangeLogEntry entry) async {
    if (_undoingChangeId != null || entry.undone) return;
    setState(() => _undoingChangeId = entry.changeId);
    try {
      final result = await ref
          .read(workspaceActionServiceProvider)
          .undo(entry.changeId);
      ref.invalidate(changeLogRevisionProvider);
      if (!mounted) return;
      final ok = result['ok'] == true;
      final message = ok
          ? (result['summary']?.toString() ?? '已撤销：${entry.summary}')
          : (result['error']?.toString() ?? '撤销失败');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: ok ? ZenTheme.statusSuccess : ZenTheme.statusError,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _undoingChangeId = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = ref.watch(changeLogProvider);
    final filtered = _selectedSource == null
        ? entries
        : entries.where((entry) => entry.source == _selectedSource).toList();

    return Scaffold(
      backgroundColor: ZenTheme.riceWhite,
      body: Column(
        children: [
          WorkspaceHeader(
            title: '修改记录',
            subtitle: '按来源追踪手动、AI 与外部同步改动，支持安全撤销',
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text('全部 (${entries.length})'),
                      selected: _selectedSource == null,
                      onSelected: (_) => setState(() => _selectedSource = null),
                    ),
                    for (final source in ChangeSource.values)
                      ChoiceChip(
                        label: Text(source.label),
                        selected: _selectedSource == source,
                        onSelected: (_) =>
                            setState(() => _selectedSource = source),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _selectedSource == null
                            ? '暂无修改记录'
                            : '暂无「${_selectedSource!.label}」来源的修改记录',
                        style: ZenTheme.labelMedium.copyWith(
                          color: ZenTheme.textMuted,
                        ),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final entry = filtered[index];
                      final expanded = _expandedIds.contains(entry.changeId);
                      return Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 860),
                          child: _ChangeEntryCard(
                            entry: entry,
                            expanded: expanded,
                            undoing: _undoingChangeId == entry.changeId,
                            busy: _undoingChangeId != null,
                            onToggleExpand: () => setState(() {
                              if (expanded) {
                                _expandedIds.remove(entry.changeId);
                              } else {
                                _expandedIds.add(entry.changeId);
                              }
                            }),
                            onUndo: () => _handleUndo(entry),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _ChangeEntryCard extends StatelessWidget {
  final ChangeLogEntry entry;
  final bool expanded;
  final bool undoing;
  final bool busy;
  final VoidCallback onToggleExpand;
  final VoidCallback onUndo;

  const _ChangeEntryCard({
    required this.entry,
    required this.expanded,
    required this.undoing,
    required this.busy,
    required this.onToggleExpand,
    required this.onUndo,
  });

  @override
  Widget build(BuildContext context) {
    final sourceStyle = _sourceBadgeStyle(entry.source);
    final timestamp = DateFormat('MM-dd HH:mm:ss').format(
      entry.createdAt.toLocal(),
    );
    final records = entry.records.isNotEmpty
        ? entry.records
        : [
            ChangeRecordItem(
              resource: entry.type,
              type: entry.type,
              id: entry.id,
              before: entry.before,
              after: entry.after,
            ),
          ];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ZenTheme.backgroundCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ZenTheme.borderCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: sourceStyle.background,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            entry.source.label,
                            style: ZenTheme.labelMedium.copyWith(
                              color: sourceStyle.foreground,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          timestamp,
                          style: ZenTheme.labelMedium.copyWith(
                            color: ZenTheme.textMuted,
                          ),
                        ),
                        if (entry.undone)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: ZenTheme.backgroundMuted,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '已撤销',
                              style: ZenTheme.labelMedium.copyWith(
                                color: ZenTheme.textCompleted,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      entry.summary,
                      style: ZenTheme.bodyMain.copyWith(
                        fontWeight: FontWeight.w600,
                        decoration: entry.undone
                            ? TextDecoration.lineThrough
                            : null,
                        color: entry.undone
                            ? ZenTheme.textCompleted
                            : ZenTheme.textHeading,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: onToggleExpand,
                    child: Text(expanded ? '收起详情' : '查看详情'),
                  ),
                  if (!entry.undone) ...[
                    const SizedBox(width: 4),
                    OutlinedButton(
                      onPressed: busy ? null : onUndo,
                      child: Text(undoing ? '撤销中...' : '撤销'),
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (expanded) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: ZenTheme.backgroundPale,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: ZenTheme.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '操作：${entry.operation} · 记录数：${records.length}',
                    style: ZenTheme.labelMedium.copyWith(
                      color: ZenTheme.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (final item in records) ...[
                    _ChangeRecordDiffBlock(item: item),
                    if (item != records.last) const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ChangeRecordDiffBlock extends StatelessWidget {
  final ChangeRecordItem item;

  const _ChangeRecordDiffBlock({required this.item});

  @override
  Widget build(BuildContext context) {
    final encoder = const JsonEncoder.withIndent('  ');
    final beforeText = item.before == null ? 'null' : encoder.convert(item.before);
    final afterText = item.after == null ? 'null' : encoder.convert(item.after);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${item.type} · ${item.id}',
          style: ZenTheme.labelMedium.copyWith(
            fontWeight: FontWeight.w600,
            color: ZenTheme.textHeading,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '修改前：$beforeText',
          maxLines: 6,
          overflow: TextOverflow.ellipsis,
          style: ZenTheme.labelMedium.copyWith(
            fontFamily: 'monospace',
            fontSize: 11,
            color: ZenTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          '修改后：$afterText',
          maxLines: 6,
          overflow: TextOverflow.ellipsis,
          style: ZenTheme.labelMedium.copyWith(
            fontFamily: 'monospace',
            fontSize: 11,
            color: ZenTheme.textPrimary,
          ),
        ),
      ],
    );
  }
}

({Color background, Color foreground}) _sourceBadgeStyle(ChangeSource source) {
  switch (source) {
    case ChangeSource.manual:
      return (
        background: ZenTheme.statusSuccessLightBg,
        foreground: ZenTheme.statusSuccessStrong,
      );
    case ChangeSource.appAi:
      return (
        background: ZenTheme.statusUpcomingBg,
        foreground: ZenTheme.statusUpcoming,
      );
    case ChangeSource.agentCli:
      return (
        background: ZenTheme.statusDeadlineBg,
        foreground: ZenTheme.statusDeadlineStrong,
      );
    case ChangeSource.sync:
      return (
        background: ZenTheme.backgroundMuted,
        foreground: ZenTheme.textHeading,
      );
  }
}
