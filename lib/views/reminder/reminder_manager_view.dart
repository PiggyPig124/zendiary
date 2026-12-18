import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/zen_theme.dart';
import '../../models/diary_entry.dart';
import '../../models/reminder_rule.dart';
import '../../models/todo_task.dart';
import '../../providers/app_providers.dart';
import '../../providers/reminder_rule_provider.dart';
import '../../services/workspace_action_service.dart';
import 'reminder_editor.dart';
import '../workspace/reminder_status_card.dart';

/// The single place where a person can see and manage every reminder rule.
/// Mutations go through WorkspaceActionService so manual changes and AI tool
/// calls share validation, persistence, and notification reconciliation.
class ReminderManagerView extends ConsumerStatefulWidget {
  const ReminderManagerView({super.key});

  @override
  ConsumerState<ReminderManagerView> createState() =>
      _ReminderManagerViewState();
}

class _ReminderManagerViewState extends ConsumerState<ReminderManagerView> {
  final TextEditingController _searchController = TextEditingController();
  String _filter = 'active';
  String _search = '';
  bool _busy = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rules = ref.watch(reminderRuleProvider);
    final todos = ref.watch(todoListProvider);
    final events = ref.watch(allEntriesProvider);
    final visible = rules.where(_matchesFilter).where(_matchesSearch).toList()
      ..sort(_compareRules);
    final activeCount = rules.where((rule) => rule.isActive).length;
    final pausedCount = rules
        .where((rule) => rule.status == 'paused' || rule.status == 'disabled')
        .length;
    final archivedCount = rules
        .where((rule) => rule.status == 'archived')
        .length;

    return Column(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: ReminderStatusCard(compact: true),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('提醒管理', style: ZenTheme.headingPage),
                    const SizedBox(height: 4),
                    Text(
                      '把要记住的事放在这里，看到它就知道该做什么。',
                      style: ZenTheme.emptyStateSub,
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: _busy ? null : () => _openEditor(),
                icon: const Icon(Icons.add_alert_outlined, size: 18),
                label: const Text('添加提醒'),
                style: FilledButton.styleFrom(minimumSize: const Size(40, 40)),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
          child: TextField(
            controller: _searchController,
            onChanged: (value) => setState(() => _search = value.trim()),
            decoration: InputDecoration(
              hintText: '搜索提醒内容或关联事项',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _search.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清除搜索',
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _search = '');
                      },
                      icon: const Icon(Icons.close),
                    ),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _FilterChip(
                label: '进行中',
                count: activeCount,
                selected: _filter == 'active',
                onTap: () => setState(() => _filter = 'active'),
              ),
              _FilterChip(
                label: '已暂停',
                count: pausedCount,
                selected: _filter == 'paused',
                onTap: () => setState(() => _filter = 'paused'),
              ),
              _FilterChip(
                label: '已归档',
                count: archivedCount,
                selected: _filter == 'archived',
                onTap: () => setState(() => _filter = 'archived'),
              ),
              _FilterChip(
                label: '全部',
                count: rules.length,
                selected: _filter == 'all',
                onTap: () => setState(() => _filter = 'all'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: visible.isEmpty
              ? _EmptyReminders(
                  filter: _filter,
                  onAdd: _busy ? null : _openEditor,
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 28),
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) => _ReminderCard(
                    rule: visible[index],
                    targetLabel: _targetLabel(visible[index], todos, events),
                    onEdit: () => _openEditor(visible[index]),
                    onToggle: () => _toggleRule(visible[index]),
                    onArchive: () => _archiveRule(visible[index]),
                    onRestore: () => _restoreRule(visible[index]),
                  ),
                ),
        ),
      ],
    );
  }

  bool _matchesFilter(ReminderRule rule) {
    return switch (_filter) {
      'active' => rule.isActive,
      'paused' => rule.status == 'paused' || rule.status == 'disabled',
      'archived' => rule.status == 'archived',
      _ => true,
    };
  }

  bool _matchesSearch(ReminderRule rule) {
    if (_search.isEmpty) return true;
    final target = _targetLabel(
      rule,
      ref.read(todoListProvider),
      ref.read(allEntriesProvider),
    );
    final haystack = '${rule.title} ${rule.note ?? ''} $target'.toLowerCase();
    return haystack.contains(_search.toLowerCase());
  }

  int _compareRules(ReminderRule left, ReminderRule right) {
    final leftArchived = left.status == 'archived';
    final rightArchived = right.status == 'archived';
    if (leftArchived != rightArchived) return leftArchived ? 1 : -1;
    final leftTime = left.anchorTime ?? left.createdAt;
    final rightTime = right.anchorTime ?? right.createdAt;
    return leftTime.compareTo(rightTime);
  }

  String _targetLabel(
    ReminderRule rule,
    List<TodoTask> todos,
    List<DiaryEntry> events,
  ) {
    if (rule.targetType == 'standalone' || rule.targetId == null) {
      return '独立提醒';
    }
    if (rule.targetType == 'todo') {
      for (final todo in todos) {
        if (todo.id == rule.targetId) return '待办 · ${todo.title}';
      }
      return '待办 · 已删除';
    }
    for (final event in events) {
      if (event.id == rule.targetId) {
        return '事件 · ${event.content.trim().isEmpty ? '未命名事件' : event.content.trim()}';
      }
    }
    return '事件 · 已删除';
  }

  Future<void> _openEditor([ReminderRule? existing]) async {
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ReminderEditor(
        initial: existing,
        todos: ref.read(todoListProvider),
        events: ref
            .read(allEntriesProvider)
            .where((entry) => entry.category == 'event')
            .toList(),
      ),
    );
    if (result == null || !mounted) return;
    final args = Map<String, dynamic>.from(result);
    final action = existing == null ? 'create_reminder' : 'update_reminder';
    if (existing != null) args['id'] = existing.id;
    await _execute(action, args, success: existing == null ? '提醒已创建' : '提醒已更新');
  }

  Future<void> _toggleRule(ReminderRule rule) async {
    await _execute('update_reminder', {
      'id': rule.id,
      'status': rule.isActive ? 'paused' : 'active',
    }, success: rule.isActive ? '提醒已暂停' : '提醒已恢复');
  }

  Future<void> _archiveRule(ReminderRule rule) async {
    await _execute('archive_reminder', {'id': rule.id}, success: '提醒已归档');
  }

  Future<void> _restoreRule(ReminderRule rule) async {
    await _execute('update_reminder', {
      'id': rule.id,
      'status': 'active',
    }, success: '提醒已恢复');
  }

  Future<void> _execute(
    String action,
    Map<String, dynamic> args, {
    required String success,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(workspaceActionServiceProvider)
          .execute(action, args);
      if (!mounted) return;
      final ok = result['ok'] == true;
      final message = ok
          ? success
          : (result['error']?.toString().trim().isNotEmpty == true
                ? result['error'].toString()
                : '这次没有保存成功，请再试一次。');
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('提醒没有保存：$error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FilterChip(
      selected: selected,
      onSelected: (_) => onTap(),
      label: Text('$label $count'),
      selectedColor: ZenTheme.interactivePressed,
      labelStyle: ZenTheme.chipText,
    );
  }
}

