part of 'timer_bloc.dart';

abstract class TimerState extends Equatable {
  const TimerState(
    this.duration,
    this.session,
    this.isRunning,
    this.isCompleted,
  );
  final int duration;
  final int session;
  final bool isRunning;
  final bool isCompleted;

  @override
  List<Object> get props => [duration, session, isRunning, isCompleted];
}

class TimerInitial extends TimerState {
  const TimerInitial(
    int duration,
    int session,
    bool isRunning,
    bool isCompleted,
  ) : super(
          duration,
          session,
          isRunning,
          isCompleted,
        );

  @override
  String toString() => 'TimerInitial { duration: $duration }';
}

class TimerRunPause extends TimerState {
  const TimerRunPause(
    int duration,
    int session,
    bool isRunning,
    bool isCompleted,
  ) : super(
          duration,
          session,
          isRunning,
          isCompleted,
        );

  @override
  String toString() => 'TimerRunPause { duration: $duration }';
}

class TimerRunInProgress extends TimerState {
  const TimerRunInProgress(
    int duration,
    int session,
    bool isRunning,
    bool isCompleted,
  ) : super(
          duration,
          session,
          isRunning,
          isCompleted,
        );

  @override
  String toString() => 'TimerRunInProgress { duration: $duration }';
}

class TimerRunComplete extends TimerState {
  const TimerRunComplete(
    int duration,
    int session,
    bool isRunning,
    bool isCompleted,
  ) : super(
          duration,
          session,
          isRunning,
          isCompleted,
        );
}

class TimerRunAwaitingNext extends TimerState {
  const TimerRunAwaitingNext(
    int duration,
    int session,
    bool isRunning,
    bool isCompleted,
  ) : super(duration, session, isRunning, isCompleted);
}

class TimerRunCancelled extends TimerState {
  const TimerRunCancelled(
    int duration,
    int session,
    bool isRunning,
    bool isCompleted,
  ) : super(duration, session, isRunning, isCompleted);
}

class LoadingState extends TimerState {
  const LoadingState(
    int duration,
    int session,
    bool isRunning,
    bool isCompleted,
  ) : super(
          duration,
          session,
          isRunning,
          isCompleted,
        );
}
