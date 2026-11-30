import 'package:bloom/features/todolist/data/models/task_model.dart';
import 'package:bloom/features/todolist/domain/todo_reminder_service.dart';
import 'package:flutter_test/flutter_test.dart';

TaskModel task({
  int id = 1,
  String tag = 'Basic',
  DateTime? dateTime,
  bool enabled = true,
  bool completed = false,
}) =>
    TaskModel(
      taskId: id,
      title: 'Task $id',
      dateTime: dateTime ?? DateTime(2026, 12, 5, 10),
      description: '',
      tags: tag,
      isRepeat: false,
      isTime: enabled,
      isChecked: completed,
    );

void main() {
  group('TodoReminderPlanner', () {
    const planner = TodoReminderPlanner();
    const capacityPlanner = TodoReminderCapacityPlanner();
    final now = DateTime(2026, 12, 1, 9);

    test('keeps the selected date and time without a five-minute offset', () {
      final selected = DateTime(2026, 12, 5, 10);
      final plan = planner.plan(
        tasks: [task(dateTime: selected)],
        now: now,
        capacity: 4,
      );

      expect(plan.scheduled.single.dateTime, selected);
    });

    test('omits disabled, completed, and past tasks', () {
      final plan = planner.plan(
        tasks: [
          task(enabled: false),
          task(id: 2, completed: true),
          task(id: 3, dateTime: now),
          task(id: 4),
        ],
        now: now,
        capacity: 4,
      );

      expect(plan.scheduled.map((item) => item.taskId), [4]);
    });

    test('prioritizes Important at the same delivery time and defers the rest',
        () {
      final sameTime = DateTime(2026, 12, 5, 10);
      final plan = planner.plan(
        tasks: [
          task(dateTime: sameTime),
          task(id: 2, tag: 'Important', dateTime: sameTime),
          task(id: 3, tag: 'legacy', dateTime: sameTime),
        ],
        now: now,
        capacity: 1,
      );

      expect(plan.scheduled.single.taskId, 2);
      expect(plan.deferred.map((item) => item.taskId), [1, 3]);
    });

    test('unknown legacy tags fall back to Basic priority', () {
      expect(todoReminderPriority('legacy'), TodoReminderPriority.basic);
      expect(todoReminderPriority('Basic'), TodoReminderPriority.basic);
      expect(todoReminderPriority('Important'), TodoReminderPriority.important);
    });

    test('leaves an equivalent scheduling opportunity for Basic tasks', () {
      final sameTime = DateTime(2026, 12, 5, 10);
      final plan = planner.plan(
        tasks: [
          task(tag: 'Important', dateTime: sameTime),
          task(id: 2, tag: 'Important', dateTime: sameTime),
          task(id: 3, tag: 'Important', dateTime: sameTime),
          task(id: 4, dateTime: sameTime),
        ],
        now: now,
        capacity: 2,
      );

      expect(plan.scheduled.map((item) => item.taskId), [1, 4]);
      expect(plan.deferred.map((item) => item.taskId), [2, 3]);
    });

    test('shares pending capacity by active task and habit demand', () {
      final shared = capacityPlanner.plan(
        capacity: 8,
        taskDemand: 10,
        habitDemand: 10,
      );
      expect(shared.tasks, 4);
      expect(shared.habits, 4);

      final noHabitDemand = capacityPlanner.plan(
        capacity: 8,
        taskDemand: 2,
        habitDemand: 0,
      );
      expect(noHabitDemand.tasks, 2);
      expect(noHabitDemand.habits, 0);

      final noCapacity = capacityPlanner.plan(
        capacity: 0,
        taskDemand: 2,
        habitDemand: 3,
      );
      expect(noCapacity.tasks, 0);
      expect(noCapacity.habits, 0);
    });

    test('notification ids are stable and outside habit and Pomodoro ranges',
        () {
      final id = TaskNotificationIdentity.forTask(12345678);

      expect(id, TaskNotificationIdentity.forTask(12345678));
      expect(id, inInclusiveRange(100000000, 199999999));
      expect(id, lessThan(1000000000));
    });

    test('task notification identities are account scoped', () {
      final accountA = TaskNotificationIdentity.forTask(17, userId: 'uid-A');
      final accountB = TaskNotificationIdentity.forTask(17, userId: 'uid-B');
      expect(accountA, isNot(accountB));
      expect(
        accountA,
        TaskNotificationIdentity.forTask(17, userId: 'uid-A'),
      );
    });

    test('plans dates through month, year, and DST boundary values unchanged',
        () {
      final values = [
        DateTime(2026, 12, 31, 23, 59),
        DateTime(2027, 1, 1, 0, 1),
        DateTime(2027, 3, 14, 2, 30),
      ];
      final plan = planner.plan(
        tasks: [
          for (var i = 0; i < values.length; i++)
            task(id: i, dateTime: values[i]),
        ],
        now: DateTime(2026, 12),
        capacity: 4,
      );

      expect(plan.scheduled.map((item) => item.dateTime), values);
    });
  });
}
