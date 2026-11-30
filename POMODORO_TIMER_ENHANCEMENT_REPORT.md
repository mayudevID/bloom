# Pomodoro Timer Enhancement Report

## 1. Executive summary

The timer now uses a persisted run snapshot and deadline-derived countdown, with a monotonic in-process clock, serialized BLoC commands, manual session progression, and idempotent final focus credit. Android has an explicit foreground service, elapsed-realtime AlarmManager receiver, alarm permission fallback, notification actions, boot alarm restoration, and bundled completion sound. iOS uses scheduled local notifications and screen idle-timer control.

This is a code-level implementation. Host tests and Android flavor builds passed. Physical-device behavior remains unverified. The iOS simulator build did not reach compilation because the existing CocoaPods lockfile and resolved Firebase Auth pod versions conflict.

## 2. Initial architecture audit

The repository requested code-review-graph exploration, but the graph MCP tools were not exposed in this session. The audit therefore traced the current source and native configuration directly.

The starting implementation confirmed the supplied concerns:

- `Ticker` emitted a decrementing value every 100 ms; delayed execution could drift and the tick value was authoritative.
- `TimerBloc` was created inside `TimerPage` and owned a pausable stream subscription.
- `TimerPage` listened for completion to show notifications and dispatch focus-stat updates.
- `TimerState.props` compared only `duration`.
- Saved `PomodoroModel` JSON contained only `pomodoroId`, `title`, `session`, and `durationMinutes`; no runtime record existed.
- Android declared `dev.fluttercommunity.plus.androidalarmmanager` components although the package was not a declared dependency or used by source.
- `flutter_local_notifications` already handled Task/Habit notifications and permission requests. Existing Pomodoro alerts used an immediate `show`, shared a generic channel, and reused the template ID.
- The existing Add Timer number pickers already limited duration to 5–45 minutes and sessions to 1–5, but direct submission, persisted templates, and empty titles were not consistently validated.

## 3. Confirmed defects and root causes

Countdown authority lived in the periodic stream rather than a deadline. The view lifecycle owned session completion and statistics. Concurrent BLoC event handlers could overlap while awaiting I/O. Runtime state and completion idempotency were absent. Account data updates rebuilt snapshots and had no durable per-run credit marker. The existing notification sound was neither Pomodoro-specific nor bundled.

## 4. Existing configuration validation

The template format remains unchanged. Validation now enforces title length 1–25 after trimming, duration 5–45 minutes, session count 1–5, and nonnegative template IDs. The Add Timer UI shows an error for invalid submissions, the Cubit validates before saving and ignores repeated submission while submitting, the repository validates writes, and local storage drops malformed or invalid persisted templates. Defaults remain 25 minutes and 3 sessions.

## 5. Updated architecture and state machine

`PomodoroRuntime` is separate from the saved template and has schema version 1, run/template/user IDs, title and configuration snapshot, session indexes, status, timestamps/deadline, paused remaining time, generation, completion IDs, focus marker, and stable notification IDs. Its SharedPreferences key is `__pomodoro_runtime_v1__`.

The UI ticker now refreshes once per second and carries no elapsed-time value. `TimerBloc` calculates remaining time from a monotonic `Stopwatch` deadline during a process lifetime and uses persisted UTC deadlines for restoration. Pause saves the measured remaining duration; resume creates a fresh deadline. A sequential event transformer and generation checks serialize commands and reject stale ticks. States include running, paused, awaiting-next, completed, and cancelled; equality includes all public state fields.

Manual progression is preserved. Each session is explicitly started; the final session completes and credits the full configured focus duration automatically. A process restart restores running, paused, and awaiting-next states. Corrupt runtime data is discarded. Completed state remains readable for interrupted focus-credit recovery; cancelled state is never restored.

## 6. Android foreground service implementation

`PomodoroForegroundService` is registered as non-exported with `stopWithTask=false` and `foregroundServiceType="specialUse"`. It displays a quiet ongoing notification on a separate channel, uses a system countdown chronometer while running, and reflects paused/awaiting states. It uses `START_STICKY` only with a valid persisted active record and stops for completed, cancelled, or invalid state. No CPU wakelock or continuous polling is used.

Notification actions Pause, Resume, Start next session, and Cancel are state-checked by a non-exported receiver. Notification taps carry the existing template ID back through the activity/channel bridge to restore the active timer. A boot receiver restores the active session alarm; it does not automatically restart the foreground service at boot.

