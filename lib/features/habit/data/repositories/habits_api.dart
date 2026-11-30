import '../models/habit_model.dart';

abstract class HabitsApi {
  const HabitsApi();
  Stream<List<HabitModel>> getHabits();
  Future<void> saveHabit(HabitModel habitModel);
  Future<void> saveHabitSchedule(HabitModel habitModel, DateTime from) =>
      saveHabit(habitModel);
  Future<HabitModel> setOccurrenceCompletion({
    required int habitId,
    required int dayNumber,
    required bool isCompleted,
    required DateTime changedAt,
  }) async {
    final habits = await getHabits().first;
    final current = habits.firstWhere((item) => item.habitId == habitId);
    if (dayNumber < 1 || dayNumber > current.durationDays) {
      throw RangeError.range(dayNumber, 1, current.durationDays);
    }
    if (current.checkedDays[dayNumber - 1] == isCompleted) return current;
    final checked = current.checkedDays.toList()..[dayNumber - 1] = isCompleted;
    final completedCount = checked.where((value) => value).length;
    final occurrences = current.occurrences.map((item) {
      if (item['dayNumber'] != dayNumber || item['scheduledAt'] is! String) {
        return item;
      }
      final updated = Map<String, dynamic>.from(item)..remove('completedAt');
      if (isCompleted) {
        updated['completedAt'] = changedAt.toUtc().toIso8601String();
      }
      return updated;
    }).toList(growable: false);
    final updated = current.copyWith(
      checkedDays: checked,
      occurrences: occurrences,
      streak: completedCount,
      streakLeft: (current.durationDays - completedCount)
          .clamp(0, current.durationDays),
    );
    await saveHabit(updated);
    return updated;
  }

  Future<void> deleteHabit(String id);
  Future<int> clearCompleted();
  Future<int> completeAll({required bool isCompleted});
  Future<void> saveFromBackup(List<HabitModel> listHabit);
}

class HabitsNotFoundException implements Exception {}
