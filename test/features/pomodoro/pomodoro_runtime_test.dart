import 'dart:async';
import 'dart:convert';

import 'package:bloom/features/authentication/data/repositories/local_auth_repository.dart';
import 'package:bloom/features/authentication/data/models/user_data.dart';
import 'package:bloom/features/pomodoro/data/models/pomodoro_model.dart';
import 'package:bloom/features/pomodoro/data/pomodoro_platform.dart';
import 'package:bloom/features/pomodoro/data/pomodoro_wakelock_coordinator.dart';
import 'package:bloom/features/pomodoro/data/repositories/local_storage_pomodoros_api.dart';
import 'package:bloom/features/pomodoro/domain/pomodoro_runtime.dart';
import 'package:bloom/features/pomodoro/presentation/bloc/add_pomodoro/add_pomodoro_cubit.dart';
import 'package:bloom/features/pomodoro/presentation/bloc/timer/ticker.dart';
import 'package:bloom/features/pomodoro/presentation/bloc/timer/timer_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

PomodoroRuntime _runtime({required PomodoroRuntimeStatus status}) =>
    PomodoroRuntime(
      schemaVersion: 1,
      runId: 'run-wakelock',
      templateId: 1,
      userId: 'u1',
      title: 'Study',
      durationMinutes: 25,
      totalSessions: 3,
      sessionIndex: 1,
      completedSessions: 0,
      status: status,
      sessionStartedAtMs: status == PomodoroRuntimeStatus.running ? 1000 : null,
      sessionDeadlineMs: status == PomodoroRuntimeStatus.running ? 2000 : null,
      remainingMs: 1000,
      generation: 1,
      completionIds: const [],
      focusCredited: false,
    );

class MemoryRuntimeStore extends PomodoroRuntimeStore {
  PomodoroRuntime? value;
  @override
  Future<PomodoroRuntime?> load() async =>
      value?.isRestorable == true ? value : null;
  @override
  Future<void> save(PomodoroRuntime runtime) async => value = runtime;
  @override
  Future<void> clear() async => value = null;
}

class FakeTicker extends Ticker {
  // It is closed at the end of the host-side timer integration test.
  // ignore: close_sinks
  final StreamController<int> controller = StreamController<int>.broadcast();
  @override
  Stream<int> tick({required int ticks}) => controller.stream;
}

