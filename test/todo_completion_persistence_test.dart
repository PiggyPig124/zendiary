import 'package:flutter_test/flutter_test.dart';
import 'package:zendiary/models/reminder_rule.dart';
import 'package:zendiary/models/todo_task.dart';
import 'package:zendiary/services/runtime_reminder_service.dart';

void main() {
  test('completion timestamp survives JSON backup round trip', () {
    final completedAt = DateTime(2026, 9, 13, 9, 30, 12);
    final task = TodoTask(
      id: 'done',
      title: '完成测试',
      createdAt: DateTime(2026, 9, 12),
      isCompleted: true,
      completedAt: completedAt,
    );

    final restored = TodoTask.fromJson(task.toJson());

    expect(restored.isCompleted, isTrue);
    expect(restored.completedAt, completedAt);
    expect(restored.toJson()['completedAt'], completedAt.toIso8601String());
  });

  test('legacy completed task without completedAt stays undated', () {
    final task = TodoTask.fromJson({
      'id': 'legacy-done',
      'title': '旧完成项',
      'createdAt': '2026-09-01T08:00:00',
      'isCompleted': true,
    });

    expect(task.isCompleted, isTrue);
    expect(task.completedAt, isNull);
    expect(task.toJson()['completedAt'], isNull);
  });

  test(
    'open to complete transition stamps, and undo clears, the timestamp',
    () {
      final task = TodoTask(
        id: 'transition',
        title: '切换状态',
        createdAt: DateTime(2026, 9, 13),
      );

      final before = DateTime.now();
      task.isCompleted = true;
      final after = DateTime.now();

      expect(task.completedAt, isNotNull);
      expect(
        task.completedAt!.isAfter(before.subtract(const Duration(seconds: 1))),
        isTrue,
      );
      expect(
        task.completedAt!.isBefore(after.add(const Duration(seconds: 1))),
        isTrue,
      );

      task.isCompleted = false;
      expect(task.completedAt, isNull);
    },
  );

  test(
    'copyWith preserves existing completion and supports an explicit time',
    () {
      final originalTime = DateTime(2026, 9, 13, 10);
      final replacementTime = DateTime(2026, 9, 13, 11);
      final task = TodoTask(
        id: 'copy',
        title: '编辑完成项',
        createdAt: DateTime(2026, 9, 13),
        isCompleted: true,
        completedAt: originalTime,
      );

      expect(task.copyWith(title: '改名').completedAt, originalTime);
      expect(
        task.copyWith(completedAt: replacementTime).completedAt,
        replacementTime,
      );
      expect(task.copyWith(isCompleted: false).completedAt, isNull);
      expect(
        task
            .copyWith(isCompleted: false)
            .copyWith(isCompleted: true)
            .completedAt,
        isNotNull,
      );
    },
  );

  test('recurring reset clears the previous occurrence timestamp', () {
    final completedAt = DateTime(2026, 9, 12, 20);
    final task = TodoTask(
      id: 'daily',
      title: '每日任务',
      createdAt: DateTime(2026, 9, 1),
      isCompleted: true,
      completedAt: completedAt,
    );
    final rule = ReminderRule(
      id: 'daily-rule',
      targetType: 'todo',
      targetId: task.id,
      scheduleType: 'daily',
      title: task.title,
    );

    final reset = RuntimeReminderService.computeRecurringTodoResets(
      [task],
      [rule],
      DateTime(2026, 9, 13, 8),
    );

    expect(reset, hasLength(1));
    expect(reset.single.isCompleted, isFalse);
    expect(reset.single.completedAt, isNull);
  });
}
