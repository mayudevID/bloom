import '../data/models/habit_model.dart';
import '../data/repositories/habits_api.dart';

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

  Stream<List<HabitModel>> getHabits() => _habitsApi.getHabits();
  Future<void> saveHabit(HabitModel habit) => _habitsApi.saveHabit(habit);
  Future<void> saveHabitSchedule(HabitModel habit, DateTime from) =>
      _habitsApi.saveHabitSchedule(habit, from);
  Future<HabitModel> setOccurrenceCompletion({
    required int habitId,
    required int dayNumber,
    required bool isCompleted,
    required DateTime changedAt,
  }) =>
      _habitsApi.setOccurrenceCompletion(
        habitId: habitId,
        dayNumber: dayNumber,
        isCompleted: isCompleted,
        changedAt: changedAt,
      );
  Future<void> deleteHabit(String id) => _habitsApi.deleteHabit(id);
  Future<int> clearCompleted() => _habitsApi.clearCompleted();
  Future<int> completeAll({required bool isCompleted}) =>
      _habitsApi.completeAll(isCompleted: isCompleted);
  Future<void> saveFromBackup(List<HabitModel> listHabit) =>
      _habitsApi.saveFromBackup(listHabit);
}
