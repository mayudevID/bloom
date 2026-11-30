// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:rxdart/subjects.dart';

import '../../features/habit/data/models/habit_model.dart';
import '../../features/habit/data/repositories/habits_api.dart';
import '../../features/pomodoro/data/models/pomodoro_model.dart';
import '../../features/pomodoro/data/repositories/pomodoros_api.dart';
import '../../features/todolist/data/models/task_model.dart';
import '../../features/todolist/data/repositories/todo/todos_api.dart';
import '../../features/todolist/data/repositories/todo_history/todos_history_api.dart';
import 'account_context.dart';
import 'app_database.dart';
import 'feature_daos.dart';

abstract class AccountProjection<T> {
  AccountProjection(this.session) {
    _sessionSubscription = session.changes.listen((_) {
      _queryRevision++;
      projection.add(const []);
    });
  }

  final AccountContextSession session;
  final BehaviorSubject<List<T>> projection = BehaviorSubject.seeded(const []);
  late final StreamSubscription<AccountContext?> _sessionSubscription;
  int _queryRevision = 0;

  Stream<List<T>> get values => projection.stream;
  Future<List<T>> load(String userId);

  Future<void> refresh() => refreshFor(session.requireCurrent());

  Future<void> refreshFor(AccountContext context) async {
    if (!session.isCurrent(context)) return;
    final revision = ++_queryRevision;
    final result = await load(context.userId);
    if (revision == _queryRevision && session.isCurrent(context)) {
      projection.add(List<T>.unmodifiable(result));
    }
  }

  Future<void> dispose() async {
    await _sessionSubscription.cancel();
    await projection.close();
  }
}

abstract class AtomicTaskHistoryMutations {
  Future<TaskModel> moveToHistory(int taskId);
  Future<TaskModel> restoreFromHistory(int taskId);
}

abstract class RefreshableTaskHistoryProjection {
  Future<void> refresh();
}

class SqliteTodosApi extends AccountProjection<TaskModel>
    implements TodosApi, AtomicTaskHistoryMutations {
  SqliteTodosApi({
    required AppDatabase database,
    required AccountContextSession session,
  })  : _tasks = TasksDao(database),
        _history = TaskHistoryDao(database),
        super(session);

  final TasksDao _tasks;
  final TaskHistoryDao _history;

  @override
  Stream<List<TaskModel>> getTodos() => values;

  @override
  Future<List<TaskModel>> load(String userId) => _tasks.getAll(userId);

  @override
  Future<void> saveTodo(TaskModel taskModel) async {
    final context = session.requireCurrent();
    await _tasks.upsert(context.userId, taskModel);
    await refreshFor(context);
  }

  @override
  Future<void> createTodo(TaskModel taskModel) async {
    final context = session.requireCurrent();
    await _tasks.insert(context.userId, taskModel);
    await refreshFor(context);
  }

  @override
  Future<void> deleteTodo(String id) async {
    final context = session.requireCurrent();
    final taskId = int.tryParse(id);
    if (taskId == null || await _tasks.delete(context.userId, taskId) == 0) {
      throw TodoNotFoundException();
    }
    await refreshFor(context);
  }

  @override
  Future<int> clearCompleted() async {
    final context = session.requireCurrent();
    await _tasks.clear(context.userId);
    await refreshFor(context);
    return 1;
  }

  @override
  Future<int> completeAll({required bool isCompleted}) async {
    throw UnimplementedError();
  }

  @override
  Future<void> saveFromBackup(List<TaskModel> listTask) async {
    final context = session.requireCurrent();
    await _tasks.replace(context.userId, listTask);
    await refreshFor(context);
  }

  @override
  Future<TaskModel> moveToHistory(int taskId) async {
    final context = session.requireCurrent();
    final moved = await _history.moveToHistory(context.userId, taskId);
    await refreshFor(context);
    return moved;
  }

  @override
  Future<TaskModel> restoreFromHistory(int taskId) async {
    final context = session.requireCurrent();
    final restored = await _history.moveToActive(context.userId, taskId);
    await refreshFor(context);
    return restored;
  }
}

class SqliteTodosHistoryApi extends AccountProjection<TaskModel>
    implements TodosHistoryApi, RefreshableTaskHistoryProjection {
  SqliteTodosHistoryApi({
    required AppDatabase database,
    required AccountContextSession session,
  })  : _history = TaskHistoryDao(database),
        super(session);

  final TaskHistoryDao _history;

  @override
  Stream<List<TaskModel>> getTodos() => values;

  @override
  Future<List<TaskModel>> load(String userId) => _history.getAll(userId);

  @override
  Future<void> saveTodo(TaskModel taskModel) async {
    final context = session.requireCurrent();
    await _history.upsert(context.userId, taskModel);
    await refreshFor(context);
  }

  @override
  Future<void> deleteTodo(String id) async {
    final context = session.requireCurrent();
    final taskId = int.tryParse(id);
    if (taskId == null || await _history.delete(context.userId, taskId) == 0) {
      throw TodoHistoryNotFoundException();
    }
    await refreshFor(context);
  }

  @override
  Future<int> clearCompleted() async {
    final context = session.requireCurrent();
    await _history.clear(context.userId);
    await refreshFor(context);
    return 1;
  }
}

