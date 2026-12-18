import 'package:flutter/material.dart';

import '../../core/theme/zen_theme.dart';
import '../../models/todo_task.dart';
import '../../services/today_list_service.dart';

/// The first thing on Today: current tasks and soon-opening work to plan for.
/// The card deliberately describes the task and its context;
/// it does not try to choose a next task for the student.
class TodayTodoBoard extends StatefulWidget {
  static const int collapsedPreviewLimit = 3;
  final List<TodoTask> todos;
  final DateTime now;
  final String emptyText;
  final ValueChanged<TodoTask> onToggle;
  final ValueChanged<TodoTask> onOpen;
  final ValueChanged<TodoTask> onEdit;
  final ValueChanged<TodoTask> onClose;
  final bool collapsible;
  final bool initiallyExpanded;

  const TodayTodoBoard({
    super.key,
    required this.todos,
    required this.now,
    required this.emptyText,
    required this.onToggle,
    required this.onOpen,
    required this.onEdit,
    required this.onClose,
    this.collapsible = false,
    this.initiallyExpanded = true,
  });

  @override
  State<TodayTodoBoard> createState() => _TodayTodoBoardState();
}

class _TodayTodoBoardState extends State<TodayTodoBoard> {
  late bool _expanded = widget.initiallyExpanded;

  List<TodoTask> get _collapsedTodos => [
    for (var index = 0; index < widget.todos.length; index++)
      // Keep imminent deadlines and undated open tasks visible even when they
      // fall below the ordinary preview. Preserve the original deadline order.
      if (index < TodayTodoBoard.collapsedPreviewLimit ||
          TodayListService.isDueSoon(widget.todos[index], widget.now) ||
          (!widget.todos[index].isCompleted &&
              widget.todos[index].deadline == null))
        widget.todos[index],
  ];

  @override
  Widget build(BuildContext context) {
    final collapsedTodos = _collapsedTodos;
    final visibleTodos = widget.collapsible && !_expanded
        ? collapsedTodos
        : widget.todos;
    final today = calendarDate(widget.now);
    final tomorrow = today.add(const Duration(days: 1));
    final dueToday = visibleTodos
        .where(
          (todo) =>
              todo.deadline != null && calendarDate(todo.deadline!) == today,
        )
        .toList();
    final dueTomorrow = visibleTodos
        .where(
          (todo) =>
              todo.deadline != null && calendarDate(todo.deadline!) == tomorrow,
        )
        .toList();
    final urgentIds = {
      ...dueToday,
      ...dueTomorrow,
    }.map((todo) => todo.id).toSet();
    final others = visibleTodos
        .where((todo) => !urgentIds.contains(todo.id))
        .toList();
    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: ZenTheme.borderSubtle),
      ),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '待办 (${widget.todos.length})',
                    style: ZenTheme.headingSection.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.todos.length > collapsedTodos.length &&
                    widget.collapsible)
                  TextButton(
                    onPressed: () => setState(() => _expanded = !_expanded),
                    style: TextButton.styleFrom(
                      foregroundColor: ZenTheme.textMuted,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(
                      _expanded ? '收起待办' : '查看全部待办 (${widget.todos.length})',
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            if (widget.todos.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(widget.emptyText, style: ZenTheme.labelMedium),
              )
            else ...[
              if (dueToday.isNotEmpty)
                _deadlineGroup('今天截止', dueToday, today: true),
              if (dueTomorrow.isNotEmpty) _deadlineGroup('明天截止', dueTomorrow),
              if (others.isNotEmpty && urgentIds.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 18, 0, 2),
                  child: Text(
                    '其他待办',
                    style: ZenTheme.labelSmall.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ..._items(others),
            ],
          ],
        ),
      ),
    );
  }

  Widget _deadlineGroup(
    String label,
    List<TodoTask> values, {
    bool today = false,
  }) => Container(
    margin: const EdgeInsets.only(top: 10),
    padding: const EdgeInsets.fromLTRB(8, 12, 4, 2),
    decoration: BoxDecoration(
      color: today ? const Color(0xFFFFF7E9) : const Color(0xFFF2F6F2),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Row(
            children: [
              Icon(
                today ? Icons.schedule_rounded : Icons.event_outlined,
                size: 15,
                color: today ? const Color(0xFF895D22) : ZenTheme.accentGreen,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: ZenTheme.labelSmall.copyWith(
                  fontWeight: FontWeight.w700,
                  color: today ? const Color(0xFF895D22) : ZenTheme.accentGreen,
                ),
              ),
            ],
          ),
        ),
        ..._items(values, urgent: true),
      ],
    ),
  );

  List<Widget> _items(List<TodoTask> visibleTodos, {bool urgent = false}) {
    final children = <Widget>[];
    for (var index = 0; index < visibleTodos.length; index++) {
      final todo = visibleTodos[index];
      children.add(
        _TodayTodoRow(
          todo: todo,
          now: widget.now,
          urgent: urgent,
          onToggle: () => widget.onToggle(todo),
          onOpen: () => widget.onOpen(todo),
          onEdit: () => widget.onEdit(todo),
          onClose: () => widget.onClose(todo),
        ),
      );
      if (index < visibleTodos.length - 1) {
        children.add(
          const Divider(height: 1, indent: 48, color: ZenTheme.borderSubtle),
        );
      }
    }
    return children;
  }
}

