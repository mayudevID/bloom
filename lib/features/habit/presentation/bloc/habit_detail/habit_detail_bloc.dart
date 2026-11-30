import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../../../authentication/data/repositories/local_auth_repository.dart';
import '../../../data/models/habit_model.dart';
import '../../../domain/habit_occurrence.dart';
import '../../../domain/habits_repository.dart';
import '../../../domain/habit_progress_reconciler.dart';

part 'habit_detail_event.dart';
part 'habit_detail_state.dart';

class HabitDetailBloc extends Bloc<HabitDetailEvent, HabitDetailState> {
  HabitDetailBloc({
    required HabitsRepository habitsRepository,
    required LocalUserDataRepository localUserDataRepository,
    required HabitModel habitModel,
    DateTime Function()? clock,
  })  : _habitsRepository = habitsRepository,
        _localUserDataRepository = localUserDataRepository,
        _clock = clock ?? (() => DateTime.now()),
        super(
          HabitDetailState(
            initialHabit: habitModel,
            missed: habitModel.missed,
            streak: habitModel.streak,
            streakLeft: habitModel.streakLeft,
            checkedDays: habitModel.checkedDays,
            openDays: habitModel.openDays,
          ),
        ) {
    on<HabitRefreshRequested>(_onRefresh);
    on<HabitCompletionToggled>(_onCompletionToggled);
    add(const HabitRefreshRequested());
  }

  final HabitsRepository _habitsRepository;
  final LocalUserDataRepository _localUserDataRepository;
  final DateTime Function() _clock;

  Future<void> _onRefresh(
    HabitRefreshRequested event,
    Emitter<HabitDetailState> emit,
  ) async {
    await HabitProgressReconciler(
      habitsRepository: _habitsRepository,
      localUserDataRepository: _localUserDataRepository,
      clock: _clock,
    ).reconcile();
    final habits = await _habitsRepository.getHabits().first;
    final found =
        habits.where((item) => item.habitId == state.initialHabit?.habitId);
    if (found.isEmpty) return;
    final latest = found.first;
    emit(
      state.copyWith(
        initialHabit: latest,
        missed: latest.missed,
        streak: latest.streak,
        streakLeft: latest.streakLeft,
        checkedDays: latest.checkedDays,
        openDays: latest.openDays,
        scheduledAt: _scheduledDates(latest),
      ),
    );
  }

  Future<void> _onCompletionToggled(
    HabitCompletionToggled event,
    Emitter<HabitDetailState> emit,
  ) =>
      HabitsRepository.runSerializedMutation(
        () => _applyCompletionToggled(event, emit),
      );

  Future<void> _applyCompletionToggled(
    HabitCompletionToggled event,
    Emitter<HabitDetailState> emit,
  ) async {
    final habit = state.initialHabit;
    if (habit == null ||
        event.dayIndex < 0 ||
        event.dayIndex >= habit.durationDays) {
      return;
    }
    final scheduledByDay = _scheduledByDay(habit);
    final occurrence = scheduledByDay[event.dayIndex + 1];
    final now = _clock();
    if (occurrence != null &&
        occurrence.statusAt(now, tz.local) == HabitOccurrenceStatus.locked) {
      return;
    }
    if (occurrence == null &&
        !(event.dayIndex < state.openDays.length &&
            state.openDays[event.dayIndex])) {
      return;
    }

    final checked = _fit(habit.checkedDays, habit.durationDays);
    if (checked[event.dayIndex] == event.isCompleted) return;
    checked[event.dayIndex] = event.isCompleted;
    final records = <Map<String, dynamic>>[];
    for (final item in habit.occurrences) {
      final parsed = HabitOccurrence.fromJson(item);
      if (parsed.dayNumber == event.dayIndex + 1) {
        records.add(
          parsed
              .copyWith(
                completedAt: event.isCompleted ? now : null,
                clearCompletion: !event.isCompleted,
              )
              .toJson(),
        );
      } else {
        records.add(item);
      }
    }
    final missed = habit.legacyMissed +
        records
            .map((record) => HabitOccurrence.fromJson(record))
            .where(
              (item) =>
                  item.statusAt(now, tz.local) == HabitOccurrenceStatus.missed,
            )
            .length;
    final completed = checked.where((value) => value).length;
    await _saveProgress(
      habit.copyWith(
        checkedDays: checked,
        occurrences: records,
        missed: missed,
        streak: completed,
        streakLeft:
            (habit.durationDays - completed).clamp(0, habit.durationDays),
      ),
      emit,
    );
  }

  Future<void> _saveProgress(
    HabitModel habit,
    Emitter<HabitDetailState> emit, {
    List<DateTime?>? scheduledAt,
  }) async {
    await _habitsRepository.saveHabit(habit);
    final allHabits = await _habitsRepository.getHabits().first;
    final completed = allHabits.fold<int>(
      0,
      (sum, item) => sum + item.checkedDays.where((value) => value).length,
    );
    final missed = allHabits.fold<int>(0, (sum, item) => sum + item.missed);
    final remaining = allHabits.fold<int>(
      0,
      (sum, item) =>
          sum +
          (item.durationDays - item.checkedDays.where((value) => value).length)
              .clamp(0, item.durationDays)
              .toInt(),
    );
    await _localUserDataRepository.updateUserData(
      (current) => current.copyWith(
        habitStreak: completed,
        missed: missed,
        completed: completed,
        streakLeft: remaining,
      ),
    );
    final dates = scheduledAt ?? _scheduledDates(habit);
    emit(
      state.copyWith(
        missed: habit.missed,
        streak: habit.streak,
        streakLeft: habit.streakLeft,
        checkedDays: habit.checkedDays,
        openDays: habit.openDays,
        scheduledAt: dates,
        initialHabit: habit,
      ),
    );
  }

  Map<int, HabitOccurrence> _scheduledByDay(HabitModel habit) => {
        for (final record in habit.occurrences)
          HabitOccurrence.fromJson(record).dayNumber:
              HabitOccurrence.fromJson(record),
      };

  List<DateTime?> _scheduledDates(HabitModel habit) {
    final dates = List<DateTime?>.filled(habit.durationDays, null);
    for (final occurrence in _scheduledByDay(habit).values) {
      final index = occurrence.dayNumber - 1;
      if (index >= 0 && index < dates.length) {
        dates[index] = occurrence.scheduledAt;
      }
    }
    return dates;
  }

  List<bool> _fit(List<bool> values, int length) => [
        ...values.take(length),
        ...List<bool>.filled(
          length > values.length ? length - values.length : 0,
          false,
        ),
      ];
}

HabitModel emptyModel() => HabitModel(
      habitId: 0,
      iconImg: '',
      title: '',
      goals: '',
      timeOfDay: DateTime(2000),
      durationDays: 0,
      missed: 0,
      streak: 0,
      streakLeft: 0,
      dayList: const [],
      checkedDays: const [],
      openDays: const [],
    );
