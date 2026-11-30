import '../data/models/task_model.dart';
import '../data/repositories/todo/todos_api.dart';
import '../../../core/database/sqlite_feature_apis.dart';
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

  Future<bool> setCompletion(TaskModel requested, bool isCompleted) =>
      _serialize(() async {
        final tasks = await _todosApi.getTodos().first;
        TaskModel? current;
        for (final task in tasks) {
          if (task.taskId == requested.taskId) {
            current = task;
            break;
          }
        }
        if (current == null) throw TodoNotFoundException();
        if (current.isChecked == isCompleted) return false;
        final updated = current.copyWith(isChecked: isCompleted);
        await _todosApi.saveTodo(updated);
        await _reminderService.reconcileTask(updated);
        return true;
      });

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
        await _todosApi.createTodo(todo);
        return _reminderService.reconcileTask(todo);
      });

  Future<void> deleteTodo(String id) => _serialize(() async {
        final taskId = int.tryParse(id);
        await _todosApi.deleteTodo(id);
        if (taskId != null) {
          await _reminderService.cancelTask(taskId);
        }
        await _reminderService.reconcileAll(await getTodos().first);
      });

  Future<TaskModel> moveTodoToHistory(TaskModel todo) => _serialize(() async {
        final api = _todosApi;
        late final TaskModel moved;
        if (api is AtomicTaskHistoryMutations) {
          moved = await (api as AtomicTaskHistoryMutations)
              .moveToHistory(todo.taskId);
          await _refreshTaskHistory();
        } else {
          await api.deleteTodo(todo.taskId.toString());
          await _historyRepository.saveTodo(todo);
          moved = todo;
        }
        await _reminderService.cancelTask(todo.taskId);
        await _reminderService.reconcileAll(await getTodos().first);
        return moved;
      });

  Future<TodoReminderStatus> restoreTodoFromHistory(TaskModel todo) =>
      _serialize(() async {
        final api = _todosApi;
        late final TaskModel restored;
        if (api is AtomicTaskHistoryMutations) {
          restored = await (api as AtomicTaskHistoryMutations)
              .restoreFromHistory(todo.taskId);
          await _refreshTaskHistory();
        } else {
          await _historyRepository.deleteTodo(todo.taskId.toString());
          await api.saveTodo(todo);
          restored = todo;
        }
        return _reminderService.reconcileTask(restored);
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

  Future<void> _refreshTaskHistory() async {
    await _historyRepository.refresh();
  }

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _mutationQueue.then((_) => operation());
    _mutationQueue =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }
}