class _TodayTodoRow extends StatelessWidget {
  final TodoTask todo;
  final DateTime now;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onClose;
  final bool urgent;

  const _TodayTodoRow({
    required this.todo,
    required this.now,
    required this.onToggle,
    required this.onOpen,
    required this.onEdit,
    required this.onClose,
    this.urgent = false,
  });

  @override
  Widget build(BuildContext context) {
    final reasonParts = TodayListService.reason(todo, now)
        .split(' · ')
        .where(
          (part) =>
              !const ['持续待办', '开始关注', '已开放'].contains(part) &&
              !(urgent && const ['今天截止', '明天截止'].contains(part)),
        )
        .toList();
    final details = <String>[
      if (reasonParts.isNotEmpty) reasonParts.join(' · '),
      // Explicit times belong to the schedule cue, which projects recurrence
      // overrides. A source timestamp here could contradict a moved class.
      if (todo.estimatedMinutes != null) '约 ${todo.estimatedMinutes} 分钟',
      if (todo.context.nextStep.isEmpty && todo.context.progress.isNotEmpty)
        '上次做到：${todo.context.progress}',
    ];
    final showDateStatus =
        todo.context.informationStatus == InformationStatus.tentative ||
        todo.context.informationStatus == InformationStatus.awaiting;
    return Material(
      color: ZenTheme.transparent,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        minVerticalPadding: 12,
        horizontalTitleGap: 8,
        leading: _TapTargetCheckbox(
          value: todo.isCompleted,
          onChanged: onToggle,
        ),
        title: Text(
          todo.title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style:
              ZenTheme.textStyle(
                fontSize: urgent ? 16 : 15,
                fontWeight: urgent ? FontWeight.w600 : FontWeight.w500,
                height: 1.4,
              ).copyWith(
                decoration: todo.isCompleted
                    ? TextDecoration.lineThrough
                    : null,
                color: todo.isCompleted ? ZenTheme.textMuted : null,
              ),
        ),
        subtitle: todo.isCompleted
            ? Text('已完成', style: ZenTheme.labelSmall)
            : details.isEmpty &&
                  todo.context.nextStep.isEmpty &&
                  !showDateStatus
            ? null
            : Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: details.join(' · ')),
                          if (showDateStatus)
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: Padding(
                                padding: EdgeInsets.only(
                                  left: details.isEmpty ? 0 : 6,
                                ),
                                child: Tooltip(
                                  message:
                                      '${todo.context.informationStatus.label}${todo.context.verifiedAt == null ? '' : ' · ${todo.context.verifiedAt!.month}/${todo.context.verifiedAt!.day} 核查'}',
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          todo.context.informationStatus ==
                                              InformationStatus.tentative
                                          ? const Color(0xFFF7F2E8)
                                          : const Color(0xFFF0F3EE),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      todo.context.informationStatus.label,
                                      style: ZenTheme.labelSmall.copyWith(
                                        fontSize: 10,
                                        height: 1.3,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: ZenTheme.labelSmall.copyWith(
                        fontSize: 12,
                        height: 1.5,
                      ),
                    ),
                    if (todo.context.nextStep.isNotEmpty)
                      Text(
                        '下次接着：${todo.context.nextStep}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ZenTheme.labelSmall.copyWith(height: 1.5),
                      ),
                  ],
                ),
              ),
        trailing: PopupMenuButton<_TodayTodoAction>(
          icon: const Icon(
            Icons.more_horiz_rounded,
            size: 19,
            color: ZenTheme.textMuted,
          ),
          padding: EdgeInsets.zero,
          tooltip: '处理事项',
          onSelected: (action) {
            switch (action) {
              case _TodayTodoAction.edit:
                onEdit();
              case _TodayTodoAction.close:
                onClose();
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: _TodayTodoAction.edit, child: Text('类型与关注日期')),
            PopupMenuItem(value: _TodayTodoAction.close, child: Text('关闭事项')),
          ],
        ),
        onTap: onOpen,
      ),
    );
  }
}

/// Keeps the mark visually small while leaving a comfortable hit area around
/// it. The surrounding row remains the primary surface for opening details.
class _TapTargetCheckbox extends StatelessWidget {
  final bool value;
  final VoidCallback onChanged;

  const _TapTargetCheckbox({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ZenTheme.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(ZenTheme.radiusSm),
        onTap: onChanged,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: Checkbox(
              value: value,
              onChanged: (_) => onChanged(),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ),
      ),
    );
  }
}

enum _TodayTodoAction { edit, close }
