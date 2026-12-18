import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/zen_theme.dart';
import '../../models/todo_task.dart';
import '../../models/unified_item.dart';
import '../../providers/app_providers.dart';
import '../../providers/reminder_rule_provider.dart';
import '../../providers/task_collection_provider.dart';
import '../../services/task_collection_service.dart';
import '../../services/workbench_service.dart';
import 'task_row.dart';
import 'workspace_task_actions.dart';
import 'workspace_views.dart' show showUnifiedItemDetails, showDailyTodoCreator;

class TaskCollectionView extends ConsumerStatefulWidget {
  const TaskCollectionView({super.key});
  @override
  ConsumerState<TaskCollectionView> createState() => _TaskCollectionViewState();
}

class _TaskCollectionViewState extends ConsumerState<TaskCollectionView> {
  final search = TextEditingController();
  static const states = TaskCollectionService.states;
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(currentTimeProvider);
    ref.watch(dayBoundaryProvider);
    final tasks = ref.watch(todoListProvider);
    final selection = ref.watch(taskCollectionFilterProvider);
    if (search.text != selection.query) {
      search.value = TextEditingValue(
        text: selection.query,
        selection: TextSelection.collapsed(offset: selection.query.length),
      );
    }
    final rules = ref.watch(reminderRuleProvider);
    final query = selection.query;
    const legacySubstates = {
      'active',
      'upcoming',
      'later',
      'expired',
      'pending',
    };
    final isDoneTab =
        selection.state == 'done_all' ||
        selection.state == 'done' ||
        selection.state == 'archived';
    final tab = isDoneTab ? 'done_all' : 'open';
    final isCustomSubstate = legacySubstates.contains(selection.state);
    final effectiveState = isCustomSubstate ? selection.state : tab;
    final visible = TaskCollectionService.select(
      tasks: tasks,
      rules: rules,
      now: now,
      state: effectiveState,
      group: selection.group,
      query: query,
    );
    final knownGroups = WorkbenchService.group(tasks);
    final openSections = !isDoneTab && !isCustomSubstate
        ? TaskCollectionService.splitOpenSections(
            openTasks: visible,
            now: now,
            rules: rules,
          )
        : null;
    final doneGroups = isDoneTab || isCustomSubstate
        ? WorkbenchService.group(visible)
        : const <TaskGroup>[];

    void select({String? group, String? state}) => ref
        .read(taskCollectionFilterProvider.notifier)
        .select(group: group, state: state ?? selection.state, query: query);
    Future<void> create() async {
      final task = await showDailyTodoCreator(
        context,
        ref,
        initialCourse: selection.group?.startsWith('course:') == true
            ? WorkbenchService.groupLabel(selection.group!)
            : '',
      );
      if (task == null || !context.mounted) return;
      ref
          .read(taskCollectionFilterProvider.notifier)
          .select(group: WorkbenchService.groupKey(task), state: 'open');
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已添加事项')));
    }

