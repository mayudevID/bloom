import '../data/models/task_model.dart';
import '../data/repositories/todo_history/todos_history_api.dart';
import '../../../core/database/sqlite_feature_apis.dart';

class TodosHistoryRepository {
  const TodosHistoryRepository({
    required TodosHistoryApi todosApi,
  }) : _todosApi = todosApi;

  final TodosHistoryApi _todosApi;

  Stream<List<TaskModel>> getTodos() => _todosApi.getTodos();
  Future<void> saveTodo(TaskModel todo) => _todosApi.saveTodo(todo);
  Future<void> deleteTodo(String id) => _todosApi.deleteTodo(id);
  Future<void> clearCompleted() => _todosApi.clearCompleted();

  Future<void> refresh() async {
    final api = _todosApi;
    if (api is RefreshableTaskHistoryProjection) {
      await (api as RefreshableTaskHistoryProjection).refresh();
    }
  }
}
