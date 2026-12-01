import '../data/models/task_model.dart';
import '../data/repositories/todo/todos_api.dart';
import '../../../core/database/account_context.dart';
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

  AccountContext? _captureAccountContext() {
    final api = _todosApi;
    return api is SqliteTodosApi ? api.session.requireCurrent() : null;
  }

  AccountContext? captureAccountContext() => _captureAccountContext();

  bool _isAccountContextCurrent(AccountContext? context) {
    final api = _todosApi;
    return api is! SqliteTodosApi ||
        (context != null && api.session.isCurrent(context));
  }

  bool isAccountContextCurrent(AccountContext? context) =>
      _isAccountContextCurrent(context);

  void _requireAccountContext(AccountContext? context) {
    if (!_isAccountContextCurrent(context)) {
      throw const AccountContextUnavailableException();
    }
  }

  Stream<List<TaskModel>> getTodos() => _todosApi.getTodos();

  Future<bool> setCompletion(
    TaskModel requested,
    bool isCompleted, {
    AccountContext? context,
  }) {
    final accountContext = context ?? _captureAccountContext();
    return _serialize(() async {
      _requireAccountContext(accountContext);
      final tasks = await _todosApi.getTodos().first;
      _requireAccountContext(accountContext);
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
      if (!_isAccountContextCurrent(accountContext)) return true;
      await _reminderService.reconcileTask(updated);
      return true;
    });
  }

  Future<TodoReminderStatus> saveTodo(TaskModel todo) {
    final context = _captureAccountContext();
    return _serialize(() async {
      _requireAccountContext(context);
      await _todosApi.saveTodo(todo);
      if (!_isAccountContextCurrent(context)) {
        return TodoReminderStatus.disabled;
      }
      return _reminderService.reconcileTask(todo);
    });
  }

  Future<TodoReminderStatus> createTodo(TaskModel todo) {
    final context = _captureAccountContext();
    return _serialize(() async {
      _requireAccountContext(context);
      final current = await getTodos().first;
      _requireAccountContext(context);
      final history = await _historyRepository.getTodos().first;
      _requireAccountContext(context);
      if (current.any((item) => item.taskId == todo.taskId) ||
          history.any((item) => item.taskId == todo.taskId)) {
        throw StateError('Duplicate task identifier. Please try again.');
      }
      await _todosApi.createTodo(todo);
      if (!_isAccountContextCurrent(context)) {
        return TodoReminderStatus.disabled;
      }
      return _reminderService.reconcileTask(todo);
    });
  }

  Future<void> deleteTodo(String id) {
    final context = _captureAccountContext();
    return _serialize(() async {
      _requireAccountContext(context);
      final taskId = int.tryParse(id);
      await _todosApi.deleteTodo(id);
      if (!_isAccountContextCurrent(context)) return;
      if (taskId != null) {
        await _reminderService.cancelTask(taskId);
      }
      _requireAccountContext(context);
      await _reconcileAllFor(context);
    });
  }

  Future<TaskModel> moveTodoToHistory(
    TaskModel todo, {
    AccountContext? context,
  }) {
    final accountContext = context ?? _captureAccountContext();
    return _serialize(() async {
      _requireAccountContext(accountContext);
      final api = _todosApi;
      late final TaskModel moved;
      if (api is AtomicTaskHistoryMutations) {
        moved = await (api as AtomicTaskHistoryMutations)
            .moveToHistory(todo.taskId);
        if (!_isAccountContextCurrent(accountContext)) return moved;
        await _refreshTaskHistory(accountContext);
      } else {
        await api.deleteTodo(todo.taskId.toString());
        await _historyRepository.saveTodo(todo);
        moved = todo;
      }
      if (!_isAccountContextCurrent(accountContext)) return moved;
      await _reminderService.cancelTask(todo.taskId);
      _requireAccountContext(accountContext);
      await _reconcileAllFor(accountContext);
      return moved;
    });
  }

  Future<TodoReminderStatus> restoreTodoFromHistory(
    TaskModel todo, {
    AccountContext? context,
  }) {
    final accountContext = context ?? _captureAccountContext();
    return _serialize(() async {
      _requireAccountContext(accountContext);
      final api = _todosApi;
      late final TaskModel restored;
      if (api is AtomicTaskHistoryMutations) {
        restored = await (api as AtomicTaskHistoryMutations)
            .restoreFromHistory(todo.taskId);
        if (!_isAccountContextCurrent(accountContext)) {
          return TodoReminderStatus.disabled;
        }
        await _refreshTaskHistory(accountContext);
      } else {
        await _historyRepository.deleteTodo(todo.taskId.toString());
        await api.saveTodo(todo);
        restored = todo;
      }
      if (!_isAccountContextCurrent(accountContext)) {
        return TodoReminderStatus.disabled;
      }
      return _reminderService.reconcileTask(restored);
    });
  }

  Future<int> clearCompleted() {
    final context = _captureAccountContext();
    return _serialize(() async {
      _requireAccountContext(context);
      final result = await _todosApi.clearCompleted();
      if (!_isAccountContextCurrent(context)) return result;
      await _reconcileAllFor(context);
      return result;
    });
  }

  Future<int> completeAll({required bool isCompleted}) {
    final context = _captureAccountContext();
    _requireAccountContext(context);
    return _todosApi.completeAll(isCompleted: isCompleted);
  }

  Future<void> saveFromBackup(List<TaskModel> listTask) {
    final context = _captureAccountContext();
    return _serialize(() async {
      _requireAccountContext(context);
      await _todosApi.saveFromBackup(listTask);
      if (!_isAccountContextCurrent(context)) return;
      await _reminderService.reconcileAll(listTask);
    });
  }

  Future<void> reconcileReminders() async {
    final context = _captureAccountContext();
    _requireAccountContext(context);
    final tasks = await getTodos().first;
    if (!_isAccountContextCurrent(context)) return;
    await _reminderService.reconcileAll(tasks);
  }

  Future<void> _reconcileAllFor(AccountContext? context) async {
    final tasks = await getTodos().first;
    if (!_isAccountContextCurrent(context)) return;
    await _reminderService.reconcileAll(tasks);
  }

  Future<void> _refreshTaskHistory(AccountContext? context) async {
    if (!_isAccountContextCurrent(context)) return;
    await _historyRepository.refresh();
  }

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _mutationQueue.then((_) => operation());
    _mutationQueue =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }
}
