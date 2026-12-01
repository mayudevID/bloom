import '../data/models/habit_model.dart';
import '../data/repositories/habits_api.dart';
import '../../../core/database/account_context.dart';
import '../../../core/database/sqlite_feature_apis.dart';

class HabitsRepository {
  const HabitsRepository({
    required HabitsApi habitsApi,
  }) : _habitsApi = habitsApi;

  static Future<void> _mutationQueue = Future<void>.value();

  static Future<T> runSerializedMutation<T>(Future<T> Function() mutation) {
    final result = _mutationQueue.then((_) => mutation());
    _mutationQueue =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  final HabitsApi _habitsApi;

  AccountContext? captureAccountContext() => _habitsApi is SqliteHabitsApi
      ? (_habitsApi as SqliteHabitsApi).session.current
      : null;

  bool isAccountContextCurrent(AccountContext? context) {
    final api = _habitsApi;
    return api is! SqliteHabitsApi ||
        (context != null && api.session.isCurrent(context));
  }

  void requireAccountContext(AccountContext? context) {
    if (!isAccountContextCurrent(context)) {
      throw const AccountContextUnavailableException();
    }
  }

  Stream<List<HabitModel>> getHabits() => _habitsApi.getHabits();
  Future<void> saveHabit(
    HabitModel habit, {
    AccountContext? context,
  }) {
    requireAccountContext(context ?? captureAccountContext());
    return _habitsApi.saveHabit(habit);
  }

  Future<void> saveHabitSchedule(
    HabitModel habit,
    DateTime from, {
    AccountContext? context,
  }) {
    requireAccountContext(context ?? captureAccountContext());
    return _habitsApi.saveHabitSchedule(habit, from);
  }

  Future<HabitModel> setOccurrenceCompletion({
    required int habitId,
    required int dayNumber,
    required bool isCompleted,
    required DateTime changedAt,
    AccountContext? context,
  }) {
    requireAccountContext(context ?? captureAccountContext());
    return _habitsApi.setOccurrenceCompletion(
      habitId: habitId,
      dayNumber: dayNumber,
      isCompleted: isCompleted,
      changedAt: changedAt,
    );
  }

  Future<void> deleteHabit(String id, {AccountContext? context}) {
    requireAccountContext(context ?? captureAccountContext());
    return _habitsApi.deleteHabit(id);
  }

  Future<int> clearCompleted({AccountContext? context}) {
    requireAccountContext(context ?? captureAccountContext());
    return _habitsApi.clearCompleted();
  }

  Future<int> completeAll({
    required bool isCompleted,
    AccountContext? context,
  }) {
    requireAccountContext(context ?? captureAccountContext());
    return _habitsApi.completeAll(isCompleted: isCompleted);
  }

  Future<void> saveFromBackup(
    List<HabitModel> listHabit, {
    AccountContext? context,
  }) {
    requireAccountContext(context ?? captureAccountContext());
    return _habitsApi.saveFromBackup(listHabit);
  }
}
