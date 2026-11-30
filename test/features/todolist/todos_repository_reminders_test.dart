import 'package:bloom/features/todolist/data/models/task_model.dart';
import 'package:bloom/features/todolist/data/repositories/todo/todos_api.dart';
import 'package:bloom/features/todolist/data/repositories/todo_history/todos_history_api.dart';
import 'package:bloom/features/todolist/domain/todo_reminder_service.dart';
import 'package:bloom/features/todolist/domain/todos_history_repository.dart';
import 'package:bloom/features/todolist/domain/todos_repository.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryTodosApi extends TodosApi {
  final tasks = <TaskModel>[];
  bool failWrites = false;

  @override
  Stream<List<TaskModel>> getTodos() => Stream.value(List.of(tasks));

  @override
  Future<void> saveTodo(TaskModel task) async {
    if (failWrites) throw StateError('write failed');
    final index = tasks.indexWhere((item) => item.taskId == task.taskId);
    if (index < 0) {
      tasks.add(task);
    } else {
      tasks[index] = task;
    }
  }

  @override
  Future<void> deleteTodo(String id) async {
    if (failWrites) throw StateError('write failed');
    tasks.removeWhere((item) => item.taskId == int.parse(id));
  }

  @override
  Future<int> clearCompleted() async => 0;

  @override
  Future<int> completeAll({required bool isCompleted}) async => 0;

  @override
  Future<void> saveFromBackup(List<TaskModel> restored) async {
    if (failWrites) throw StateError('write failed');
    tasks
      ..clear()
      ..addAll(restored);
  }
}

class _FakeReminderService implements TodoReminderService {
  final scheduled = <int, TaskModel>{};
  final calls = <String>[];
  TodoReminderStatus nextStatus = TodoReminderStatus.scheduledExact;

  @override
  Future<TodoReminderStatus> reconcileTask(TaskModel task) async {
    calls.add('reconcile:${task.taskId}');
    if (!task.isTime ||
        task.isChecked ||
        !task.dateTime.isAfter(DateTime.now())) {
      scheduled.remove(task.taskId);
    } else {
      scheduled[task.taskId] = task;
    }
    return nextStatus;
  }

  @override
  Future<void> cancelTask(int taskId) async {
    calls.add('cancel:$taskId');
    scheduled.remove(taskId);
  }

  @override
  Future<void> reconcileAll(Iterable<TaskModel> tasks) async {
    calls.add('reconcileAll');
    final active = tasks.toList();
    scheduled.removeWhere((id, _) => !active.any((task) => task.taskId == id));
    for (final task in active) {
      await reconcileTask(task);
    }
  }
}

class _MemoryHistoryApi extends TodosHistoryApi {
  _MemoryHistoryApi([this.tasks = const []]);

  final List<TaskModel> tasks;

  @override
  Stream<List<TaskModel>> getTodos() => Stream.value(tasks);

  @override
  Future<void> saveTodo(TaskModel taskModel) async {}

  @override
  Future<void> deleteTodo(String id) async {}

  @override
  Future<int> clearCompleted() async => 0;
}

TaskModel task({
  int id = 7,
  String title = 'Read a book',
  String tag = 'Basic',
  DateTime? dateTime,
  bool enabled = true,
  bool completed = false,
}) =>
    TaskModel(
      taskId: id,
      title: title,
      dateTime: dateTime ?? DateTime.now().add(const Duration(days: 1)),
      description: '',
      tags: tag,
      isRepeat: false,
      isTime: enabled,
      isChecked: completed,
    );

void main() {
  late _MemoryTodosApi api;
  late _FakeReminderService reminders;
  late TodosRepository repository;

  setUp(() {
    api = _MemoryTodosApi();
    reminders = _FakeReminderService();
    repository = TodosRepository(
      todosApi: api,
      historyRepository: TodosHistoryRepository(todosApi: _MemoryHistoryApi()),
      reminderService: reminders,
    );
  });

  test('creates after persistence and returns a degraded scheduling outcome',
      () async {
    reminders.nextStatus = TodoReminderStatus.denied;
    final outcome = await repository.createTodo(task());

    expect(api.tasks.single.taskId, 7);
    expect(reminders.scheduled, contains(7));
    expect(outcome, TodoReminderStatus.denied);
  });

  test('updates a changed priority and title under the same task identity',
      () async {
    await repository.createTodo(task());
    await repository.saveTodo(task(tag: 'Important', title: 'Updated'));

    expect(api.tasks.single.taskId, 7);
    expect(reminders.scheduled[7]?.title, 'Updated');
    expect(reminders.calls, ['reconcile:7', 'reconcile:7']);
  });

  test('completion cancels and reopening a future task restores its reminder',
      () async {
    await repository.createTodo(task());
    await repository.saveTodo(task(completed: true));
    expect(reminders.scheduled, isEmpty);

    await repository.saveTodo(task());
    expect(reminders.scheduled, contains(7));
  });

  test('repeated completion intent is idempotent from a stale task snapshot',
      () async {
    final stale = task();
    await repository.createTodo(stale);
    reminders.calls.clear();

    expect(await repository.setCompletion(stale, true), isTrue);
    expect(await repository.setCompletion(stale, true), isFalse);
    expect(api.tasks.single.isChecked, isTrue);
    expect(reminders.calls, ['reconcile:7']);
  });

  test('deletion cancels the schedule and undo through save restores it',
      () async {
    await repository.createTodo(task());
    await repository.deleteTodo('7');
    expect(reminders.scheduled, isEmpty);

    await repository.saveTodo(task());
    expect(reminders.scheduled, contains(7));
  });

  test('backup restore reconciles active tasks and removes orphan reminders',
      () async {
    await repository.createTodo(task());
    await repository.saveFromBackup([task(id: 8, title: 'Restored')]);

    expect(reminders.scheduled.keys, [8]);
  });

  test('failed persistence does not request notification work', () async {
    api.failWrites = true;

    await expectLater(repository.createTodo(task()), throwsStateError);
    expect(reminders.calls, isEmpty);
  });

  test('failed deletion restores the reminder for the still-persisted task',
      () async {
    await repository.createTodo(task());
    api.failWrites = true;

    await expectLater(repository.deleteTodo('7'), throwsStateError);

    expect(api.tasks, hasLength(1));
    expect(reminders.scheduled, contains(7));
  });

  test('duplicate creation is rejected without replacing the existing task',
      () async {
    await repository.createTodo(task());

    await expectLater(
      repository.createTodo(task(title: 'Duplicate')),
      throwsStateError,
    );
    expect(api.tasks.single.title, 'Read a book');
    expect(reminders.calls, ['reconcile:7']);
  });

  test('creation cannot reuse an identifier retained in deletion history',
      () async {
    repository = TodosRepository(
      todosApi: api,
      historyRepository: TodosHistoryRepository(
        todosApi: _MemoryHistoryApi([task()]),
      ),
      reminderService: reminders,
    );

    await expectLater(
      repository.createTodo(task(title: 'New')),
      throwsStateError,
    );
    expect(api.tasks, isEmpty);
    expect(reminders.calls, isEmpty);
  });

  test(
      'concurrent task writes serialize and leave the final persisted version scheduled',
      () async {
    await repository.createTodo(task());
    await Future.wait([
      repository.saveTodo(task(title: 'First edit')),
      repository.saveTodo(task(title: 'Last edit')),
    ]);

    expect(api.tasks.single.title, 'Last edit');
    expect(reminders.scheduled[7]?.title, 'Last edit');
  });
}