## 7. Android exact alarm implementation

The service schedules only the current session with `AlarmManager` using an elapsed-realtime wakeup deadline. It checks `canScheduleExactAlarms()` on Android 12+ and uses `setAndAllowWhileIdle()` when exact access is unavailable. Stable run identity and generation validation reject stale alarm broadcasts. Pause, cancellation, completion, and non-running states cancel the active alarm. The boot receiver re-creates a valid running alarm from persisted state.

Android 12+ alarm access can be denied or revoked. In that case delivery is inexact and is not represented as guaranteed precise delivery. `SCHEDULE_EXACT_ALARM` was already present and is reused; `USE_EXACT_ALARM` was not added. Force-stop and some manufacturer task-kill policies can still prevent delivery.

## 8. Notification channel configuration

Android now separates the low-importance ongoing channel from versioned `pomodoro_completion_v2`. Completion alerts use high importance/priority, alarm category/audio usage, vibration, and the bundled sound. Stable high-range IDs reserve 1,000,000,000–2,073,741,823 for completion notifications and 2,100,000,001 for the ongoing service notification, above Task IDs and Habit IDs (`habitId * 10 + day`). The completion notification has a content intent and the foreground notification stays silent and uses a separate ID/channel.

## 9. Custom audio source, license, and specifications

The sound is original and generated deterministically by `scripts/generate_pomodoro_alarm.py`; no third-party recording or license is used. It is a five-tone digital chime repeated over 25 seconds with a soft envelope and moderate amplitude. The asset is PCM WAV, 44,100 Hz, mono, 16-bit, and is bundled in Flutter assets, Android `res/raw`, and the iOS Runner target resources. All three copies were verified byte-identical. Release APK inspection confirmed the Flutter asset is present; Android resource shrinking completed successfully.

## 10. iOS implementation and platform limitations

iOS schedules the current session through `flutter_local_notifications`, uses the custom sound, cancels on pause/cancel, and reschedules on resume. The native channel controls `UIApplication.shared.isIdleTimerDisabled`; no background audio/location mode or AlarmKit dependency was added. AlarmKit is deferred.

iOS does not run arbitrary Flutter or Swift completion work while suspended. The scheduled alert can arrive while suspended; runtime reconciliation and focus credit occur when timer execution becomes available again (for example, when the active timer screen resumes). AlarmKit and an always-running native alarm engine were not implemented.

## 11. Wakelock lifecycle management

The timer screen requests screen-awake only while the session is running and the application is resumed. It releases on pause, backgrounding, screen completion, cancellation, and widget disposal. Android uses `FLAG_KEEP_SCREEN_ON`; iOS uses the idle-timer API. This is display-only behavior and does not hold a CPU wakelock.

## 12. Persistent runtime state and recovery strategy

Flutter and Android use the same Flutter SharedPreferences backing key. Native code commits the runtime JSON as a single preference value; Flutter reloads the preferences before recovery to avoid relying on stale cache state. Android alarm completion updates the run snapshot and focus data in one SharedPreferences editor commit. No second Flutter engine or native database was introduced.

Invalid state is validated before use. Session generation and run ID protect alarm/action callbacks. One runtime key prevents multiple active runs. Logout cancels the active notification/service and clears runtime data. Process restart and activity recreation restore from deadline; after device reboot, Android recreates the alarm but does not restore the ongoing foreground notification until Bloom is opened or the alarm fires.

## 13. Focus statistics integrity

Focus is credited only at final run completion, in the existing hours unit. `LocalUserDataRepository.creditPomodoroOnce` reads fresh user data and writes updated `totalFocus` plus the credited run ID into one serialized preferences value. Normal saves preserve this ledger for the same user. The Android alarm receiver applies the same run-ID and user-ID guard in its atomic preference commit. Paused and cancelled runs receive no focus credit. The run marker prevents duplicate timer/alarm callbacks from counting twice.

## 14. Production and development flavor compatibility

The implementation contains no hardcoded bundle/application ID in native alarm actions. Debug APK builds completed for `dev` and `prod`; a `dev` release APK also completed with resource shrinking. Existing Firebase JSON/plists, application IDs, names, and icons were not changed. The iOS sound is a Runner target resource shared by both schemes.