class SqliteHabitsApi extends AccountProjection<HabitModel>
    implements HabitsApi {
  SqliteHabitsApi({
    required AppDatabase database,
    required AccountContextSession session,
  })  : _habits = HabitsDao(database),
        super(session);

  final HabitsDao _habits;

  @override
  Stream<List<HabitModel>> getHabits() => values;

  @override
  Future<List<HabitModel>> load(String userId) => _habits.getAll(userId);

  @override
  Future<void> saveHabit(HabitModel habitModel) async {
    final context = session.requireCurrent();
    await _habits.put(context.userId, habitModel);
    await refreshFor(context);
  }

  @override
  Future<void> saveHabitSchedule(HabitModel habitModel, DateTime from) async {
    final context = session.requireCurrent();
    await _habits.saveSchedule(context.userId, habitModel, from);
    await refreshFor(context);
  }

  @override
  Future<HabitModel> setOccurrenceCompletion({
    required int habitId,
    required int dayNumber,
    required bool isCompleted,
    required DateTime changedAt,
  }) async {
    final context = session.requireCurrent();
    final updated = await _habits.setOccurrenceCompletion(
      context.userId,
      habitId: habitId,
      dayNumber: dayNumber,
      isCompleted: isCompleted,
      changedAt: changedAt,
    );
    await refreshFor(context);
    return updated;
  }

  @override
  Future<void> deleteHabit(String id) async {
    final context = session.requireCurrent();
    final habitId = int.tryParse(id);
    if (habitId == null || await _habits.delete(context.userId, habitId) == 0) {
      throw HabitsNotFoundException();
    }
    await refreshFor(context);
  }

  @override
  Future<int> clearCompleted() async {
    final context = session.requireCurrent();
    await _habits.clear(context.userId);
    await refreshFor(context);
    return 1;
  }

  @override
  Future<int> completeAll({required bool isCompleted}) =>
      throw UnimplementedError();

  @override
  Future<void> saveFromBackup(List<HabitModel> listHabit) async {
    final context = session.requireCurrent();
    await _habits.replace(context.userId, listHabit);
    await refreshFor(context);
  }
}

class SqlitePomodorosApi extends AccountProjection<PomodoroModel>
    implements PomodorosApi {
  SqlitePomodorosApi({
    required AppDatabase database,
    required AccountContextSession session,
  })  : _profiles = PomodoroProfilesDao(database),
        _recent = PomodoroRecentDao(database),
        super(session) {
    _recentAccountSubscription = session.changes.listen((_) {
      _recentRevision++;
      _recentProjection.add(PomodoroModel.empty);
    });
  }

  final PomodoroProfilesDao _profiles;
  final PomodoroRecentDao _recent;
  final BehaviorSubject<PomodoroModel> _recentProjection =
      BehaviorSubject.seeded(PomodoroModel.empty);
  int _recentRevision = 0;
  late final StreamSubscription<AccountContext?> _recentAccountSubscription;

  @override
  Stream<List<PomodoroModel>> getPomodoros() => values;

  @override
  Stream<PomodoroModel> getRecentList() => _recentProjection.stream;

  @override
  Future<List<PomodoroModel>> load(String userId) => _profiles.getAll(userId);

  @override
  Future<void> refreshFor(AccountContext context) async {
    final revision = ++_recentRevision;
    await super.refreshFor(context);
    final model = await _recent.get(context.userId);
    if (revision == _recentRevision && session.isCurrent(context)) {
      _recentProjection.add(model ?? PomodoroModel.empty);
    }
  }

  @override
  Future<void> savePomodoro(PomodoroModel pomodoroModel) async {
    final context = session.requireCurrent();
    await _profiles.upsert(context.userId, pomodoroModel);
    await refreshFor(context);
  }

  @override
  Future<void> saveRecentList(PomodoroModel pomodoroModel) async {
    final context = session.requireCurrent();
    await _recent.save(context.userId, pomodoroModel);
    await refreshFor(context);
  }

  @override
  Future<void> deletePomodoro(String id) async {
    final context = session.requireCurrent();
    final profileId = int.tryParse(id);
    if (profileId == null ||
        await _profiles.delete(context.userId, profileId) == 0) {
      throw PomodorosNotFoundException();
    }
    await refreshFor(context);
  }

  @override
  Future<int> clearCompleted() async {
    final context = session.requireCurrent();
    await _profiles.clearProfileAndRecent(context.userId);
    await refreshFor(context);
    return 1;
  }

  @override
  Future<int> completeAll({required bool isCompleted}) =>
      throw UnimplementedError();

  @override
  Future<void> saveFromBackup(List<PomodoroModel> listPomodoro) async {
    final context = session.requireCurrent();
    await _profiles.replace(context.userId, listPomodoro);
    await refreshFor(context);
  }

  @override
  Future<void> dispose() async {
    await super.dispose();
    await _recentAccountSubscription.cancel();
    await _recentProjection.close();
  }
}

class AccountFeatureRepositories {
  AccountFeatureRepositories({
    required this.tasks,
    required this.taskHistory,
    required this.habits,
    required this.pomodoros,
  });

  final SqliteTodosApi tasks;
  final SqliteTodosHistoryApi taskHistory;
  final SqliteHabitsApi habits;
  final SqlitePomodorosApi pomodoros;

  Future<void> refresh() async {
    await Future.wait([
      tasks.refresh(),
      taskHistory.refresh(),
      habits.refresh(),
      pomodoros.refresh(),
    ]);
  }

  Future<void> clearProjections() async {
    tasks.projection.add(const []);
    taskHistory.projection.add(const []);
    habits.projection.add(const []);
    pomodoros.projection.add(const []);
  }
}
