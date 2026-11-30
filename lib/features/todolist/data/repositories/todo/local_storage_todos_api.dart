// ignore_for_file: avoid_renaming_method_parameters, depend_on_referenced_packages

import 'dart:convert';

import '../../models/task_model.dart';
import 'package:meta/meta.dart';
import 'package:rxdart/subjects.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'todos_api.dart';

class LocalStorageTodosApi extends TodosApi {
  LocalStorageTodosApi({
    required SharedPreferences plugin,
  }) : _plugin = plugin {
    _init();
  }

  final SharedPreferences _plugin;

  final _todoStreamController =
      BehaviorSubject<List<TaskModel>>.seeded(const []);
  Future<void> _writeQueue = Future<void>.value();

  @visibleForTesting
  static const kTodosCollectionKey = '__todos_collection_key__';

  String? _getValue(String key) => _plugin.getString(key);
  Future<bool> _setValue(String key, String value) =>
      _plugin.setString(key, value);

  void _init() {
    final todosJson = _getValue(kTodosCollectionKey);
    if (todosJson != null) {
      final todos = List<Map>.from(json.decode(todosJson) as List)
          .map(
            (jsonMap) => TaskModel.fromJson(Map<String, dynamic>.from(jsonMap)),
          )
          .toList();
      _todoStreamController.add(todos);
    } else {
      _todoStreamController.add(const []);
    }
  }

  @override
  Stream<List<TaskModel>> getTodos() =>
      _todoStreamController.asBroadcastStream();

  @override
  Future<void> saveTodo(TaskModel taskModel) => _serialize(() async {
        final todos = [..._todoStreamController.value];
        final todoIndex = todos.indexWhere((t) => t.taskId == taskModel.taskId);
        if (todoIndex >= 0) {
          todos[todoIndex] = taskModel;
        } else {
          todos.add(taskModel);
        }
        await _persist(todos);
      });

  @override
  Future<void> deleteTodo(String id) => _serialize(() async {
        final todos = [..._todoStreamController.value];
        final todoIndex = todos.indexWhere((t) => t.taskId == int.tryParse(id));
        if (todoIndex == -1) throw TodoNotFoundException();
        todos.removeAt(todoIndex);
        await _persist(todos);
      });

  @override
  Future<void> saveFromBackup(List<TaskModel> listTask) => _serialize(() {
        final ids = listTask.map((task) => task.taskId).toSet();
        if (ids.length != listTask.length) {
          throw StateError('Backup contains duplicate task identifiers.');
        }
        return _persist(listTask);
      });

  Future<void> _persist(List<TaskModel> todos) async {
    final saved = await _setValue(kTodosCollectionKey, json.encode(todos));
    if (!saved) throw StateError('Could not persist the to-do list.');
    _todoStreamController.add(List.unmodifiable(todos));
  }

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _writeQueue.then((_) => operation());
    _writeQueue =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  @override
  Future<int> clearCompleted() => _serialize(() async {
        final saved = await _plugin.setString(kTodosCollectionKey, '[]');
        if (!saved) throw StateError('Could not clear the to-do list.');
        _todoStreamController.add([]);
        return 1;
      });

  @override
  Future<int> completeAll({required bool isCompleted}) {
    throw UnimplementedError();
  }
}
