import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import '../../../../authentication/data/repositories/local_auth_repository.dart';
import '../../../data/models/pomodoro_model.dart';
import '../../../data/pomodoro_platform.dart';
import '../../../domain/pomodoro_runtime.dart';
import 'ticker.dart';

part 'timer_event.dart';
part 'timer_state.dart';

class TimerBloc extends Bloc<TimerEvent, TimerState> {
  TimerBloc({
    required Ticker ticker,
    required LocalUserDataRepository localUserDataRepository,
    required PomodoroRuntimeStore runtimeStore,
    required PomodoroRuntimeClock clock,
    required Future<void> Function(PomodoroRuntime) scheduleCompletion,
    required Future<void> Function(PomodoroRuntime) cancelCompletion,
    required PomodoroPlatform platform,
    Future<void> Function()? onRuntimeChanged,
  })  : _ticker = ticker,
        _localUserDataRepository = localUserDataRepository,
        _runtimeStore = runtimeStore,
        _clock = clock,
        _scheduleCompletion = scheduleCompletion,
        _cancelCompletion = cancelCompletion,
        _platform = platform,
        _onRuntimeChanged = onRuntimeChanged ?? _noOp,
        super(const LoadingState(0, 0, false, false)) {
    on<TimerEvent>(_onEvent, transformer: _sequential());
  }

  EventTransformer<TimerEvent> _sequential() =>
      (events, mapper) => events.asyncExpand(mapper);

  Future<void> _onEvent(TimerEvent event, Emitter<TimerState> emit) async {
    if (event is TimerSet) return _onSet(event, emit);
    if (event is TimerStarted) return _onStarted(event, emit);
    if (event is TimerPaused) return _onPaused(event, emit);
    if (event is TimerResumed) return _onResumed(event, emit);
    if (event is TimerCancelled) return _onCancelled(event, emit);
    if (event is TimerNextSession) return _onNextSession(event, emit);
    if (event is TimerTicked) return _onTicked(event, emit);
  }

  final Ticker _ticker;
  final LocalUserDataRepository _localUserDataRepository;
  final PomodoroRuntimeStore _runtimeStore;
  final PomodoroRuntimeClock _clock;
  final Future<void> Function(PomodoroRuntime) _scheduleCompletion;
  final Future<void> Function(PomodoroRuntime) _cancelCompletion;
  final PomodoroPlatform _platform;
  final Future<void> Function() _onRuntimeChanged;
  StreamSubscription<int>? _tickerSubscription;
  PomodoroRuntime? _runtime;
  PomodoroModel? _template;
  Duration? _monotonicDeadline;
  int _generation = 0;
  bool _completionInProgress = false;

  static Future<void> _noOp() async {}

  @override
  Future<void> close() async {
    await _tickerSubscription?.cancel();
    return super.close();
  }

  Future<void> _onSet(TimerSet event, Emitter<TimerState> emit) async {
    event.data.validate();
    _template = event.data;
    _tickerSubscription?.cancel();
    final saved = await _runtimeStore.load();
    if (saved?.status == PomodoroRuntimeStatus.completed) {
      await _creditFocusOnce(saved!);
      if (saved.templateId == event.data.pomodoroId) {
        _runtime = saved;
        _generation = saved.generation;
        emit(_stateFor(saved, 0));
        return;
      }
      await _runtimeStore.clear();
    }
    if (saved != null && saved.templateId == event.data.pomodoroId) {
      _runtime = saved;
      _generation = saved.generation;
      await _restore(saved, emit);
      return;
    }

    // A different in-flight run remains authoritative; opening another
    // template must never create a concurrent run.
    if (saved != null) {
      emit(
        _stateFor(
          saved,
          saved.status == PomodoroRuntimeStatus.running
              ? _remainingFor(saved)
              : saved.remainingMs,
        ),
      );
      return;
    }
    final initial = event.data.durationMinutes * Duration.millisecondsPerMinute;
    emit(TimerInitial(initial, 1, false, false));
    add(TimerStarted(initial, 1));
  }

  Future<void> _restore(
    PomodoroRuntime runtime,
    Emitter<TimerState> emit,
  ) async {
    if (runtime.status == PomodoroRuntimeStatus.running) {
      final remaining = _remainingFor(runtime);
      if (remaining <= 0) {
        await _completeSession(runtime, emit);
      } else {
        _monotonicDeadline =
            _clock.monotonicNow + Duration(milliseconds: remaining);
        _startDisplayTicker(runtime.generation);
        emit(_stateFor(runtime, remaining));
      }
    } else {
      emit(_stateFor(runtime, runtime.remainingMs));
    }
    await _onRuntimeChanged();
  }

  int _remainingFor(PomodoroRuntime runtime) {
    final deadline = runtime.sessionDeadlineMs;
    if (deadline == null) return runtime.remainingMs;
    return (deadline - _clock.wallNow.millisecondsSinceEpoch).clamp(0, 1 << 62);
  }

