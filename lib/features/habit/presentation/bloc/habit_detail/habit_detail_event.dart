part of 'habit_detail_bloc.dart';

abstract class HabitDetailEvent extends Equatable {
  const HabitDetailEvent();

  @override
  List<Object> get props => [];
}

class HabitRefreshRequested extends HabitDetailEvent {
  const HabitRefreshRequested();
}

class HabitCompletionToggled extends HabitDetailEvent {
  const HabitCompletionToggled({
    required this.dayIndex,
    required this.isCompleted,
  });

  final int dayIndex;
  final bool isCompleted;

  @override
  List<Object> get props => [dayIndex, isCompleted];
}
