import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';

import '../../../../../core/database/account_context.dart';
import '../../../../../core/utils/constant.dart';
import '../../../../../core/utils/function.dart';
import '../../../../../core/utils/notifications.dart';
import '../../../../authentication/data/repositories/local_auth_repository.dart';
import '../../../data/models/habit_model.dart';
import '../../../domain/habits_repository.dart';
import '../../../domain/habit_schedule_engine.dart';
import 'package:timezone/timezone.dart' as tz;

part 'add_habit_state.dart';

class AddHabitCubit extends Cubit<AddHabitState> {
  AddHabitCubit({
    required HabitsRepository habitsRepository,
    required LocalUserDataRepository localUserDataRepository,
    HabitScheduleEngine scheduleEngine = const HabitScheduleEngine(),
  })  : _habitsRepository = habitsRepository,
        _localUserDataRepository = localUserDataRepository,
        _scheduleEngine = scheduleEngine,
        super(AddHabitState.initial());

  final HabitsRepository _habitsRepository;
  final LocalUserDataRepository _localUserDataRepository;
  bool _saving = false;
  bool _saved = false;
  final HabitScheduleEngine _scheduleEngine;

  void iconChanged(int value) {
    final String iconTarget = iconLocation[value];
    emit(state.copyWith(iconImg: iconTarget, selectedIcon: value));
  }

  void titleChanged(String value) {
    emit(state.copyWith(title: value));
  }

  void goalsChanged(String value) {
    emit(state.copyWith(goals: value));
  }

  void timeChanged(DateTime time) {
    emit(state.copyWith(timeOfDay: time));
  }

  void durationChanged(int value) {
    emit(state.copyWith(durationDays: value));
  }

  void dayListChanged(int val) {
    switch (val) {
      case 0:
        emit(state.copyWith(sunday: !state.sunday));
        break;
      case 1:
        emit(state.copyWith(monday: !state.monday));
        break;
      case 2:
        emit(state.copyWith(tuesday: !state.tuesday));
        break;
      case 3:
        emit(state.copyWith(wednesday: !state.wednesday));
        break;
      case 4:
        emit(state.copyWith(thursday: !state.thursday));
        break;
      case 5:
        emit(state.copyWith(friday: !state.friday));
        break;
      case 6:
        emit(state.copyWith(saturday: !state.saturday));
        break;
    }
  }

  void checkedDaysChanged(List<bool> value) {
    emit(state.copyWith(checkedDays: value));
  }

  void openDaysChanged(List<bool> value) {
    emit(state.copyWith(openDays: value));
  }

  Future<bool?> saveHabit() {
    final context = _habitsRepository.captureAccountContext();
    return HabitsRepository.runSerializedMutation(() => _saveHabit(context));
  }

  Future<bool?> _saveHabit(AccountContext? context) async {
    if (_saving || _saved) return null;
    _habitsRepository.requireAccountContext(context);
    final expectedUserId =
        context?.userId ?? _localUserDataRepository.currentUserId;
    _saving = true;
    try {
      final Map<int, bool> dayMap = [
        state.sunday,
        state.monday,
        state.tuesday,
        state.wednesday,
        state.thursday,
        state.friday,
        state.saturday,
      ].asMap();

      final List<int> dayListOn = [];
      dayMap.forEach((key, value) {
        if (value == true) {
          if (key == 0) {
            dayListOn.add(7);
          } else {
            dayListOn.add(key);
          }
        }
      });

      if (dayListOn.isEmpty) {
        throw ArgumentError('Select at least one weekday.');
      }
      if (state.durationDays < 1 || state.durationDays > 100) {
        throw ArgumentError('Duration must be between 1 and 100 occurrences.');
      }

      var habitId = getRandomId();
      final existingHabits = await _habitsRepository.getHabits().first;
      _habitsRepository.requireAccountContext(context);
      while (existingHabits.any((habit) => habit.habitId == habitId)) {
        habitId = (habitId + 1) % 100000000;
      }
      final occurrences = _scheduleEngine.generate(
        habitId: habitId,
        startReference: _scheduleEngine.now,
        duration: state.durationDays,
        weekdays: dayListOn,
        hour: state.timeOfDay.hour,
        minute: state.timeOfDay.minute,
        location: tz.local,
      );

      final HabitModel habitModel = HabitModel(
        habitId: habitId,
        iconImg: state.iconImg,
        title: state.title,
        goals: state.goals,
        timeOfDay: state.timeOfDay,
        durationDays: state.durationDays,
        missed: state.missed,
        streak: state.streak,
        streakLeft: state.durationDays,
        dayList: dayListOn,
        checkedDays: List.filled(state.durationDays, false),
        openDays: List.filled(state.durationDays, false),
        occurrences:
            occurrences.map((occurrence) => occurrence.toJson()).toList(),
        scheduleVersion: 1,
      );
      await _habitsRepository.saveHabit(habitModel, context: context);
      _saved = true;
      _habitsRepository.requireAccountContext(context);
      var remindersScheduled = true;
      try {
        await reconcileHabitNotifications();
      } on Object catch (error) {
        remindersScheduled = false;
        if (kDebugMode) {
          debugPrint('Habit saved; reminder scheduling failed: $error');
        }
      }

      await _localUserDataRepository.updateUserData(
        expectedUserId: expectedUserId,
        update: (current) => current.copyWith(
          streakLeft: current.streakLeft + state.durationDays,
        ),
      );
      return remindersScheduled;
    } catch (e) {
      rethrow;
    } finally {
      _saving = false;
    }
  }
}
