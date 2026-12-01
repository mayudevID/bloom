import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../../../../core/database/account_context.dart';
import '../../../../../core/utils/constant.dart';
import '../../../../../core/utils/notifications.dart';
import '../../../../authentication/data/repositories/local_auth_repository.dart';
import '../../../data/models/habit_model.dart';
import '../../../domain/habits_repository.dart';
import '../../../domain/habit_schedule_engine.dart';
import '../../../domain/habit_occurrence.dart';
import 'package:timezone/timezone.dart' as tz;

part 'edit_habit_state.dart';

class EditHabitCubit extends Cubit<EditHabitState> {
  EditHabitCubit({
    required HabitsRepository habitsRepository,
    required LocalUserDataRepository localUserDataRepository,
    required HabitModel habitModel,
    HabitScheduleEngine scheduleEngine = const HabitScheduleEngine(),
  })  : _habitsRepository = habitsRepository,
        _localUserDataRepository = localUserDataRepository,
        _habitModel = habitModel,
        _scheduleEngine = scheduleEngine,
        super(EditHabitState.initial(habitModel));

  final HabitsRepository _habitsRepository;
  final LocalUserDataRepository _localUserDataRepository;
  final HabitModel _habitModel;
  final HabitScheduleEngine _scheduleEngine;
  bool _saving = false;
  bool _saved = false;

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
    emit(state.copyWith(editHabitStatus: EditHabitStatus.load));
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

      final now = _scheduleEngine.now;
      final existingOccurrences = _habitModel.occurrences
          .map((record) => HabitOccurrence.fromJson(record))
          .toList()
        ..sort((a, b) => a.dayNumber.compareTo(b.dayNumber));
      final preserved = existingOccurrences
          .where((occurrence) => !occurrence.scheduledAt.isAfter(now))
          .toList();
      final legacyProgress = _habitModel.scheduleVersion < 1
          ? [
              _habitModel.checkedDays.where((value) => value).length,
              _habitModel.openDays.where((value) => value).length,
            ].reduce((a, b) => a > b ? a : b)
          : 0;
      final preservedCount =
          legacyProgress > preserved.length ? legacyProgress : preserved.length;
      if (state.durationDays < preservedCount) {
        throw ArgumentError(
          'Duration cannot be less than unlocked occurrences.',
        );
      }
      final configChanged = !_sameWeekdays(_habitModel.dayList, dayListOn) ||
          _habitModel.timeOfDay.hour != state.timeOfDay.hour ||
          _habitModel.timeOfDay.minute != state.timeOfDay.minute;
      var future = existingOccurrences
          .where((occurrence) => occurrence.scheduledAt.isAfter(now))
          .toList();
      if (_habitModel.scheduleVersion < 1 || configChanged) {
        future = _generateFuture(
          now: now,
          count: state.durationDays - preservedCount,
          firstDayNumber: preservedCount + 1,
          weekdays: dayListOn,
          hour: state.timeOfDay.hour,
          minute: state.timeOfDay.minute,
        );
      } else {
        final wanted = state.durationDays - preservedCount;
        if (future.length > wanted) future = future.take(wanted).toList();
        if (future.length < wanted) {
          final additional = _generateFuture(
            now: future.isEmpty
                ? now
                : future.last.scheduledAt.add(const Duration(minutes: 1)),
            count: wanted - future.length,
            firstDayNumber: preservedCount + future.length + 1,
            weekdays: dayListOn,
            hour: state.timeOfDay.hour,
            minute: state.timeOfDay.minute,
          );
          future.addAll(additional);
        }
      }
      final reconciledOccurrences = [...preserved, ...future];

      final HabitModel newHabitModel = HabitModel(
        habitId: _habitModel.habitId,
        iconImg: state.iconImg,
        title: state.title,
        goals: state.goals,
        timeOfDay: state.timeOfDay,
        durationDays: state.durationDays,
        missed: state.missed,
        streak: state.streak,
        streakLeft: state.durationDays -
            state.checkedDays.where((element) => element == true).length,
        dayList: dayListOn,
        checkedDays: _fitProgress(state.checkedDays, state.durationDays),
        openDays: _fitProgress(state.openDays, state.durationDays),
        occurrences: reconciledOccurrences
            .map((occurrence) => occurrence.toJson())
            .toList(),
        scheduleVersion: 1,
        legacyMissed: _habitModel.legacyMissed,
      );

      await _habitsRepository.saveHabitSchedule(
        newHabitModel,
        now,
        context: context,
      );
      _saved = true;
      _habitsRepository.requireAccountContext(context);
      var remindersScheduled = true;
      try {
        await reconcileHabitNotifications();
      } on Object {
        remindersScheduled = false;
      }

      await _localUserDataRepository.updateUserData(
        expectedUserId: expectedUserId,
        update: (current) => current.copyWith(
          habitStreak:
              (current.habitStreak + newHabitModel.streak - _habitModel.streak)
                  .clamp(0, 1 << 31)
                  .toInt(),
          completed:
              (current.completed + newHabitModel.streak - _habitModel.streak)
                  .clamp(0, 1 << 31)
                  .toInt(),
          missed: (current.missed + newHabitModel.missed - _habitModel.missed)
              .clamp(0, 1 << 31)
              .toInt(),
          streakLeft: (current.streakLeft +
                  newHabitModel.streakLeft -
                  _habitModel.streakLeft)
              .clamp(0, 1 << 31)
              .toInt(),
        ),
      );

      final getNewData = await _habitsRepository.getHabits().first;
      final newDataRecentIndex = getNewData
          .indexWhere((element) => element.habitId == _habitModel.habitId);

      emit(
        state.copyWith(
          editHabitStatus: EditHabitStatus.saved,
          newHabitModel: getNewData[newDataRecentIndex],
          notificationSchedulingFailed: !remindersScheduled,
        ),
      );
      return remindersScheduled;
    } on Object {
      emit(state.copyWith(editHabitStatus: EditHabitStatus.error));
      rethrow;
    } finally {
      _saving = false;
    }
  }

  List<bool> _fitProgress(List<bool> values, int length) => [
        ...values.take(length),
        ...List<bool>.filled(
          length > values.length ? length - values.length : 0,
          false,
        ),
      ];

  bool _sameWeekdays(List<int> a, List<int> b) {
    final first = a.toSet().toList()..sort();
    final second = b.toSet().toList()..sort();
    if (first.length != second.length) return false;
    for (var i = 0; i < first.length; i++) {
      if (first[i] != second[i]) return false;
    }
    return true;
  }

  List<HabitOccurrence> _generateFuture({
    required DateTime now,
    required int count,
    required int firstDayNumber,
    required List<int> weekdays,
    required int hour,
    required int minute,
  }) {
    if (count == 0) return const [];
    return _scheduleEngine
        .generate(
          habitId: _habitModel.habitId,
          startReference: now,
          duration: count,
          weekdays: weekdays,
          hour: hour,
          minute: minute,
          location: tz.local,
        )
        .map(
          (occurrence) => HabitOccurrence(
            id: '${_habitModel.habitId}:${firstDayNumber + occurrence.dayNumber - 1}',
            dayNumber: firstDayNumber + occurrence.dayNumber - 1,
            scheduledAt: occurrence.scheduledAt,
          ),
        )
        .toList();
  }
}