  TimerState _stateFor(PomodoroRuntime runtime, int remaining) {
    switch (runtime.status) {
      case PomodoroRuntimeStatus.running:
        return TimerRunInProgress(remaining, runtime.sessionIndex, true, false);
      case PomodoroRuntimeStatus.paused:
        return TimerRunPause(remaining, runtime.sessionIndex, false, false);
      case PomodoroRuntimeStatus.awaitingNextSession:
        return TimerRunAwaitingNext(0, runtime.sessionIndex, false, true);
      case PomodoroRuntimeStatus.completed:
        return TimerRunComplete(0, runtime.sessionIndex, false, true);
      case PomodoroRuntimeStatus.cancelled:
        return TimerRunCancelled(0, runtime.sessionIndex, false, false);
    }
  }

  Future<void> _onStarted(TimerStarted event, Emitter<TimerState> emit) async {
    final template = _template;
    if (template == null || event.duration <= 0 || _completionInProgress) {
      return;
    }
    final existing = _runtime;
    if (existing != null && existing.status == PomodoroRuntimeStatus.running) {
      return;
    }
    final now = _clock.wallNow;
    final totalMs = template.durationMinutes * Duration.millisecondsPerMinute;
    final isNewRun = existing == null ||
        existing.status == PomodoroRuntimeStatus.completed ||
        existing.status == PomodoroRuntimeStatus.cancelled;
    final previous = isNewRun ? null : existing;
    final session = previous == null ? 1 : previous.sessionIndex;
    final remaining = previous == null ? totalMs : previous.remainingMs;
    final userData = await _localUserDataRepository.getUserData().first;
    final runId = previous == null
        ? '${template.pomodoroId}-${now.microsecondsSinceEpoch}'
        : previous.runId;
    final runtime = PomodoroRuntime(
      schemaVersion: PomodoroRuntime.currentSchemaVersion,
      runId: runId,
      templateId: template.pomodoroId,
      userId: previous == null ? userData.userId : previous.userId,
      title: template.title.trim(),
      durationMinutes: template.durationMinutes,
      totalSessions: template.session,
      sessionIndex: session,
      completedSessions: previous == null ? 0 : previous.completedSessions,
      status: PomodoroRuntimeStatus.running,
      sessionStartedAtMs: now.millisecondsSinceEpoch,
      sessionDeadlineMs:
          now.add(Duration(milliseconds: remaining)).millisecondsSinceEpoch,
      remainingMs: remaining,
      generation: (previous?.generation ?? _generation) + 1,
      completionIds: previous?.completionIds ?? const [],
      focusCredited: previous?.focusCredited ?? false,
    );
    runtime.validate();
    _runtime = runtime;
    _generation = runtime.generation;
    _monotonicDeadline =
        _clock.monotonicNow + Duration(milliseconds: remaining);
    await _runtimeStore.save(runtime);
    await _onRuntimeChanged();
    await _scheduleCompletion(runtime);
    await _platform.startOrUpdate(runtime);
    _startDisplayTicker(runtime.generation);
    emit(TimerRunInProgress(remaining, session, true, false));
  }

  Future<void> _onPaused(TimerPaused event, Emitter<TimerState> emit) async {
    final runtime = _runtime;
    if (runtime == null || runtime.status != PomodoroRuntimeStatus.running) {
      return;
    }
    final remaining = _remainingMonotonic();
    if (remaining <= 0) {
      await _completeSession(runtime, emit);
      return;
    }
    await _tickerSubscription?.cancel();
    await _cancelCompletion(runtime);
    final paused = runtime.copyWith(
      status: PomodoroRuntimeStatus.paused,
      remainingMs: remaining,
      clearSessionTimestamps: true,
      generation: runtime.generation + 1,
    );
    _runtime = paused;
    _generation = paused.generation;
    _monotonicDeadline = null;
    await _runtimeStore.save(paused);
    await _onRuntimeChanged();
    await _platform.startOrUpdate(paused);
    emit(TimerRunPause(remaining, paused.sessionIndex, false, false));
  }

  Future<void> _onResumed(TimerResumed event, Emitter<TimerState> emit) async {
    final runtime = _runtime;
    if (runtime == null || runtime.status != PomodoroRuntimeStatus.paused) {
      return;
    }
    await _onStarted(
      TimerStarted(runtime.remainingMs, runtime.sessionIndex),
      emit,
    );
  }

  Future<void> _onCancelled(
    TimerCancelled event,
    Emitter<TimerState> emit,
  ) async {
    final runtime = _runtime;
    if (runtime == null || !runtime.isRestorable) {
      return;
    }
    await _tickerSubscription?.cancel();
    await _cancelCompletion(runtime);
    final cancelled = runtime.copyWith(
      status: PomodoroRuntimeStatus.cancelled,
      generation: runtime.generation + 1,
    );
    _runtime = cancelled;
    _generation = cancelled.generation;
    _monotonicDeadline = null;
    await _runtimeStore.save(cancelled);
    await _onRuntimeChanged();
    await _platform.stop();
    emit(TimerRunCancelled(0, cancelled.sessionIndex, false, false));
  }

