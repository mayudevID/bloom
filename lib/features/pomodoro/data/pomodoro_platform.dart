import 'package:flutter/services.dart';

import '../domain/pomodoro_runtime.dart';

/// Native Android foreground notification and screen-awake bridge.
/// iOS uses its supported local notification scheduler and idle timer API.
class PomodoroPlatform {
  static const MethodChannel _channel = MethodChannel('bloom/pomodoro');

  Future<void> startOrUpdate(PomodoroRuntime runtime) async {
    try {
      await _channel.invokeMethod<void>('startOrUpdate', runtime.toJson());
    } on PlatformException {
      // Timer persistence and the scheduled completion notification remain
      // available if a native foreground service cannot be started.
    } on MissingPluginException {
      // Host-side tests and unsupported platforms intentionally have no bridge.
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      // Best effort cleanup.
    } on MissingPluginException {
      // Unsupported platform.
    }
  }

  Future<void> setScreenAwake(bool awake) async {
    try {
      await _channel.invokeMethod<void>('setScreenAwake', awake);
    } on PlatformException {
      // The display setting must never affect timer correctness.
    } on MissingPluginException {
      // Unsupported platform.
    }
  }
}
