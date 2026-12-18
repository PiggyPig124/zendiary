import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/zen_theme.dart';
import '../../models/reminder_rule.dart';
import '../../providers/reminder_rule_provider.dart';
import '../../services/workspace_action_service.dart';
import '../../services/system_notification_service.dart';
import '../../providers/app_providers.dart';
import '../../providers/notification_provider.dart';
import '../reminder/reminder_editor.dart';

/// Reminder controls embedded in a todo or event detail drawer.
///
/// Every row is a real rule, so adding a second reminder creates another rule
/// instead of replacing the execution/deadline reminder already on the item.
class ItemRemindersPanel extends ConsumerWidget {
  final String targetType;
  final String targetId;
  final String itemTitle;
  final DateTime? defaultAnchorTime;

  const ItemRemindersPanel({
    super.key,
    required this.targetType,
    required this.targetId,
    required this.itemTitle,
    this.defaultAnchorTime,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rules =
        ref
            .watch(reminderRuleProvider)
            .where(
              (rule) =>
                  rule.targetType == targetType && rule.targetId == targetId,
            )
            .toList()
          ..sort((left, right) {
            final leftTime = left.anchorTime ?? left.createdAt;
            final rightTime = right.anchorTime ?? right.createdAt;
            return leftTime.compareTo(rightTime);
          });

    final upcoming = [
      ...SystemNotificationService.preview(
        rules: rules,
        todos: ref.watch(todoListProvider),
        events: ref.watch(timelineEntriesProvider),
        from: ref.watch(currentTimeProvider),
        targetType: targetType,
        targetId: targetId,
      ),
      ...?ref
          .watch(snoozePreviewProvider)
          .asData
          ?.value
          .where(
            (item) => rules.any(
              (rule) =>
                  item.payload?.startsWith('${rule.id}|') == true ||
                  item.payload?.startsWith('${rule.id}:') == true,
            ),
          ),
    ]..sort((a, b) => a.triggerAt.compareTo(b.triggerAt));
    return Card(
      elevation: 0,
      color: ZenTheme.backgroundMuted,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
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
                      Text('提醒', style: ZenTheme.headingSection),
                      const SizedBox(height: 3),
                      Text(
                        rules.isEmpty
                            ? '还没有提醒，需要时可以加一条。'
                            : '${rules.length} 条提醒',
                        style: ZenTheme.emptyStateSub,
                      ),
                    ],
                  ),
                ),
                Tooltip(
                  message: '编辑提醒时间',
                  child: TextButton.icon(
                    onPressed: () => _openEditor(context, ref),
                    icon: const Icon(Icons.add, size: 17),
                    label: Text(rules.isEmpty ? '添加提醒' : '再加一次提醒'),
                  ),
                ),
              ],
            ),
            if (rules.isNotEmpty) ...[
              if (upcoming.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '下一次提醒 ${DateFormat('M/d HH:mm').format(upcoming.first.triggerAt)}',
                    style: ZenTheme.labelMedium,
                  ),
                ),
              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 4),
              for (final rule in rules)
                _ItemReminderRow(
                  rule: rule,
                  onEdit: () => _openEditor(context, ref, rule),
                  onToggle: () => _toggle(context, ref, rule),
                  onArchive: () => _archive(context, ref, rule),
                  onRestore: () => _restore(context, ref, rule),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _openEditor(
    BuildContext context,
    WidgetRef ref, [
    ReminderRule? existing,
  ]) async {
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ReminderEditor(
        initial: existing,
        fixedTargetType: targetType,
        fixedTargetId: targetId,
        fixedTargetLabel: itemTitle,
        defaultAnchorTime: defaultAnchorTime,
        initialTitle: itemTitle,
      ),
    );
    if (result == null || !context.mounted) return;
    final args = Map<String, dynamic>.from(result)
      ..['targetType'] = targetType
      ..['targetId'] = targetId;
    if (existing != null) args['id'] = existing.id;
    final service = ref.read(workspaceActionServiceProvider);
    final response = await service.execute(
      existing == null ? 'create_reminder' : 'update_reminder',
      args,
    );
    if (!context.mounted) return;
    _showResult(context, response, existing == null ? '提醒已添加' : '提醒已更新');
  }

  Future<void> _toggle(
    BuildContext context,
    WidgetRef ref,
    ReminderRule rule,
  ) async {
    final response = await ref.read(workspaceActionServiceProvider).execute(
      'update_reminder',
      {'id': rule.id, 'status': rule.isActive ? 'paused' : 'active'},
    );
    if (!context.mounted) return;
    _showResult(context, response, rule.isActive ? '提醒已暂停' : '提醒已恢复');
  }

  Future<void> _archive(
    BuildContext context,
    WidgetRef ref,
    ReminderRule rule,
  ) async {
    final response = await ref.read(workspaceActionServiceProvider).execute(
      'archive_reminder',
      {'id': rule.id},
    );
    if (!context.mounted) return;
    _showResult(context, response, '提醒已归档');
  }

  Future<void> _restore(
    BuildContext context,
    WidgetRef ref,
    ReminderRule rule,
  ) async {
    final response = await ref.read(workspaceActionServiceProvider).execute(
      'update_reminder',
      {'id': rule.id, 'status': 'active'},
    );
    if (!context.mounted) return;
    _showResult(context, response, '提醒已恢复');
  }

  static void _showResult(
    BuildContext context,
    Map result,
    String successMessage,
  ) {
    final ok = result['ok'] == true;
    final error = result['error']?.toString();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? successMessage
              : (error == null || error.trim().isEmpty
                    ? '提醒没有保存，请再试一次。'
                    : error),
        ),
      ),
    );
  }
}