    final countLabel = isCustomSubstate
        ? '${states[selection.state]} · ${visible.length} 项'
        : '${tab == 'done_all' ? '已完成' : '未完成'} · ${visible.length} 项';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 14, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '全部事项',
                      style: ZenTheme.headingPage.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(countLabel, style: ZenTheme.labelSmall),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: create,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('添加'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: TextField(
            controller: search,
            onChanged: ref.read(taskCollectionFilterProvider.notifier).search,
            decoration: InputDecoration(
              hintText: '搜索事项、进度或材料',
              prefixIcon: const Icon(Icons.search, size: 20),
              isDense: true,
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清除搜索',
                      onPressed: () => ref
                          .read(taskCollectionFilterProvider.notifier)
                          .search(''),
                      icon: const Icon(Icons.close, size: 18),
                    ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 40),
            ),
            segments: const [
              ButtonSegment(value: 'open', label: Text('未完成')),
              ButtonSegment(value: 'done_all', label: Text('已完成')),
            ],
            selected: {tab},
            onSelectionChanged: (value) =>
                select(group: selection.group, state: value.single),
          ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final group in [
                  const TaskGroup('', '全部分组', []),
                  ...knownGroups,
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 5),
                    child: ChoiceChip(
                      label: Text(group.label),
                      showCheckmark: false,
                      selected: (selection.group ?? '') == group.key,
                      onSelected: (_) =>
                          select(group: group.key.isEmpty ? null : group.key),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (selection.group != null || query.isNotEmpty || isCustomSubstate)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 18),
              child: TextButton(
                onPressed: () =>
                    ref.read(taskCollectionFilterProvider.notifier).select(),
                child: const Text('清除所有筛选'),
              ),
            ),
          ),
        if (isCustomSubstate)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Align(
              alignment: Alignment.centerLeft,
              child: InputChip(
                label: Text(states[selection.state]!),
                onDeleted: () => select(group: selection.group, state: 'open'),
              ),
            ),
          ),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Text(
                    query.isEmpty ? '这个分区暂时没有事项' : '没有找到匹配的事项',
                    style: ZenTheme.emptyState,
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 100),
                  children: [
                    if (openSections != null) ...[
                      for (final section in [
                        (
                          label: '已过截止',
                          accent: ZenTheme.statusOverdue,
                          tasks: openSections.expired,
                        ),
                        (
                          label: '正在关注',
                          accent: ZenTheme.accentGreen,
                          tasks: openSections.active,
                        ),
                        (
                          label: '即将开放',
                          accent: ZenTheme.statusUpcoming,
                          tasks: openSections.upcoming,
                        ),
                        (
                          label: '之后关注与待补充',
                          accent: ZenTheme.textHeading,
                          tasks: openSections.laterAndPending,
                        ),
                      ])
                        if (section.tasks.isNotEmpty)
                          _TaskSectionCard(
                            title: '${section.label} · ${section.tasks.length}',
                            titleColor: section.accent,
                            tasks: section.tasks,
                            now: now,
                            showClosedBadge: false,
                            onOpen: (task) => showUnifiedItemDetails(
                              context,
                              ref,
                              unifiedTodoItem(task, now),
                            ),
                            onToggle: (task) =>
                                toggleWorkspaceTask(context, ref, task),
                            onArchive: (task) =>
                                archiveWorkspaceTask(context, ref, task),
                          ),
                    ] else
                      for (final group in doneGroups)
                        _TaskSectionCard(
                          title: '${group.label} · ${group.tasks.length}',
                          titleColor: ZenTheme.textHeading,
                          tasks: group.tasks,
                          now: now,
                          showClosedBadge: isDoneTab,
                          onOpen: (task) => showUnifiedItemDetails(
                            context,
                            ref,
                            unifiedTodoItem(task, now),
                          ),
                          onToggle: (task) =>
                              toggleWorkspaceTask(context, ref, task),
                          onArchive: (task) =>
                              archiveWorkspaceTask(context, ref, task),
                        ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _TaskSectionCard extends StatelessWidget {
  final String title;
  final Color titleColor;
  final List<TodoTask> tasks;
  final DateTime now;
  final bool showClosedBadge;
  final ValueChanged<TodoTask> onOpen;
  final Future<void> Function(TodoTask) onToggle;
  final Future<void> Function(TodoTask) onArchive;

  const _TaskSectionCard({
    required this.title,
    required this.titleColor,
    required this.tasks,
    required this.now,
    required this.showClosedBadge,
    required this.onOpen,
    required this.onToggle,
    required this.onArchive,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: const BorderSide(color: ZenTheme.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
              child: Text(
                title,
                style: ZenTheme.headingSection.copyWith(
                  fontSize: 14,
                  color: titleColor,
                ),
              ),
            ),
            for (final task in tasks)
              WorkspaceTaskRow(
                key: ValueKey(task.id),
                task: task,
                now: now,
                onOpen: () => onOpen(task),
                onToggle: () async => onToggle(task),
                onArchive: () async => onArchive(task),
              ),
          ],
        ),
      ),
      ),
    );
  }
}
