import '../data/models/task_model.dart';
import '../data/repositories/todo/todos_api.dart';
import 'todos_history_repository.dart';
import 'todo_reminder_service.dart';

class TodosRepository {
  TodosRepository({
    required TodosApi todosApi,
    required TodosHistoryRepository historyRepository,
    required TodoReminderService reminderService,
  })  : _todosApi = todosApi,
        _historyRepository = historyRepository,
        _reminderService = reminderService;

  final TodosApi _todosApi;
  final TodosHistoryRepository _historyRepository;
  final TodoReminderService _reminderService;
  Future<void> _mutationQueue = Future<void>.value();

  Stream<List<TaskModel>> getTodos() => _todosApi.getTodos();
  Future<TodoReminderStatus> saveTodo(TaskModel todo) => _serialize(() async {
        await _todosApi.saveTodo(todo);
        return _reminderService.reconcileTask(todo);
      });

  Future<TodoReminderStatus> createTodo(TaskModel todo) => _serialize(() async {
        final current = await getTodos().first;
        final history = await _historyRepository.getTodos().first;
        if (current.any((item) => item.taskId == todo.taskId) ||
            history.any((item) => item.taskId == todo.taskId)) {
          throw StateError('Duplicate task identifier. Please try again.');
        }
        await _todosApi.saveTodo(todo);
        return _reminderService.reconcileTask(todo);
      });

  Future<void> deleteTodo(String id) => _serialize(() async {
        final taskId = int.tryParse(id);
        TaskModel? existing;
        if (taskId != null) {
          for (final task in await getTodos().first) {
            if (task.taskId == taskId) existing = task;
          }
          await _reminderService.cancelTask(taskId);
        }
        try {
          await _todosApi.deleteTodo(id);
        } on Object {
          // Restore the reminder if storage rejected the deletion after the
          // operating-system request had already been cancelled.
          if (existing != null) await _reminderService.reconcileTask(existing);
          rethrow;
        }
        await _reminderService.reconcileAll(await getTodos().first);
      });
  Future<int> clearCompleted() => _serialize(() async {
        final result = await _todosApi.clearCompleted();
        await _reminderService.reconcileAll(await getTodos().first);
        return result;
      });
  Future<int> completeAll({required bool isCompleted}) =>
      _todosApi.completeAll(isCompleted: isCompleted);
  Future<void> saveFromBackup(List<TaskModel> listTask) => _serialize(() async {
        await _todosApi.saveFromBackup(listTask);
        await _reminderService.reconcileAll(listTask);
      });

  Future<void> reconcileReminders() async {
    await _reminderService.reconcileAll(await getTodos().first);
  }

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _mutationQueue.then((_) => operation());
    _mutationQueue =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }
}
