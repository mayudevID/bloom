import 'package:timezone/timezone.dart' as tz;

import '../../authentication/data/repositories/local_auth_repository.dart';
import '../data/models/habit_model.dart';
import 'habit_occurrence.dart';
import 'habits_repository.dart';

/// Idempotently reconciles persisted progress from time and explicit checks.
class HabitProgressReconciler {
  const HabitProgressReconciler({
    required HabitsRepository habitsRepository,
    required LocalUserDataRepository localUserDataRepository,
    DateTime Function()? clock,
  })  : _habitsRepository = habitsRepository,
        _localUserDataRepository = localUserDataRepository,
        _clock = clock;

  final HabitsRepository _habitsRepository;
  final LocalUserDataRepository _localUserDataRepository;
  final DateTime Function()? _clock;

  DateTime get now => (_clock ?? (() => DateTime.now()))();

  Future<List<HabitModel>> reconcile() =>
      HabitsRepository.runSerializedMutation(_reconcile);

  Future<List<HabitModel>> _reconcile() async {
    var habits = await _habitsRepository.getHabits().first;
    for (final habit in habits) {
      final checked = _fit(habit.checkedDays, habit.durationDays);
      final opened = _fit(habit.openDays, habit.durationDays);
      var dynamicMissed = 0;
      for (final record in habit.occurrences) {
        final occurrence = HabitOccurrence.fromJson(record);
        final index = occurrence.dayNumber - 1;
        if (index < 0 || index >= habit.durationDays) continue;
        final status = occurrence.statusAt(now, tz.local);
        opened[index] = status != HabitOccurrenceStatus.locked;
        if (status == HabitOccurrenceStatus.missed) dynamicMissed++;
      }
      final completed = checked.where((value) => value).length;
      final updated = habit.copyWith(
        checkedDays: checked,
        openDays: opened,
        missed: habit.legacyMissed + dynamicMissed,
        streak: completed,
        streakLeft:
            (habit.durationDays - completed).clamp(0, habit.durationDays),
      );
      if (!_matches(habit, updated)) {
        await _habitsRepository.saveHabit(updated);
      }
    }
    habits = await _habitsRepository.getHabits().first;
    final completed = habits.fold<int>(
      0,
      (sum, habit) => sum + habit.checkedDays.where((value) => value).length,
    );
    final missed = habits.fold<int>(0, (sum, habit) => sum + habit.missed);
    final remaining = habits.fold<int>(
      0,
      (sum, habit) =>
          sum +
          (habit.durationDays -
                  habit.checkedDays.where((value) => value).length)
              .clamp(0, habit.durationDays)
              .toInt(),
    );
    await _localUserDataRepository.updateUserData(
      (current) => current.copyWith(
        habitStreak: completed,
        completed: completed,
        missed: missed,
        streakLeft: remaining,
      ),
    );
    return habits;
  }

  List<bool> _fit(List<bool> values, int length) => [
        ...values.take(length),
        ...List<bool>.filled(
          length > values.length ? length - values.length : 0,
          false,
        ),
      ];

  bool _matches(HabitModel a, HabitModel b) =>
      a.missed == b.missed &&
      a.streak == b.streak &&
      a.streakLeft == b.streakLeft &&
      _same(a.checkedDays, b.checkedDays) &&
      _same(a.openDays, b.openDays);

  bool _same(List<bool> a, List<bool> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