class _EmptyReminders extends StatelessWidget {
  final String filter;
  final VoidCallback? onAdd;

  const _EmptyReminders({required this.filter, required this.onAdd});

  @override
  Widget build(BuildContext context) {
    final archived = filter == 'archived';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              archived
                  ? Icons.archive_outlined
                  : Icons.notifications_none_outlined,
              size: 44,
              color: ZenTheme.textCompleted,
            ),
            const SizedBox(height: 12),
            Text(
              archived ? '这里还没有归档提醒' : '还没有这类提醒',
              style: ZenTheme.emptyState,
            ),
            if (!archived && onAdd != null) ...[
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add_alert_outlined),
                label: const Text('添加提醒'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReminderCard extends StatelessWidget {
  final ReminderRule rule;
  final String targetLabel;
  final VoidCallback onEdit;
  final VoidCallback onToggle;
  final VoidCallback onArchive;
  final VoidCallback onRestore;

  const _ReminderCard({
    required this.rule,
    required this.targetLabel,
    required this.onEdit,
    required this.onToggle,
    required this.onArchive,
    required this.onRestore,
  });

  @override
  Widget build(BuildContext context) {
    final archived = rule.status == 'archived';
    final paused = rule.status == 'paused' || rule.status == 'disabled';
    final tint = archived
        ? ZenTheme.textMuted
        : rule.isActive
        ? ZenTheme.accentMatcha
        : ZenTheme.textMuted;
    return Opacity(
      opacity: archived ? .72 : 1,
      child: Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: ZenTheme.backgroundCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ZenTheme.radiusCard),
          side: const BorderSide(color: ZenTheme.borderCard),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(ZenTheme.radiusCard),
          onTap: onEdit,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: .12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    archived
                        ? Icons.archive_outlined
                        : paused
                        ? Icons.notifications_paused_outlined
                        : Icons.notifications_active_outlined,
                    size: 18,
                    color: tint,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        rule.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: ZenTheme.bodyMain.copyWith(
                          fontWeight: FontWeight.w600,
                          color: ZenTheme.textHeading,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        targetLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ZenTheme.labelSmall,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _reminderSummary(rule),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: ZenTheme.labelMedium,
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<_ReminderAction>(
                  tooltip: '更多操作',
                  onSelected: (action) {
                    switch (action) {
                      case _ReminderAction.edit:
                        onEdit();
                      case _ReminderAction.toggle:
                        onToggle();
                      case _ReminderAction.archive:
                        onArchive();
                      case _ReminderAction.restore:
                        onRestore();
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: _ReminderAction.edit,
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.edit_outlined),
                        title: Text('编辑提醒'),
                      ),
                    ),
                    if (archived)
                      const PopupMenuItem(
                        value: _ReminderAction.restore,
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.unarchive_outlined),
                          title: Text('恢复提醒'),
                        ),
                      )
                    else ...[
                      PopupMenuItem(
                        value: _ReminderAction.toggle,
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            paused
                                ? Icons.play_arrow_outlined
                                : Icons.pause_outlined,
                          ),
                          title: Text(paused ? '恢复提醒' : '暂停提醒'),
                        ),
                      ),
                      const PopupMenuItem(
                        value: _ReminderAction.archive,
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.archive_outlined),
                          title: Text('归档提醒'),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _ReminderAction { edit, toggle, archive, restore }

String _reminderSummary(ReminderRule rule) {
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
  final state = rule.status == 'archived'
      ? '已归档'
      : rule.isActive
      ? '已启用'
      : '已暂停';
  final when = rule.anchorTime == null
      ? '未安排时间'
      : DateFormat('M月d日 HH:mm').format(rule.anchorTime!);
  final advance = rule.advanceMinutes.isEmpty
      ? null
      : (rule.advanceMinutes.toList()..sort()).map(_advanceLabel).join('、');
  final cadence = schedule == '单次' ? null : schedule;
  return [state, when, cadence, advance].whereType<String>().join(' · ');
}

String _advanceLabel(int minutes) {
  if (minutes == 0) return '到点';
  if (minutes % 1440 == 0) return '提前 ${minutes ~/ 1440} 天';
  if (minutes % 60 == 0) return '提前 ${minutes ~/ 60} 小时';
  return '提前 $minutes 分钟';
}
