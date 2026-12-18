import '../models/diary_entry.dart';
import '../models/reminder_rule.dart';
import '../models/todo_task.dart';
import 'today_focus_service.dart';
import 'today_list_service.dart';

class TaskGroup {
  final String key;
  final String label;
  final List<TodoTask> tasks;
  const TaskGroup(this.key, this.label, this.tasks);
}

class TaskMilestone {
  final TodoTask task;
  final DateTime at;
  final bool opening;
  const TaskMilestone(this.task, this.at, {this.opening = false});
}

class WorkbenchOverview {
  final TodayList list;
  final List<TaskGroup> groups;
  final TodayFocus schedule;
  final List<TaskMilestone> milestones;
  const WorkbenchOverview({
    required this.list,
    required this.groups,
    required this.schedule,
    required this.milestones,
  });
}

/// Home describes ongoing work, explicit commitments and task distribution.
/// Completion, schedules and source facts stay in the existing models.
class WorkbenchService {
  static String groupKey(TodoTask todo) {
    if (todo.courseCode.isNotEmpty) return 'course:${todo.courseCode}';
    if (todo.category == 'course' || todo.category == 'study') return 'study';
    if (!const ['general', 'personal', 'todo', ''].contains(todo.category)) {
      return 'category:${todo.category}';
    }
    return 'personal';
  }

  static String groupLabel(String key) => switch (key) {
    'personal' => '生活与其他',
    'study' => '其他学习事项',
    _ => key.contains(':') ? key.substring(key.indexOf(':') + 1) : key,
  };

  static List<TaskGroup> group(Iterable<TodoTask> tasks) {
    final groups = <String, List<TodoTask>>{};
    for (final task in tasks) {
      groups.putIfAbsent(groupKey(task), () => []).add(task);
    }
    final keys = groups.keys.toList()
      ..sort((a, b) {
        if (a == b) return 0;
        if (a == 'personal') return 1;
        if (b == 'personal') return -1;
        return groupLabel(a).compareTo(groupLabel(b));
      });
    return [
      for (final key in keys) TaskGroup(key, groupLabel(key), groups[key]!),
    ];
  }

  static String displayTitle(TodoTask task) {
    if (task.courseCode.isEmpty) return task.title;
    final result = task.title
        .replaceFirst(
          RegExp(r'\[' + RegExp.escape(task.courseCode) + r'\]\s*'),
          '',
        )
        .trim();
    return result.isEmpty ? task.title : result;
  }

  static WorkbenchOverview build({
    required List<TodoTask> tasks,
    required List<DiaryEntry> events,
    required List<ReminderRule> rules,
    required DateTime now,
  }) {
    final list = TodayListService.build(todos: tasks, rules: rules, now: now);
    // A real, user-written progress update is useful continuity, not a task recommendation.
    final ongoing = [...list.actionable]
      ..sort((a, b) {
        final left = a.context.progressUpdatedAt;
        final right = b.context.progressUpdatedAt;
        if (left != null && right != null) return right.compareTo(left);
        if (left != null) return -1;
        if (right != null) return 1;
        final attention = (a.attentionDate ?? a.createdAt).compareTo(
          b.attentionDate ?? b.createdAt,
        );
        return attention != 0 ? attention : a.id.compareTo(b.id);
      });
    final milestones = <TaskMilestone>[];
    final horizon = now.add(const Duration(days: 30));
    for (final task in tasks.where((t) => !t.isCompleted && !t.isArchived)) {
      if (task.opensAt case final DateTime at) {
        if (at.isAfter(now) && !at.isAfter(horizon)) {
          milestones.add(TaskMilestone(task, at, opening: true));
        }
      }
      if (task.deadline case final DateTime at) {
        if (at.isAfter(now) && !at.isAfter(horizon)) {
          milestones.add(TaskMilestone(task, at));
        }
      }
    }
    milestones.sort((a, b) => a.at.compareTo(b.at));
    return WorkbenchOverview(
      list: list,
      groups: group(ongoing),
      milestones: milestones,
      schedule: TodayFocusService.build(
        now: now,
        events: events,
        todos: tasks,
        rules: rules,
      ),
    );
  }
}
