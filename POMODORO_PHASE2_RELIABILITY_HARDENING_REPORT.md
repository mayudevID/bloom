# Pomodoro Phase 2 Reliability Hardening Report

## 1. Executive summary

Phase 2 added application-scoped screen-awake reconciliation, Flutter-isolate serialization for runtime and local user data writes, Android in-process serialization for alarm and notification-action receivers, exact-alarm fallback/reconciliation handling, and initial JVM policy tests. The work improves the identified races but does **not** complete the requested hardening: Flutter and native Android still share SharedPreferences without one cross-language atomic transition boundary. The requested comprehensive native service/receiver and concurrency test matrix is also not implemented. Do not treat this report as evidence that all Phase 2 acceptance criteria pass.

## 2. Baseline commit SHA

`636080852faefe08b491cb63ee80ee745a9c52f2`

## 3. Initial source code audit

Reviewed the Phase 1 report and source for the Pomodoro runtime model/store, TimerBloc, TimerPage, native service and receivers, MainActivity bridge, local user repository, app lifecycle/logout wiring, notification initialization/scheduling, Android manifest/Gradle setup, and iOS AppDelegate/SceneDelegate.

The root instructions requested code-review-graph MCP tools. Those tools were not exposed in this session; the audit was source-based. The prior report accurately described the broad Phase 1 behavior, but its claims that SharedPreferences writes were atomic did not cover concurrent read-modify-write transitions.

## 4. Confirmed concurrency defects and root causes

- TimerPage owned the wakelock and unconditionally disabled it on disposal, so navigating away from a running session could release the flag.
- Multiple Dart runtime store instances had no shared serialization around their asynchronous SharedPreferences operations.
- Local user writes and Pomodoro credit operations could overlap in Dart. A stale profile save could lose a newly credited focus value, even though the credited-run ledger itself was preserved.
- Native alarm and notification-action receivers read, validate, and replace runtime snapshots without a common in-process lock.
- A service update could write the payload supplied by a delayed command over a newer persisted runtime.
- Exact alarm scheduling checked permission but did not handle a `SecurityException` between permission check and exact scheduling.
- iOS notification initialization and the explicit permission helper both requested Darwin authorization, allowing duplicate permission request paths.

## 5. Potential risks investigated but not confirmed

- Android foreground-service survival, Doze delivery, process recreation, OEM task management, and actual notification channel behavior cannot be established by host tests.
- Actual iOS authorization prompts, scheduled alert delivery, and physical idle-timer behavior were not exercised.
- Account switching without the normal logout path was not shown to occur in current UI flows; only logout cleanup was traced.

## 6. Runtime state ownership strategy

Current ownership remains split: TimerBloc writes runtime state from Flutter; Android alarm/action receivers can also write the same SharedPreferences key. Android receiver operations now share a process-local synchronization lock, while Dart store operations share a Dart-isolate serialization queue. iOS continues to use the Flutter store. This is a partial mitigation, not the requested single authoritative Android owner.

## 7. Synchronization and atomicity guarantees

- Dart SharedPreferences load/save/clear operations are serialized among `SharedPreferencesPomodoroRuntimeStore` instances in the same Dart isolate.
- Local user save and focus-credit operations are serialized in the same Dart isolate. A same-user stale profile save now preserves the latest `totalFocus` and credited-run list.
- Android alarm and notification-action receiver read/validate/commit flows are synchronized against each other in the app process; completion side effects follow a successful commit.
- Delayed service updates are accepted only when the supplied run ID and generation match the currently persisted snapshot.

These guarantees do **not** serialize Dart writes against native Android writes. A cross-language compare-and-set transition API or a single native runtime owner remains necessary for the strict concurrency acceptance criteria.

## 8. Session completion idempotency

The existing run/session completion identifier, generation checks, and committed status transition remain in place. The native receiver lock prevents two native receiver callbacks from both observing the same running state within this process. Notification delivery remains an external side effect after persistence and is not exactly-once across process termination. A Flutter/native race remains possible because Flutter completion does not use the native lock.

## 9. Focus statistics concurrency protection

Dart focus credit remains guarded by user ownership and the credited-run ledger, and now serializes with Dart profile saves. Native final completion continues to credit through the same SharedPreferences editor commit as its runtime transition. Cross-language user-profile writes are not serialized, so concurrent native credit and Flutter profile persistence can still conflict. No guarantee is made for interrupted persistence beyond the existing durable ledger behavior.

## 10. Native Android unit testing architecture

Added JUnit 4 host-side tests under `android/app/src/test/` and extracted framework-independent runtime validation/alarm-delivery policy into `PomodoroRuntimePolicy`. No Robolectric or instrumentation test dependency was added.

## 11. Native Android test cases and results

The JVM suite covers alarm delivery policy for exact access granted/denied and older API levels, plus valid and malformed persisted-runtime policy values. It does not instantiate or verify the Android service, AlarmManager, receivers, notification manager, focus persistence, or service lifecycle adapters.

- Native JVM tests: 2 tests per flavor, 4 executions total.
- Dev debug unit tests: passed.
- Prod debug unit tests: passed.

## 12. Exact alarm permission handling

`SCHEDULE_EXACT_ALARM` remains the declared permission; `USE_EXACT_ALARM` was not added. Scheduling rechecks `canScheduleExactAlarms()` and chooses inexact allow-while-idle when access is unavailable. A `SecurityException` from exact scheduling falls back to inexact scheduling. A receiver for the supported exact-alarm permission-state-changed action reconciles a running persisted session after access is granted. Expired deadlines are scheduled at the current elapsed-realtime boundary and still pass through the existing run/generation validation.