## 15. Added and modified files

Added: runtime model/store, native bridge, Android foreground service and alarm/action/boot receivers, deterministic alarm generator, bundled audio in Flutter/Android/iOS, and `test/features/pomodoro/pomodoro_runtime_test.dart`.

Modified: timer BLoC/events/states/ticker/page, Add Timer validation UI/Cubit, Pomodoro template storage validation, notification scheduling/routing, local user data focus credit, app dependency providers/logout cleanup, Android manifest, MainActivity, iOS AppDelegate/project resources, and `pubspec.yaml` asset declaration.

## 16. Dependencies

No dependency was added, removed, or upgraded. Existing `flutter_local_notifications` and `shared_preferences` integrations were reused.

## 17. Automated unit test results

`fvm flutter test`: **21 passed, 0 failed**. Coverage includes template serialization and bounds/defaults, invalid persisted templates, runtime serialization/corruption recovery, a deterministic three-session run, manual progression, pause/resume with a wall-clock adjustment, duplicate focus-credit rejection, and fake platform/storage integration.

## 18. Code-level integration test results

The host-side BLoC test connects fake monotonic/wall clocks, ticker, runtime store, user-data persistence, notification scheduler callbacks, and platform bridge. It simulates a full 3-session run and pause/resume. No device-backed `integration_test` was run, per instruction.

Native service/alarm receivers do not yet have separate JVM/Robolectric contract tests. Exact-alarm permission denial/revocation, receiver action behavior, cold notification navigation, wakelock lifecycle, account switching, and all recovery permutations are not individually automated. Their code paths compile for Android but these gaps remain **partially verified**.

## 19. Validation command results

- `fvm flutter pub get`: passed; no lockfile dependency changes.
- `fvm flutter analyze`: passed, no issues. Baseline at `HEAD` also analyzed with no issues.
- `fvm flutter test`: passed, 21 tests.
- `fvm flutter build apk --flavor dev --debug`: passed.
- `fvm flutter build apk --flavor prod --debug`: passed.
- `fvm flutter build apk --flavor dev --release`: passed; resource shrinking enabled.
- Android builds report a non-blocking NDK version warning (project 27.0.12077973; `integration_test`/`jni` request 28.2.13676358); all listed APK builds completed.
- `plutil -lint ios/Runner/Info.plist ios/Runner.xcodeproj/project.pbxproj`: passed.
- Android manifest XML parse: passed.
- Audio duration/format/hash validation: passed (25.0 seconds, PCM 16-bit mono 44.1 kHz; three copies identical).
- `aapt2 dump resources` on the release APK confirmed `raw/pomodoro_session_complete` survived resource shrinking.
- `git diff --check` with `core.whitespace=cr-at-eol`: passed for this repository’s CRLF timer page.
- `fvm flutter build ios --flavor dev --simulator --no-codesign`: blocked during `pod install`; `Podfile.lock` pins Firebase/Auth 12.9.0 while `firebase_auth` 7.0.1 requires 12.19.3. No CocoaPods update or unrelated dependency change was made.

## 20. Remaining risks and limitations

Actual Doze delivery, exact-alarm settings/revocation, foreground-service policy behavior, recent-task removal, force-stop behavior, reboot manufacturer differences, notification audibility/settings, and action/tap routing require device verification. Android `specialUse` requires an accurate Google Play Console foreground-service declaration and may receive policy review. iOS suspended delivery is system scheduled notification delivery, not guaranteed arbitrary background execution. The iOS build remains unverified due the existing CocoaPods lock conflict.

## 21. Required future device-level verification

Verify Android 12–15+ exact-alarm grant/denial/revocation, Doze, reboot, recent-task removal, manufacturer battery management, service action buttons, notification routing, sound/channel settings, and logout cleanup. Verify iOS background/suspended delivery, custom sound playback, foreground presentation, resume reconciliation, idle timer behavior, and both flavor resources. Do not treat host tests or APK compilation as OS lifecycle proof.

## 22. Required store configuration changes

Google Play Console must declare the `specialUse` foreground service and explain the user-facing timer use case. Exact alarm use must remain justified for session-end reminders; the implementation does not request `USE_EXACT_ALARM`. No App Store background mode or AlarmKit entitlement was added. No Firebase or app identifier changes are required.
