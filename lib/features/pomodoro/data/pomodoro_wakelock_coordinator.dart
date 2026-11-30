import 'package:flutter/widgets.dart';

import '../domain/pomodoro_runtime.dart';
import 'pomodoro_platform.dart';

/// Keeps the display awake only while a persisted session is running and the
/// application is visible. Ownership is application scoped, not screen scoped.
class PomodoroWakelockCoordinator with WidgetsBindingObserver {
  PomodoroWakelockCoordinator({
    required PomodoroRuntimeStore runtimeStore,
    required PomodoroPlatform platform,
    AppLifecycleState? Function()? lifecycleState,
  })  : _runtimeStore = runtimeStore,
        _platform = platform,
        _lifecycleState =
            lifecycleState ?? (() => WidgetsBinding.instance.lifecycleState);

  final PomodoroRuntimeStore _runtimeStore;
  final PomodoroPlatform _platform;
  final AppLifecycleState? Function() _lifecycleState;
  Future<void> _pending = Future<void>.value();
  bool? _applied;
  bool _disposed = false;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    reconcile().catchError((Object _) {});
  }

  Future<void> reconcile() {
    if (_disposed) return Future<void>.value();
    final next = _pending.then((_) async {
      if (_disposed) return;
      final runtime = await _runtimeStore.load();
      final shouldStayAwake = _lifecycleState() == AppLifecycleState.resumed &&
          runtime?.status == PomodoroRuntimeStatus.running;
      if (_applied == shouldStayAwake) return;
      _applied = shouldStayAwake;
      await _platform.setScreenAwake(shouldStayAwake);
    });
    _pending = next.catchError((Object _) {});
    return next;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    reconcile().catchError((Object _) {});
  }

  Future<void> dispose() async {
    if (_disposed) return;
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    await _pending;
    if (_applied != false) {
      _applied = false;
      await _platform.setScreenAwake(false);
    }
  }
}