Permission revocation after scheduling and before the next app execution cannot be reliably observed by the app; it is reconciled only on a later scheduling/recovery opportunity.

## 13. Notification permission handling

The foreground-service start path remains independent of `POST_NOTIFICATIONS`; Android continues to receive the required foreground notification request. Notification denial, global notification disablement, and user-disabled completion channel behavior were not automated or observed on a device. The app-wide notification startup policy remains in place for Task/Habit compatibility.

## 14. Permission fallback and recovery behavior

Exact alarm denial and scheduling-time security failure choose the inexact fallback without changing runtime state. Restored exact-alarm access causes active-state alarm reconciliation. iOS notification scheduling behavior and authorization-state distinctions were not changed beyond removing the duplicate Darwin permission request parameters from plugin initialization; the explicit existing permission helper remains the one request path.

## 15. Application-scoped wakelock implementation

Added `PomodoroWakelockCoordinator` and wired it at the application level. It reads persisted runtime and lifecycle state, serializes asynchronous reconciliation, and only enables the display while the app is resumed and the runtime status is `running`. TimerPage disposal no longer disables the display. Logout clears runtime state and reconciles the coordinator.

## 16. Android and iOS wakelock lifecycle behavior

Android applies/clears `FLAG_KEEP_SCREEN_ON` on the activity UI thread, reapplies based on running persisted state on resume, and clears it on pause. The method-channel enable request is ignored unless the persisted runtime is running.

iOS dispatches idle-timer changes to the main queue and restores the timer when the app/scene resigns active or enters background. Foreground restoration is driven by the Dart application lifecycle coordinator. No CPU wakelock or forced screen wake behavior was added.

## 17. Code-level integration test scenarios and results

No new end-to-end code-level integration scenario was added beyond the existing Flutter BLoC fake-platform/full-session path (which is included in the Flutter total below). New deterministic tests cover wakelock desired-state transitions, delayed wakelock command ordering, duplicate focus credit, and stale profile-save focus preservation. The requested 13 cross-component integration scenarios were not implemented as a distinct suite.

## 18. Regression test results

- Flutter tests executed: 24; passed: 24; failed: 0; skipped: 0.
- Native Android unit test executions across flavors: 4; passed: 4; failed: 0; skipped: 0.
- Distinct code-level integration scenarios outside those test totals: 0.
- The existing BLoC fake-platform integration test is counted once in the Flutter total.

## 19. Added and modified files

Added:

- `android/app/src/main/kotlin/com/mayudevid/bloom/PomodoroRuntimePolicy.kt`
- `android/app/src/test/kotlin/com/mayudevid/bloom/PomodoroRuntimePolicyTest.kt`
- `lib/features/pomodoro/data/pomodoro_wakelock_coordinator.dart`
- `POMODORO_PHASE2_RELIABILITY_HARDENING_REPORT.md`

Modified:

- `android/app/build.gradle`
- `android/app/src/main/AndroidManifest.xml`
- `android/app/src/main/kotlin/com/mayudevid/bloom/MainActivity.kt`
- `android/app/src/main/kotlin/com/mayudevid/bloom/PomodoroAlarmReceiver.kt`
- `android/app/src/main/kotlin/com/mayudevid/bloom/PomodoroForegroundService.kt`
- `ios/Runner/AppDelegate.swift`
- `ios/Runner/SceneDelegate.swift`
- `lib/core/utils/notifications.dart`
- `lib/features/authentication/data/repositories/local_auth_repository.dart`
- `lib/features/pomodoro/domain/pomodoro_runtime.dart`
- `lib/features/pomodoro/presentation/bloc/timer/timer_bloc.dart`
- `lib/features/pomodoro/presentation/pages/timer_page.dart`
- `lib/main.dart`
- `test/features/pomodoro/pomodoro_runtime_test.dart`

## 20. Dependency changes

Added JUnit 4.13.2 as an Android app test dependency. No Flutter dependency, Firebase configuration, CocoaPods lockfile, or unrelated dependency was changed.

## 21. Validation commands and actual results

- `fvm flutter pub get`: passed; no dependency lockfile change.
- `fvm flutter analyze`: passed with no issues.
- `fvm flutter test`: passed, 24 tests.
- `cd android && ./gradlew :app:testDevDebugUnitTest :app:testProdDebugUnitTest`: passed for both flavors (2 tests each).
- Android test tasks compiled the dev and prod debug Kotlin source sets.
- Android emitted existing Gradle deprecation and NDK mismatch warnings; no NDK or Gradle upgrade was made.
- No emulator, simulator, physical-device, iOS build, or CocoaPods operation was run.

## 22. Remaining risks and platform limitations

The central acceptance gap is that Dart and native Android mutations do not share a single atomic compare-and-set owner. Cross-language runtime completion, pause, cancellation, and focus persistence races are therefore not proven safe. Native service orchestration, action receivers, alarms, notification delivery, permission state distinctions, logout/account-switch races, and crash recovery lack the required host-side tests. Notification/channel behavior and physical wakelock behavior are unverified on devices.

## 23. Deferred and out-of-scope work

The required cross-language Android runtime coordinator and revision-checked transitions; complete native service/alarm/action/focus test suites; comprehensive permission tests; the requested concurrency scenario matrix; contextual permission UI; iOS authorization-state reconciliation tests; and device-level validation are still deferred. The pre-existing iOS CocoaPods dependency conflict, AlarmKit, audio asset changes, UI redesign, configuration changes, and unrelated dependency upgrades were not attempted.

## 24. Final commit SHA and commit message

Not recorded in this file because the report is intended to be committed with the implementation. If committed, the resulting SHA and requested commit message will be supplied in the final response.
