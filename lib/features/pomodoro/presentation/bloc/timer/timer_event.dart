part of 'timer_bloc.dart';

abstract class TimerEvent extends Equatable {
  const TimerEvent();

  @override
  List<Object> get props => [];
}

class TimerSet extends TimerEvent {
  const TimerSet(this.data);
  final PomodoroModel data;
}

class TimerStarted extends TimerEvent {
  const TimerStarted(this.duration, this.session);
  final int duration, session;
}

class TimerPaused extends TimerEvent {
  const TimerPaused();
}

class TimerResumed extends TimerEvent {
  const TimerResumed();
}

class TimerCancelled extends TimerEvent {
  const TimerCancelled();
}

class TimerNextSession extends TimerEvent {
  const TimerNextSession();
}

class TimerReset extends TimerEvent {
  const TimerReset();
}

class TimerTicked extends TimerEvent {
  const TimerTicked({required this.generation});
  final int generation;

  @override
  List<Object> get props => [generation];
}
