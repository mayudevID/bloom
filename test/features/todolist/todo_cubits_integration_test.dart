import 'dart:convert';

import 'package:bloom/features/todolist/data/models/task_model.dart';
import 'package:bloom/features/todolist/data/repositories/todo/local_storage_todos_api.dart';
import 'package:bloom/features/todolist/data/repositories/todo_history/todos_history_api.dart';
import 'package:bloom/features/todolist/domain/todo_reminder_service.dart';
import 'package:bloom/features/todolist/domain/todos_history_repository.dart';
import 'package:bloom/features/todolist/domain/todos_repository.dart';
import 'package:bloom/features/todolist/presentation/bloc/add_todo/add_todo_cubit.dart';
import 'package:bloom/features/todolist/presentation/bloc/edit_todo/edit_todo_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingReminderService extends TodoReminderService {
  final schedules = <int, TaskModel>{};
  TodoReminderStatus status = TodoReminderStatus.scheduledExact;

  @override
  Future<TodoReminderStatus> reconcileTask(TaskModel task) async {
    if (task.isTime &&
        !task.isChecked &&
        task.dateTime.isAfter(DateTime.now())) {
      schedules[task.taskId] = task;
    } else {
      schedules.remove(task.taskId);
    }
    return status;
  }

  @override
  Future<void> cancelTask(int taskId) async => schedules.remove(taskId);

  @override
  Future<void> reconcileAll(Iterable<TaskModel> tasks) async {
    schedules.clear();
    for (final task in tasks) {
      await reconcileTask(task);
    }
  }
}

class _EmptyHistoryApi extends TodosHistoryApi {
  @override
  Stream<List<TaskModel>> getTodos() => Stream.value(const []);

  @override
  Future<void> saveTodo(TaskModel taskModel) async {}

  @override
  Future<void> deleteTodo(String id) async {}

  @override
  Future<int> clearCompleted() async => 0;
}

void main() {
  late SharedPreferences preferences;
  late _RecordingReminderService reminders;
  late TodosRepository repository;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    reminders = _RecordingReminderService();
    repository = TodosRepository(
      todosApi: LocalStorageTodosApi(plugin: preferences),
      historyRepository: TodosHistoryRepository(todosApi: _EmptyHistoryApi()),
      reminderService: reminders,
    );
  });

  test('AddTodoCubit persists once and reports denied reminder separately',
      () async {
    reminders.status = TodoReminderStatus.denied;
    final cubit = AddTodoCubit(todosRepository: repository);
    cubit.titleChanged('Submit monthly report');
    cubit.timeChanged(DateTime.now().add(const Duration(days: 1)));

    await Future.wait([cubit.saveTodo(), cubit.saveTodo()]);

    final saved = await repository.getTodos().first;
    expect(saved, hasLength(1));
    expect(saved.single.title, 'Submit monthly report');
    expect(cubit.state.reminderStatus, TodoReminderStatus.denied);
    expect(cubit.state.saveError, isNull);
    await cubit.close();
  });

  test(
      'AddTodoCubit requires a selected future time only when reminder is enabled',
      () async {
    final cubit = AddTodoCubit(todosRepository: repository);
    cubit.titleChanged('No reminder task');
    await cubit.saveTodo();
    expect(cubit.state.saveError, contains('Choose a reminder date and time'));

    cubit.isTimeChanged(false);
    await cubit.saveTodo();
    expect(await repository.getTodos().first, hasLength(1));
    expect(reminders.schedules, isEmpty);
    await cubit.close();
  });

  test('EditTodoCubit persists priority and title changes before scheduling',
      () async {
    final task = TaskModel(
      taskId: 12,
      title: 'Old title',
      dateTime: DateTime.now().add(const Duration(days: 2)),
      description: 'Old description',
      tags: 'Basic',
      isRepeat: false,
      isTime: true,
      isChecked: false,
    );
    await repository.createTodo(task);
    final cubit = EditTodoCubit(todosRepository: repository, taskModel: task);
    cubit.titleChanged('New title');
    cubit.tagsChanged('Important');

    await cubit.saveTodo();

    final saved = (await repository.getTodos().first).single;
    expect(saved.title, 'New title');
    expect(saved.tags, 'Important');
    expect(reminders.schedules[12]?.tags, 'Important');
    expect(cubit.state.editTodoStatus, EditTodoStatus.saved);
    await cubit.close();
  });

  test('legacy task JSON and isRepeat remain compatible through local storage',
      () async {
    final legacyTask = TaskModel(
      taskId: 91,
      title: 'Legacy',
      dateTime: DateTime(2026, 12, 5, 10),
      description: 'Stored before reminders v2',
      tags: 'Important',
      isRepeat: true,
      isTime: true,
      isChecked: false,
    );
    SharedPreferences.setMockInitialValues({
      LocalStorageTodosApi.kTodosCollectionKey:
          json.encode([legacyTask.toJson()]),
    });
    final restoredPreferences = await SharedPreferences.getInstance();
    final restoredApi = LocalStorageTodosApi(plugin: restoredPreferences);

    final restored = (await restoredApi.getTodos().first).single;
    expect(restored.isRepeat, isTrue);
    expect(restored.taskId, 91);
    expect(restored.dateTime, legacyTask.dateTime);
    await expectLater(
      restoredApi.saveFromBackup([legacyTask, legacyTask.copyWith()]),
      throwsStateError,
    );
    expect((await restoredApi.getTodos().first).single.taskId, 91);
  });
}