class FakePlatform extends PomodoroPlatform {
  int starts = 0;
  int stops = 0;
  final List<bool> wakeRequests = [];
  Completer<void>? wakeGate;
  Completer<void>? wakeEntered;
  @override
  Future<void> startOrUpdate(PomodoroRuntime runtime) async => starts++;
  @override
  Future<void> stop() async => stops++;
  @override
  Future<void> setScreenAwake(bool awake) async {
    wakeRequests.add(awake);
    if (awake && wakeGate != null) {
      wakeEntered?.complete();
      await wakeGate!.future;
      wakeGate = null;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Pomodoro configuration and runtime persistence', () {
    test('keeps template JSON compatible and validates supported bounds', () {
      final template = PomodoroModel(
        pomodoroId: 12,
        title: 'Study',
        session: 5,
        durationMinutes: 45,
      );
      expect(template.isValid, isTrue);
      expect(AddPomodoroState.initial().duration, 25);
      expect(AddPomodoroState.initial().session, 3);
      expect(template.toJson(), {
        'pomodoroId': 12,
        'title': 'Study',
        'session': 5,
        'durationMinutes': 45,
      });
      expect(
        PomodoroModel(
          pomodoroId: 1,
          title: '',
          session: 3,
          durationMinutes: 25,
        ).isValid,
        isFalse,
      );
      expect(
        PomodoroModel(
          pomodoroId: 1,
          title: 'x',
          session: 0,
          durationMinutes: 4,
        ).isValid,
        isFalse,
      );
    });

    test('recovers valid runtime and discards malformed persisted data',
        () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final store = SharedPreferencesPomodoroRuntimeStore(preferences);
      const runtime = PomodoroRuntime(
        schemaVersion: 1,
        runId: 'run-1',
        templateId: 12,
        userId: 'user-1',
        title: 'Study',
        durationMinutes: 25,
        totalSessions: 3,
        sessionIndex: 1,
        completedSessions: 0,
        status: PomodoroRuntimeStatus.paused,
        sessionStartedAtMs: null,
        sessionDeadlineMs: null,
        remainingMs: 1234,
        generation: 4,
        completionIds: [],
        focusCredited: false,
      );
      await store.save(runtime);
      expect((await store.load())?.remainingMs, 1234);

      await preferences.setString(
        SharedPreferencesPomodoroRuntimeStore.key,
        '{bad json',
      );
      expect(await store.load(), isNull);
      expect(
        preferences.containsKey(SharedPreferencesPomodoroRuntimeStore.key),
        isFalse,
      );
    });
  });

  test('application wakelock follows persisted running and foreground state',
      () async {
    final store = MemoryRuntimeStore();
    final platform = FakePlatform();
    var lifecycle = AppLifecycleState.resumed;
    final coordinator = PomodoroWakelockCoordinator(
      runtimeStore: store,
      platform: platform,
      lifecycleState: () => lifecycle,
    );

    await coordinator.reconcile();
    expect(platform.wakeRequests, [false]);
    store.value = _runtime(status: PomodoroRuntimeStatus.running);
    await coordinator.reconcile();
    expect(platform.wakeRequests, [false, true]);
    lifecycle = AppLifecycleState.paused;
    await coordinator.reconcile();
    expect(platform.wakeRequests, [false, true, false]);
    lifecycle = AppLifecycleState.resumed;
    store.value = _runtime(status: PomodoroRuntimeStatus.paused);
    await coordinator.reconcile();
    expect(platform.wakeRequests, [false, true, false]);
    await coordinator.dispose();
  });

  test('queued wakelock operations apply the latest persisted state last',
      () async {
    final store = MemoryRuntimeStore()
      ..value = _runtime(status: PomodoroRuntimeStatus.running);
    final platform = FakePlatform()
      ..wakeGate = Completer<void>()
      ..wakeEntered = Completer<void>();
    final coordinator = PomodoroWakelockCoordinator(
      runtimeStore: store,
      platform: platform,
      lifecycleState: () => AppLifecycleState.resumed,
    );

    final enable = coordinator.reconcile();
    await platform.wakeEntered!.future;
    store.value = _runtime(status: PomodoroRuntimeStatus.cancelled);
    final disable = coordinator.reconcile();
    platform.wakeGate!.complete();
    await Future.wait([enable, disable]);
    expect(platform.wakeRequests, [true, false]);
    await coordinator.dispose();
  });

  test('concurrent focus credit and stale profile save preserve focus data',
      () async {
    SharedPreferences.setMockInitialValues({
      LocalUserDataRepository.kUserDataKey:
          '{"userId":"u1","email":"u@example.test","name":"Before","habitStreak":0,"taskCompleted":0,"totalFocus":0.0,"missed":0,"completed":0,"streakLeft":0}',
    });
    final preferences = await SharedPreferences.getInstance();
    final repository = LocalUserDataRepository(sharedPreferences: preferences);
    final credits = await Future.wait([
      repository.creditPomodoroOnce(runId: 'run-1', userId: 'u1', hours: 1),
      repository.creditPomodoroOnce(runId: 'run-1', userId: 'u1', hours: 1),
    ]);
    expect(credits.where((credited) => credited), hasLength(1));

    final stale = UserData.fromJson(const {
      'userId': 'u1',
      'email': 'u@example.test',
      'name': 'After',
      'habitStreak': 1,
      'taskCompleted': 0,
      'totalFocus': 0.0,
      'missed': 0,
      'completed': 0,
      'streakLeft': 0,
    });
    await repository.saveUserData(stale);
    await preferences.reload();
    final saved = jsonDecode(
      preferences.getString(LocalUserDataRepository.kUserDataKey)!,
    ) as Map<String, dynamic>;
    expect(saved['totalFocus'], 1.0);
    expect(saved['creditedPomodoroRuns'], ['run-1']);
  });

  test('filters invalid persisted templates', () async {
    final valid = PomodoroModel(
      pomodoroId: 11,
      title: 'Focus',
      session: 3,
      durationMinutes: 25,
    );
    SharedPreferences.setMockInitialValues({
      LocalStoragePomodorosApi.kPomodorosCollectionKey: jsonEncode([
        valid.toJson(),
        {
          'pomodoroId': 12,
          'title': '',
          'session': 8,
          'durationMinutes': 0,
        },
      ]),
    });
    final preferences = await SharedPreferences.getInstance();
    final api = LocalStoragePomodorosApi(plugin: preferences);
    expect(
      (await api.getPomodoros().first).map((item) => item.pomodoroId),
      [11],
    );
  });

  test('serializes deadline timer, manual progression, duplicate credit guard',
      () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    // Store valid JSON for the existing local user profile format.
    await preferences.setString(
      LocalUserDataRepository.kUserDataKey,
      '{"userId":"u1","email":"u@example.test","name":null,"habitStreak":0,"taskCompleted":0,"totalFocus":0.0,"missed":0,"completed":0,"streakLeft":0}',
    );
    final userRepository = LocalUserDataRepository(
      sharedPreferences: preferences,
    );
    final store = MemoryRuntimeStore();
    final ticker = FakeTicker();
    final platform = FakePlatform();
    var now = DateTime.utc(2026);
    var monotonic = Duration.zero;
    final bloc = TimerBloc(
      ticker: ticker,
      localUserDataRepository: userRepository,
      runtimeStore: store,
      clock: PomodoroRuntimeClock(
        wallClock: () => now,
        monotonicClock: () => monotonic,
      ),
      platform: platform,
      scheduleCompletion: (_) async {},
      cancelCompletion: (_) async {},
    );
    final template = PomodoroModel(
      pomodoroId: 12,
      title: 'Study',
      session: 3,
      durationMinutes: 5,
    );

    final firstRunning = bloc.stream.firstWhere((s) => s is TimerRunInProgress);
    bloc.add(TimerSet(template));
    await firstRunning;
    expect(
      store.value!.sessionDeadlineMs,
      now.add(const Duration(minutes: 5)).millisecondsSinceEpoch,
    );

    monotonic += const Duration(minutes: 2);
    now = now.subtract(const Duration(days: 1)); // wall clock changed
    final elapsedDisplay = bloc.stream.firstWhere(
      (s) => s is TimerRunInProgress && s.duration == 3 * 60 * 1000,
    );
    ticker.controller.add(0);
    await elapsedDisplay;
    final paused = bloc.stream.firstWhere((s) => s is TimerRunPause);
    bloc.add(const TimerPaused());
    expect((await paused).duration, 3 * 60 * 1000);
    now = now.add(const Duration(hours: 4)); // paused time is not charged
    final resumed = bloc.stream.firstWhere((s) => s is TimerRunInProgress);
    bloc.add(const TimerResumed());
    await resumed;

    for (var session = 1; session <= 3; session++) {
      final elapsed = session == 1
          ? const Duration(minutes: 3)
          : const Duration(minutes: 5);
      now = now.add(elapsed);
      monotonic += elapsed;
      final completed = bloc.stream.firstWhere(
        (s) => session < 3 ? s is TimerRunAwaitingNext : s is TimerRunComplete,
      );
      ticker.controller.add(0);
      final state = await completed;
      expect(state.session, session);
      if (session < 3) {
        final nextRunning =
            bloc.stream.firstWhere((s) => s is TimerRunInProgress);
        bloc.add(const TimerNextSession());
        await nextRunning;
      }
    }

    expect(platform.starts, 7);
    expect(platform.stops, 1);
    expect(store.value!.status, PomodoroRuntimeStatus.completed);
    expect(
      await userRepository.creditPomodoroOnce(
        runId: store.value!.runId,
        userId: 'u1',
        hours: 0.25,
      ),
      isFalse,
    );
    expect(userRepository.getUserDataDirect().totalFocus, 0.25);
    await bloc.close();
    await ticker.controller.close();
  });
}
