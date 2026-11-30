import 'package:bloc/bloc.dart';
import '../../../data/models/habit_model.dart';
import 'package:equatable/equatable.dart';
import '../../../../../core/utils/notifications.dart';
import '../../../../authentication/data/repositories/local_auth_repository.dart';
import '../../../domain/habits_repository.dart';

part 'habits_overview_event.dart';
part 'habits_overview_state.dart';

class HabitsOverviewBloc
    extends Bloc<HabitsOverviewEvent, HabitsOverviewState> {
  HabitsOverviewBloc({
    required HabitsRepository habitsRepository,
    required LocalUserDataRepository localUserDataRepository,
  })  : _habitsRepository = habitsRepository,
        _localUserDataRepository = localUserDataRepository,
        super(HabitsOverviewState()) {
    on<HabitsOverviewSubscriptionRequested>(_onSubscriptionRequested);
    //on<HabitsOverviewHabitCompletionToggled>(_onHabitCompletionToggled);
    on<HabitsOverviewHabitDeleted>(_onHabitDeleted);
    on<HabitsOverviewUndoDeletionRequested>(_onUndoDeletionRequested);
    on<HabitsOverviewFilterChanged>(_onFilterChanged);
    //on<HabitsOverviewToggleAllRequested>(_onToggleAllRequested);
    //on<HabitsOverviewClearCompletedRequested>(_onClearCompletedRequested);
  }

  final HabitsRepository _habitsRepository;
  final LocalUserDataRepository _localUserDataRepository;

  Future<void> _onSubscriptionRequested(
    HabitsOverviewSubscriptionRequested event,
    Emitter<HabitsOverviewState> emit,
  ) async {
    emit(state.copyWith(status: () => HabitsOverviewStatus.loading));

    await emit.forEach<List<HabitModel>>(
      _habitsRepository.getHabits(),
      onData: (habits) => state.copyWith(
        status: () => HabitsOverviewStatus.success,
        habits: () => habits,
      ),
      onError: (_, __) => state.copyWith(
        status: () => HabitsOverviewStatus.failure,
      ),
    );
  }

  // Future<void> _onHabitCompletionToggled(
  //   HabitsOverviewHabitCompletionToggled event,
  //   Emitter<HabitsOverviewState> emit,
  // ) async {
  //   final newHabit = event.habit.copyWith(isCompleted: event.isCompleted);
  //   await _habitsRepository.saveHabit(newHabit);
  // }

  Future<void> _onHabitDeleted(
    HabitsOverviewHabitDeleted event,
    Emitter<HabitsOverviewState> emit,
  ) =>
      HabitsRepository.runSerializedMutation(() => _deleteHabit(event, emit));

  Future<void> _deleteHabit(
    HabitsOverviewHabitDeleted event,
    Emitter<HabitsOverviewState> emit,
  ) async {
    emit(state.copyWith(lastDeletedHabit: () => event.habit));
    await cancelAllHabitNotifications(event.habit);
    await _habitsRepository.deleteHabit(event.habit.habitId.toString());
    await _localUserDataRepository.updateUserData(
      (current) => current.copyWith(
        habitStreak: (current.habitStreak - event.habit.streak)
            .clamp(0, 1 << 31)
            .toInt(),
        completed:
            (current.completed - event.habit.streak).clamp(0, 1 << 31).toInt(),
        missed: (current.missed - event.habit.missed).clamp(0, 1 << 31).toInt(),
        streakLeft: (current.streakLeft - event.habit.streakLeft)
            .clamp(0, 1 << 31)
            .toInt(),
      ),
    );
    await reconcileHabitNotifications();
  }

  Future<void> _onUndoDeletionRequested(
    HabitsOverviewUndoDeletionRequested event,
    Emitter<HabitsOverviewState> emit,
  ) =>
      HabitsRepository.runSerializedMutation(() => _undoDeletion(emit));

  Future<void> _undoDeletion(Emitter<HabitsOverviewState> emit) async {
    assert(
      state.lastDeletedHabit != null,
      'Last deleted habit can not be null.',
    );

    final habit = state.lastDeletedHabit!;
    emit(state.copyWith(lastDeletedHabit: () => null));
    await _habitsRepository.saveHabit(habit);
    await _localUserDataRepository.updateUserData(
      (current) => current.copyWith(
        habitStreak: current.habitStreak + habit.streak,
        completed: current.completed + habit.streak,
        missed: current.missed + habit.missed,
        streakLeft: current.streakLeft + habit.streakLeft,
      ),
    );
    await reconcileHabitNotifications();
  }

  void _onFilterChanged(
    HabitsOverviewFilterChanged event,
    Emitter<HabitsOverviewState> emit,
  ) {
    emit(state.copyWith(filter: () => event.filter));
  }

  // Future<void> _onToggleAllRequested(
  //   HabitsOverviewToggleAllRequested event,
  //   Emitter<HabitsOverviewState> emit,
  // ) async {
  //   final areAllCompleted = state.habits.every((habit) => habit.isCompleted);
  //   await _habitsRepository.completeAll(isCompleted: !areAllCompleted);
  // }

  // Future<void> _onClearCompletedRequested(
  //   HabitsOverviewClearCompletedRequested event,
  //   Emitter<HabitsOverviewState> emit,
  // ) async {
  //   await _habitsRepository.clearCompleted();
  // }
}