  Future<void> _onNextSession(
    TimerNextSession event,
    Emitter<TimerState> emit,
  ) async {
    final current = _runtime;
    if (current == null ||
        current.status != PomodoroRuntimeStatus.awaitingNextSession ||
        current.completedSessions >= current.totalSessions) {
      return;
    }
    final now = _clock.wallNow;
    final duration = current.durationMinutes * Duration.millisecondsPerMinute;
    final next = PomodoroRuntime(
      schemaVersion: current.schemaVersion,
      runId: current.runId,
      templateId: current.templateId,
      userId: current.userId,
      title: current.title,
      durationMinutes: current.durationMinutes,
      totalSessions: current.totalSessions,
      sessionIndex: current.sessionIndex + 1,
      completedSessions: current.completedSessions,
      status: PomodoroRuntimeStatus.running,
      sessionStartedAtMs: now.millisecondsSinceEpoch,
      sessionDeadlineMs:
          now.add(Duration(milliseconds: duration)).millisecondsSinceEpoch,
      remainingMs: duration,
      generation: current.generation + 1,
      completionIds: current.completionIds,
      focusCredited: false,
    );
    _runtime = next;
    _generation = next.generation;
    _monotonicDeadline = _clock.monotonicNow + Duration(milliseconds: duration);
    await _runtimeStore.save(next);
    await _onRuntimeChanged();
    await _scheduleCompletion(next);
    await _platform.startOrUpdate(next);
    _startDisplayTicker(next.generation);
    emit(TimerRunInProgress(duration, next.sessionIndex, true, false));
  }

  int _remainingMonotonic() {
    final deadline = _monotonicDeadline;
    if (deadline == null) return 0;
    return (deadline - _clock.monotonicNow).inMilliseconds.clamp(0, 1 << 62);
  }

  void _startDisplayTicker(int generation) {
    _tickerSubscription?.cancel();
    _tickerSubscription = _ticker.tick(ticks: 1).listen((_) {
      add(TimerTicked(generation: generation));
    });
  }

  Future<void> _onTicked(TimerTicked event, Emitter<TimerState> emit) async {
    final runtime = _runtime;
    if (runtime == null ||
        runtime.generation != event.generation ||
        runtime.status != PomodoroRuntimeStatus.running) {
      return;
    }
    final remaining = _remainingMonotonic();
    if (remaining <= 0) {
      await _completeSession(runtime, emit);
    } else {
      emit(TimerRunInProgress(remaining, runtime.sessionIndex, true, false));
    }
  }

  Future<void> _completeSession(
    PomodoroRuntime runtime,
    Emitter<TimerState> emit,
  ) async {
    if (_completionInProgress ||
        runtime.generation != _generation ||
        runtime.status != PomodoroRuntimeStatus.running) {
      return;
    }
    _completionInProgress = true;
    try {
      await _tickerSubscription?.cancel();
      if (_remainingFor(runtime) > 0) {
        await _cancelCompletion(runtime);
      }
      final completionId = '${runtime.runId}:${runtime.sessionIndex}';
      if (runtime.completionIds.contains(completionId)) return;
      final completed = runtime.copyWith(
        completedSessions: runtime.completedSessions + 1,
        completionIds: [...runtime.completionIds, completionId],
        remainingMs: 0,
        clearSessionTimestamps: true,
        generation: runtime.generation + 1,
      );
      final isFinal = completed.completedSessions >= completed.totalSessions;
      final next = completed.copyWith(
        status: isFinal
            ? PomodoroRuntimeStatus.completed
            : PomodoroRuntimeStatus.awaitingNextSession,
        focusCredited: isFinal,
      );
      _runtime = next;
      _generation = next.generation;
      _monotonicDeadline = null;
      // Persist the idempotency marker before external side effects.
      await _runtimeStore.save(next);
      await _onRuntimeChanged();
      if (isFinal) await _creditFocusOnce(next);
      if (isFinal) {
        await _platform.stop();
      } else {
        await _platform.startOrUpdate(next);
      }
      emit(
        isFinal
            ? TimerRunComplete(0, next.sessionIndex, false, true)
            : TimerRunAwaitingNext(0, next.sessionIndex, false, true),
      );
    } finally {
      _completionInProgress = false;
    }
  }

  Future<void> _creditFocusOnce(PomodoroRuntime runtime) async {
    if (!runtime.focusCredited || runtime.userId == null) return;
    await _localUserDataRepository.creditPomodoroOnce(
      runId: runtime.runId,
      userId: runtime.userId!,
      hours: runtime.durationMinutes * runtime.totalSessions / 60,
    );
  }
}
