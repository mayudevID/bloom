import '../data/models/task_model.dart';

enum TodoReminderStatus {
  scheduledExact,
  scheduledInexact,
  disabled,
  invalid,
  past,
  denied,
  deferred,
  failed,
}

enum TodoReminderPriority { important, basic }

TodoReminderPriority todoReminderPriority(String storedTag) =>
    storedTag == 'Important'
        ? TodoReminderPriority.important
        : TodoReminderPriority.basic;

class TodoReminderPlan {
  const TodoReminderPlan({required this.scheduled, required this.deferred});

  final List<TaskModel> scheduled;
  final List<TaskModel> deferred;
}

class TodoReminderCapacity {
  const TodoReminderCapacity({required this.tasks, required this.habits});

  final int tasks;
  final int habits;
}

class TodoReminderCapacityPlanner {
  const TodoReminderCapacityPlanner();

  TodoReminderCapacity plan({
    required int capacity,
    required int taskDemand,
    required int habitDemand,
  }) {
    if (capacity <= 0 || taskDemand + habitDemand == 0) {
      return const TodoReminderCapacity(tasks: 0, habits: 0);
    }
    if (capacity == 1) {
      return TodoReminderCapacity(
        tasks: taskDemand > 0 ? 1 : 0,
        habits: taskDemand > 0 ? 0 : 1,
      );
    }
    if (taskDemand == 0) {
      return TodoReminderCapacity(
        tasks: 0,
        habits: habitDemand.clamp(0, capacity).toInt(),
      );
    }
    if (habitDemand == 0) {
      return TodoReminderCapacity(
        tasks: taskDemand.clamp(0, capacity).toInt(),
        habits: 0,
      );
    }

    var taskSlots = (capacity * taskDemand / (taskDemand + habitDemand))
        .round()
        .clamp(1, capacity - 1)
        .toInt();
    taskSlots = taskSlots.clamp(0, taskDemand).toInt();
    final habitSlots = habitDemand.clamp(0, capacity - taskSlots).toInt();
    taskSlots = taskDemand.clamp(0, capacity - habitSlots).toInt();
    return TodoReminderCapacity(tasks: taskSlots, habits: habitSlots);
  }
}

class TodoReminderPlanner {
  const TodoReminderPlanner();

  TodoReminderPlan plan({
    required Iterable<TaskModel> tasks,
    required DateTime now,
    required int capacity,
  }) {
    final candidates = tasks
        .where(
          (task) =>
              task.isTime && !task.isChecked && task.dateTime.isAfter(now),
        )
        .toList()
      ..sort((a, b) {
        final timeOrder = a.dateTime.compareTo(b.dateTime);
        if (timeOrder != 0) return timeOrder;
        final aPriority = todoReminderPriority(a.tags).index;
        final bPriority = todoReminderPriority(b.tags).index;
        return aPriority.compareTo(bPriority);
      });
    final count = capacity.clamp(0, candidates.length);
    final scheduled = candidates.take(count).toList();
    if (count > 1 &&
        scheduled.every(
          (task) =>
              todoReminderPriority(task.tags) == TodoReminderPriority.important,
        )) {
      final lastSlot = scheduled.last.dateTime;
      final basicIndex = candidates.indexWhere(
        (task) =>
            todoReminderPriority(task.tags) == TodoReminderPriority.basic &&
            task.dateTime.isAtSameMomentAs(lastSlot),
      );
      if (basicIndex >= count) scheduled[count - 1] = candidates[basicIndex];
    }
    final scheduledSet = scheduled.toSet();
    return TodoReminderPlan(
      scheduled: List.unmodifiable(scheduled),
      deferred: List.unmodifiable(
        candidates.where((task) => !scheduledSet.contains(task)),
      ),
    );
  }
}

class TaskNotificationIdentity {
  const TaskNotificationIdentity._();

  static int forTask(int taskId, {String? userId}) {
    if (userId == null) return 100000000 + taskId.abs() % 100000000;
    var hash = 0x811c9dc5;
    for (final unit in '$userId:task:$taskId'.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
    }
    return 100000000 + hash % 100000000;
  }
}

abstract class TodoReminderService {
  Future<TodoReminderStatus> reconcileTask(TaskModel task);
  Future<void> cancelTask(int taskId);
  Future<void> reconcileAll(Iterable<TaskModel> tasks);
}
