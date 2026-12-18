import '../models/todo_task.dart';
import '../models/reminder_rule.dart';
import 'today_list_service.dart';
import 'workbench_service.dart';

class TaskCollectionService {
  static const states = {
    'all': '全部状态',
    'open': '全部未完成',
    'active': '正在关注',
    'upcoming': '即将开放',
    'later': '之后关注',
    'expired': '已过截止',
    'pending': '待补充',
    'done': '已完成',
    'archived': '已关闭',
    'done_all': '已完成',
  };

  static ({
    List<TodoTask> expired,
    List<TodoTask> active,
    List<TodoTask> upcoming,
    List<TodoTask> laterAndPending,
  }) splitOpenSections({
    required List<TodoTask> openTasks,
    required DateTime now,
    required List<ReminderRule> rules,
  }) {
    final projected = TodayListService.build(
      todos: openTasks,
      rules: rules,
      now: now,
    );
    final allowedIds = openTasks.map((t) => t.id).toSet();
    final seen = <String>{};
    List<TodoTask> pick(List<TodoTask> items) {
      final result = <TodoTask>[];
      for (final item in items) {
        if (allowedIds.contains(item.id) && seen.add(item.id)) {
          result.add(item);
        }
      }
      return result;
    }

    final expired = pick(projected.expired);
    final active = pick(projected.actionable);
    final upcoming = pick(projected.upcoming);
    final laterAndPending = [
      ...pick(projected.later),
      ...pick(projected.pending),
      for (final task in openTasks)
        if (!seen.contains(task.id)) task,
    ];
    return (
      expired: expired,
      active: active,
      upcoming: upcoming,
      laterAndPending: laterAndPending,
    );
  }

  static List<TodoTask> select({
    required List<TodoTask> tasks,
    required DateTime now,
    required List<ReminderRule> rules,
    String state = 'all',
    String? group,
    String query = '',
  }) {
    final projected = TodayListService.build(
      todos: tasks,
      rules: rules,
      now: now,
    );
    final source = switch (state) {
      'all' => tasks,
      'active' => projected.actionable,
      'upcoming' => projected.upcoming,
      'later' => projected.later,
      'expired' => projected.expired,
      'pending' => projected.pending,
      'done' => tasks.where((t) => t.isCompleted && !t.isArchived).toList(),
      'archived' => tasks.where((t) => t.isArchived).toList(),
      'done_all' => tasks.where((t) => t.isCompleted || t.isArchived).toList(),
      _ => tasks.where((t) => !t.isCompleted && !t.isArchived).toList(),
    };
    final needle = query.trim().toLowerCase();
    return source
        .where(
          (task) =>
              (group == null || WorkbenchService.groupKey(task) == group) &&
              (needle.isEmpty ||
                  '${task.title} ${task.searchableContext}'
                      .toLowerCase()
                      .contains(needle)),
        )
        .toList()
      ..sort(compare);
  }

  static int compare(TodoTask a, TodoTask b) {
    int rank(TodoTask t) => t.isArchived
        ? 2
        : t.isCompleted
        ? 1
        : 0;
    final status = rank(a).compareTo(rank(b));
    if (status != 0) return status;
    if (a.isArchived) return TodayListService.compare(a, b);
    if (a.isCompleted && !a.isArchived) {
      final left = a.completedAt;
      final right = b.completedAt;
      if (left != null && right != null) {
        final completed = right.compareTo(left);
        if (completed != 0) return completed;
      } else if (left != null) {
        return -1;
      } else if (right != null) {
        return 1;
      }
    }
    if (rank(a) > 0) {
      final created = b.createdAt.compareTo(a.createdAt);
      return created != 0 ? created : a.id.compareTo(b.id);
    }
    return TodayListService.compare(a, b);
  }
}