class _ItemReminderRow extends StatelessWidget {
  final ReminderRule rule;
  final VoidCallback onEdit;
  final VoidCallback onToggle;
  final VoidCallback onArchive;
  final VoidCallback onRestore;

  const _ItemReminderRow({
    required this.rule,
    required this.onEdit,
    required this.onToggle,
    required this.onArchive,
    required this.onRestore,
  });

  @override
  Widget build(BuildContext context) {
    final archived = rule.status == 'archived';
    final paused = rule.status == 'paused' || rule.status == 'disabled';
    final status = archived
        ? '已归档'
        : paused
        ? '已暂停'
        : '已启用';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Icon(
              archived
                  ? Icons.archive_outlined
                  : paused
                  ? Icons.notifications_paused_outlined
                  : Icons.notifications_active_outlined,
              size: 17,
              color: archived || paused
                  ? ZenTheme.textMuted
                  : ZenTheme.accentMatcha,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: onEdit,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _rowTitle(rule),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ZenTheme.bodyMain.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_scheduleSummary(rule)} · $status',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ZenTheme.labelSmall,
                    ),
                    if (rule.anchorTime != null) ...[
                      const SizedBox(height: 2),
                      Text(_timeSummary(rule), style: ZenTheme.timeDisplay),
                    ],
                  ],
                ),
              ),
            ),
          ),
          PopupMenuButton<_ItemReminderAction>(
            padding: EdgeInsets.zero,
            tooltip: '提醒操作',
            onSelected: (action) {
              switch (action) {
                case _ItemReminderAction.edit:
                  onEdit();
                case _ItemReminderAction.toggle:
                  onToggle();
                case _ItemReminderAction.archive:
                  onArchive();
                case _ItemReminderAction.restore:
                  onRestore();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: _ItemReminderAction.edit,
                child: Text('编辑'),
              ),
              if (archived)
                const PopupMenuItem(
                  value: _ItemReminderAction.restore,
                  child: Text('恢复'),
                )
              else ...[
                PopupMenuItem(
                  value: _ItemReminderAction.toggle,
                  child: Text(paused ? '恢复' : '暂停'),
                ),
                const PopupMenuItem(
                  value: _ItemReminderAction.archive,
                  child: Text('归档'),
                ),
              ],
            ],
          ),
          if (!archived)
            Switch(
              value: rule.isActive,
              onChanged: (_) => onToggle(),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
        ],
      ),
    );
  }
}

String _rowTitle(ReminderRule rule) {
  return switch (rule.note) {
    '事项提醒' => '计划时间提醒',
    '开放提醒' => '开放提醒',
    '作业截止提醒' => '截止提醒',
    _ when rule.targetType == 'event' && rule.note == null => '事件提醒',
    _ => rule.title,
  };
}

String _timeSummary(ReminderRule rule) {
  final anchor = rule.anchorTime;
  if (anchor == null) return '未设置时间';
  final advances = rule.advanceMinutes.isEmpty
      ? const [0]
      : rule.advanceMinutes;
  final values = (advances.toSet().toList()..sort()).map((minutes) {
    final time = DateFormat(
      'HH:mm',
    ).format(anchor.subtract(Duration(minutes: minutes)));
    return minutes == 0 ? '$time（到点）' : '$time（提前 $minutes 分钟）';
  });
  return values.join('、');
}

enum _ItemReminderAction { edit, toggle, archive, restore }

String _scheduleSummary(ReminderRule rule) {
  final schedule = switch (rule.scheduleType) {
    'daily' => '每天',
    'weekly' =>
      rule.byDay?.isNotEmpty == true
          ? '每周 ${rule.byDay!.map((day) => '周${'一二三四五六日'[day - 1]}').join('、')}'
          : '每周',
    'every_n_days' => '每 ${rule.scheduleInterval} 天',
    'monthly' =>
      rule.byMonthDay?.isNotEmpty == true
          ? '每月 ${rule.byMonthDay!.join('、')} 号'
          : '每月',
    _ => '单次',
  };
  final advances = rule.advanceMinutes.isEmpty
      ? '到点'
      : (rule.advanceMinutes.toList()..sort()).map(_advanceLabel).join('、');
  return '$schedule · $advances';
}

String _advanceLabel(int minutes) {
  if (minutes == 0) return '到点';
  if (minutes % 1440 == 0) return '提前 ${minutes ~/ 1440} 天';
  if (minutes % 60 == 0) return '提前 ${minutes ~/ 60} 小时';
  return '提前 $minutes 分钟';
}
