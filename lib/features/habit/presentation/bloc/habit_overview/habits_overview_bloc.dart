import 'package:bloc/bloc.dart';
import '../../../../../core/database/account_context.dart';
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
    Future<void> Function(HabitModel)? cancelHabitNotifications,
    Future<void> Function()? reconcileNotifications,
  })  : _habitsRepository = habitsRepository,
        _localUserDataRepository = localUserDataRepository,
        _cancelHabitNotifications =
            cancelHabitNotifications ?? cancelAllHabitNotifications,
        _reconcileNotifications =
            reconcileNotifications ?? reconcileHabitNotifications,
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
  final Future<void> Function(HabitModel) _cancelHabitNotifications;
  final Future<void> Function() _reconcileNotifications;
  AccountContext? _lastDeletedHabitContext;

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
  ) {
    final context = _habitsRepository.captureAccountContext();
    return HabitsRepository.runSerializedMutation(
      () => _deleteHabit(event, emit, context),
    );
  }

  Future<void> _deleteHabit(
    HabitsOverviewHabitDeleted event,
    Emitter<HabitsOverviewState> emit,
    AccountContext? context,
  ) async {
    _habitsRepository.requireAccountContext(context);
    final expectedUserId =
        context?.userId ?? _localUserDataRepository.currentUserId;
    await _habitsRepository.deleteHabit(
      event.habit.habitId.toString(),
      context: context,
    );
    if (!_habitsRepository.isAccountContextCurrent(context)) return;
    _lastDeletedHabitContext = context;
    emit(state.copyWith(lastDeletedHabit: () => event.habit));
    await _localUserDataRepository.updateUserData(
      expectedUserId: expectedUserId,
      update: (current) => current.copyWith(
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
    if (!_habitsRepository.isAccountContextCurrent(context)) return;
    await _cancelHabitNotifications(event.habit);
    if (!_habitsRepository.isAccountContextCurrent(context)) return;
    await _reconcileNotifications();
  }

  Future<void> _onUndoDeletionRequested(
    HabitsOverviewUndoDeletionRequested event,
    Emitter<HabitsOverviewState> emit,
  ) {
    final context = _lastDeletedHabitContext;
    return HabitsRepository.runSerializedMutation(
      () => _undoDeletion(emit, context),
    );
  }

  Future<void> _undoDeletion(
    Emitter<HabitsOverviewState> emit,
    AccountContext? context,
  ) async {
    if (!_habitsRepository.isAccountContextCurrent(context)) {
      _lastDeletedHabitContext = null;
      emit(state.copyWith(lastDeletedHabit: () => null));
      return;
    }
    assert(
      state.lastDeletedHabit != null,
      'Last deleted habit can not be null.',
    );

    final habit = state.lastDeletedHabit!;
    final expectedUserId =
        context?.userId ?? _localUserDataRepository.currentUserId;
    _lastDeletedHabitContext = null;
    emit(state.copyWith(lastDeletedHabit: () => null));
    await _habitsRepository.saveHabit(habit, context: context);
    await _localUserDataRepository.updateUserData(
      expectedUserId: expectedUserId,
      update: (current) => current.copyWith(
        habitStreak: current.habitStreak + habit.streak,
        completed: current.completed + habit.streak,
        missed: current.missed + habit.missed,
        streakLeft: current.streakLeft + habit.streakLeft,
      ),
    );
    if (_habitsRepository.isAccountContextCurrent(context)) {
      await _reconcileNotifications();
    }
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
