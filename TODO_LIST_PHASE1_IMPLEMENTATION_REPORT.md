# To-Do List Phase 1 Implementation Report

## 1. Executive summary

The task reminder path now persists task changes before scheduling, applies distinct Basic and Important notification presentation, uses stable task-owned notification IDs, retries reminder reconciliation at startup and resume, and integrates create/edit/complete/delete/undo/backup operations through `TodosRepository`. Android exact-alarm denial degrades to inexact scheduling; permission denial and scheduler errors are represented separately from persistence success. Reminder scheduling remains OS-local and one-time; the existing `isRepeat` JSON field is unchanged.

The implementation is **PARTIAL**. Code-level tests cover planning, persistence ordering, Cubit saves, lifecycle mutations, and concurrency using fakes. The requested exhaustive platform-channel tests for permissions, exact-to-inexact failures, notification interaction payloads, channel migration, and cross-feature capacity behavior are not implemented. No physical devices, emulators, or simulators were used, so this report does not claim operating-system delivery verification.

## 2. Baseline commit SHA

- Reference and latest `origin/main` commit: `94bebf8b39308b072db04589a640ba020e881102`.
- The local working tree was clean before implementation. The remote `main` head matched the requested baseline.

## 3. Initial implementation findings

- Task reminders used the shared `task_channel` configured at high importance and reused `taskId` directly as the platform notification ID.
- Task content exposed the internal task ID in the notification body.
- Add saved a task after starting notification scheduling without awaiting it; the page closed and showed success before persistence completed.
- Edit scheduled/cancelled reminders before saving, primarily when the date changed. Tag, title, and description changes did not reliably replace pending content.
- Completion/deletion cancellation lived in widgets or did not occur. Backup restore scheduled reminders before awaiting the backup write.
- `LocalStorageTodosApi` published new stream values before SharedPreferences writes completed, allowing stream/storage divergence on write failure.
- Habit scheduling already used `timezone`, `flutter_timezone`, stable habit IDs, and a pending-notification capacity calculation. Pomodoro owns separate Android native alarm/service behavior and iOS local notifications.
- The Flutter Local Notifications scheduled and boot receivers were already present in the Android manifest. No duplicate receiver was added.
- The repository-provided code-review-graph MCP tools were unavailable in this session, so inspection used repository source and searches.

## 4. Architectural changes

- Added `TodoReminderService`, `TodoReminderPlanner`, `TodoReminderPriority`, `TaskNotificationIdentity`, and explicit scheduling outcomes in the To-Do domain.
- `TodosRepository` now serializes task mutations and invokes reminder reconciliation only after the API confirms persistence. Backup restore writes first and then reconciles. Startup/resume reconcile persisted active tasks.
- `LocalStorageTodosApi` serializes writes and only emits stream values after successful persistence. Failed task deletion attempts to restore its prior reminder.
- Add and Edit Cubits now await saves, guard duplicate submissions, validate missing/past newly selected reminder times, and expose saving/error/reminder outcomes. Existing overdue tasks can still be edited without changing their reminder time.
- Task completion, deletion, undo, and backup mutations now flow through the repository reminder boundary. Widget-level task deletion cancellation was removed.

## 5. Basic and Important configuration

| Setting | Basic | Important |
|---|---|---|
| Android channel | `todo_basic_v2`, Task Reminders | `todo_important_v2`, Important Task Reminders |
| Android importance / priority | default / default | max / max |
| Android category / audio usage | reminder / notification | alarm / alarm |
| Android sound / vibration | standard sound and vibration | packaged `todo_important.wav`, distinctive vibration pattern |
| iOS interruption level | active | time-sensitive |
| iOS sound and presentation | standard sound, alert/banner/list | standard sound, alert/banner/list |
| Delivery time | Selected task date and time | Same selected task date and time |

Unknown stored tag strings fall back to Basic. Notification bodies use the task title and an optional concise description; task IDs remain only in the payload.

## 6. Android implementation details

- Added a short 1.4-second two-tone `android/app/src/main/res/raw/todo_important.wav`; it is in the shared `main` resource tree and is inherited by development and production flavors.
- The existing scheduled notification and boot receivers remain responsible for restoring plugin schedules after reboot/app update.
- The task scheduler checks notification authorization and `canScheduleExactNotifications()`. It tries exact-while-idle scheduling when allowed, catches a capability race, then falls back to inexact-while-idle. Fallback failure is reported as failed or denied after rechecking authorization.
- Exact-alarm settings are not opened from task creation or startup. The existing manifest permission remains; missing access produces an inexact schedule and UI guidance to enable “Alarms & reminders” in app settings.
- No task full-screen intent, foreground service, overlay, or wake-up behavior was added. `alarmClock` scheduling is not used.
- Existing app manifest permissions and activity settings predate this change and were not reconfigured.

## 7. iOS implementation details

- Added `Runner/Runner.entitlements` with the Time Sensitive Notifications entitlement and assigned it to the six Runner Debug, Profile, and Release flavor configurations. Both production and development configurations use the same entitlement file.
- Important reminders request `InterruptionLevel.timeSensitive`; Basic reminders use `active`. Both respect system notification settings and use normal local notification presentation.
- No Critical Alerts entitlement or behavior was added. Important reminders cannot guarantee bypass of Focus, Do Not Disturb, Silent Mode, or user settings.
- Scheduling capacity is capped at the iOS pending-notification limit of 64, including existing plugin notifications.

## 8. Notification permission and fallback behavior

- Notification authorization is checked before task scheduling. When denied, the task remains saved and the UI reports that notification access must be enabled in Settings.
- The existing app-wide notification permission request is gated in SharedPreferences so startup does not repeatedly prompt. Exact-alarm access is inspected without opening settings.
- A task reminder scheduled without Android exact-alarm access reports `scheduledInexact`; exact failure followed by inexact success is not reported as exact success.
- Scheduler errors return a failed reminder status while the persisted task remains available for startup/resume retry.
- Opening app notification settings and returning to Bloom triggers task reconciliation on resume.

## 9. Task lifecycle handling

- Create and edit persist first, then reconcile the task set. Reconciliation replaces the request at the same stable ID, covering reminder time, tag, title, and description changes.
- Disabled, completed, expired, deleted, or no-longer-active task requests are cancelled. Reopening an incomplete future task restores its reminder.
- Undo uses the same repository save path. Backup restoration awaits persistence before reconciliation.
- Startup and app resume re-read active tasks from SharedPreferences and reconcile idempotently. Expired tasks are retained in task storage and are not replayed.
- Deletion cancels first, then persists the deletion; if persistence fails, the prior reminder is restored as compensation.
- Task notification taps resolve the latest persisted task, safely reject malformed payloads, and avoid pushing a duplicate Task Detail route while that task is already open. Missing/deleted tasks are ignored.

## 10. Persistence and consistency strategy

- SharedPreferences remains the task source of truth; the storage stream updates only after a successful write.
- Repository and storage write queues serialize conflicting writes. Persistence failures prevent reminder scheduling.
- Reminder scheduling cannot be made atomic with SharedPreferences. The persisted task wins; failed scheduling is explicit and startup/resume reconciliation retries it.
- Deletion uses a compensating reminder restore if the task write fails. Other OS scheduler failures remain observable through status/logging and reconciliation.
- New task IDs use a secure random value within the existing task ID range. Creation rejects IDs present in either the active list or deletion history; duplicate IDs in backup input are rejected before replacing local data.
- Existing stored task IDs and the JSON fields, including `isRepeat`, are preserved.

## 11. Notification identifier and channel migration

- Task notification IDs use the stable range `100000000..199999999`, derived from the existing task ID range. This is separate from Habit Tracker IDs (`2100000000..2147483647`) and Pomodoro IDs (starting at `1000000000`).
- Reconciliation identifies legacy task notifications from their `type: task` payload, cancels those old task-owned requests, and schedules eligible tasks at the new identity. It never calls global notification cancellation and leaves unrelated payloads untouched.
- The old `task_channel` is left in place; Android channel importance is not mutated in place. New versioned channels are used for all migrated task schedules.
- Migration code is idempotent by stable ID and payload ownership. Automated interruption/restart migration tests remain outstanding.

## 12. Timezone handling

- Scheduling refreshes `flutter_timezone` and uses the initialized IANA timezone database with `TZDateTime`.
- Stored `DateTime` values are interpreted as local wall-clock times when their ISO JSON has no UTC suffix, matching existing picker/storage behavior. A timezone change therefore preserves the selected local clock time when the task is reconstructed, then reconciliation reschedules it in the new zone.
- DST gap/fold behavior is delegated to Dart `DateTime` construction and `timezone` conversion. Planner tests cover selected time preservation and boundary dates; they do not prove OS alarm delivery at a DST transition.
- There is no five-minute offset and no recurring task reminder behavior.

## 13. Shared notification capacity management

- Task and Habit reconciliation share a serialized queue; iOS Pomodoro notification creation also uses that queue so concurrent scheduling cannot race the pending-count calculation.
- Capacity counts existing non-task notifications and divides available task/habit slots deterministically by each feature's eligible reminder demand. Tasks are selected by nearest delivery time, with Important first for equivalent times. The task planner retains deferred tasks in persisted storage and includes a Basic opportunity when multiple slots exist and equally timed Important tasks otherwise occupy all selected slots.
- Habit schedules continue to account for pending non-habit notifications. Pomodoro notifications are not globally cancelled or replaced by task reconciliation.
- iOS cannot replenish deferred requests while Bloom remains unopened after a notification is delivered; reconciliation runs again on startup/resume or a later task mutation.
- Automated full-queue cross-feature and concurrency tests are not yet present.

## 14. Automated test coverage

New tests under `test/features/todolist/` cover:

- Time preservation without an early offset; disabled/completed/past exclusion; priority tie ordering; Basic fallback for unknown tags; ID stability/range; boundary date planning.
- Add/Edit Cubit persistence and validation, denied permission outcome, and duplicate Add submissions.
- Repository create/edit/priority/content update, completion/reopen, delete/restore, backup restore, duplicate IDs, persistence failure, deletion compensation, and concurrent writes.
- Demand-based capacity allocation between tasks and Habit Tracker reminders, including zero-capacity and single-feature demand.
- Legacy task JSON and `isRepeat` compatibility.

These tests use fakes and SharedPreferences test values. They do not mock the operating system notification plugin channel. The requested exhaustive exact permission/failure matrix, migration interruption/retry, lifecycle payload routing, and iOS-capacity interaction tests remain incomplete.

## 15. Executed validation commands and actual results

- `fvm flutter pub get` — passed; no dependency upgrades were requested.
- `fvm dart format --output=none --set-exit-if-changed <changed Dart paths>` — passed after formatting one recently edited integration test; the final check covered 16 files with no changes needed.
- `fvm flutter test test/features/todolist/` — passed; 22 To-Do tests passed.
- `fvm flutter test` — passed; 64 tests passed, including Habit Tracker and Pomodoro suites.
- `fvm flutter analyze` — exits 1 with 41 `info` lint diagnostics and no analyzer errors. Diagnostics include required trailing-comma/style rules and explicit platform defaults in the touched files.
- `plutil -lint ios/Runner.xcodeproj/project.pbxproj ios/Runner/Runner.entitlements` — passed; the entitlement is referenced by all six iOS flavor/build configurations. `file android/app/src/main/res/raw/todo_important.wav` confirmed a valid PCM WAV resource.
- `git diff --check` — passed after the final source and report edits.
- No native Android JVM test was run because Android Kotlin/Java source was not changed. No iOS build was run; entitlement/flavor configuration was statically inspected.
- No device, emulator, or simulator delivery test was run.

## 16. Modified files

- `lib/core/utils/notifications.dart`
- `lib/main.dart`
- `lib/features/home/presentation/bloc/main/main_cubit.dart`
- `lib/features/todolist/data/repositories/todo/local_storage_todos_api.dart`
- `lib/features/todolist/domain/todo_reminder_service.dart`
- `lib/features/todolist/domain/todos_repository.dart`
- `lib/features/todolist/presentation/bloc/add_todo/add_todo_cubit.dart`
- `lib/features/todolist/presentation/bloc/add_todo/add_todo_state.dart`
- `lib/features/todolist/presentation/bloc/edit_todo/edit_todo_cubit.dart`
- `lib/features/todolist/presentation/bloc/edit_todo/edit_todo_state.dart`
- `lib/features/todolist/presentation/pages/add_task_page.dart`
- `lib/features/todolist/presentation/pages/edit_task_page.dart`
- `lib/features/todolist/presentation/widgets/task_widget.dart`
- `android/app/src/main/res/raw/todo_important.wav`
- `ios/Runner/Runner.entitlements`
- `ios/Runner.xcodeproj/project.pbxproj`
- `test/features/todolist/todo_reminder_planner_test.dart`
- `test/features/todolist/todos_repository_reminders_test.dart`
- `test/features/todolist/todo_cubits_integration_test.dart`
- `TODO_LIST_PHASE1_IMPLEMENTATION_REPORT.md`

## 17. Regression assessment

- The full Flutter unit suite passed during implementation, including existing Habit Tracker schedule/progress tests and Pomodoro runtime tests.
- Habit five-minute reminder planning remains in its existing planner and channel.
- Pomodoro Android native runtime files and alarm receiver configuration were not modified. iOS Pomodoro scheduling was placed in the shared capacity queue but retains its existing payload, channel, sound, and time-sensitive presentation.
- Existing notification navigation for Habit and Pomodoro remains in place. Task navigation now reads current persisted task data.
- Production/development Firebase IDs and unrelated flavor configuration were not modified.
- Actual Android/iOS notification delivery, reboot restoration, Focus behavior, and sound-channel behavior remain unverified on operating systems.

## 18. Known platform limitations

- Android exact alarms require OS access; without it Bloom uses inexact scheduling, which can be delayed by the operating system.
- Android users can change channel sound/importance/vibration in system settings. A channel's settings cannot be forcibly changed after creation.
- iOS Time Sensitive behavior depends on OS authorization and user settings. It cannot guarantee interruption through Focus or Silent Mode.
- iOS permits at most 64 pending local notifications for the app. Deferred requests are replenished only when the app next runs/resumes or another reconciliation occurs.
- Reboot, app update, battery optimization, and notification delivery behavior are OS/plugin behavior and were not tested on devices in this code-only phase.

## 19. Remaining risks and unresolved requirements

- The mandatory breadth of unit tests for platform permissions, exact scheduling failure/fallback, timezone/DST conversion, notification response payloads, interrupted migration, and cross-feature capacity has not been completed.
- Scheduling configuration is exercised through application code but the plugin gateway is not dependency-injected; platform-channel behaviors therefore lack deterministic automated coverage.
- Existing legacy task collections containing duplicate task IDs are not automatically rewritten; new creates reject active/history duplicates and backup restore rejects duplicate IDs.
- Cancellation or reconciliation errors during deletion are surfaced through the mutation future; further UI reporting for delete/undo scheduling failures is not yet added.
- When there is only one free notification slot and both task and habit reminders are eligible, the capacity planner awards the slot to the task feature. Due-time comparison across task and habit candidates remains unimplemented and untested.
- `flutter analyze` reports informational lints and exits non-zero; no analyzer errors were observed.

## 20. Acceptance criteria checklist

- [x] Distinct Basic and Important Android channels and iOS interruption levels.
- [x] Both schedules target the selected date/time without a task-specific early offset.
- [x] Exact-alarm capability check and inexact fallback; no task-triggered privileged permission prompt.
- [x] Persistence before scheduling; serialized repository/storage mutations; failed persistence does not schedule.
- [x] Create/edit/completion/deletion/undo/backup/startup/resume reminder reconciliation paths.
- [x] Stable task IDs, legacy payload-based task migration, no global notification cancellation.
- [x] Android development/production shared sound resource and iOS flavor entitlements configured.
- [x] Automated task-planner/repository/Cubit tests and complete Flutter unit suite passed during implementation.
- [ ] Required exhaustive mocked permission, migration, interaction, cross-feature capacity, and concurrency matrix.
- [ ] Native build and actual Android/iOS OS delivery verification (explicitly outside this code-only test run).

## 21. Final implementation status

**PARTIAL** — implementation covers the central task lifecycle and platform configuration, but the acceptance criteria requiring exhaustive platform-channel and cross-feature capacity/migration test coverage remain unresolved. Operating-system delivery is not claimed.

## 22. Recommendation

Run a focused follow-up implementation phase to add an injectable notification gateway, deterministic platform-channel fakes, and the remaining permission, migration, navigation, and cross-feature capacity test matrix. Re-run analyzer and platform flavor configuration checks after that work. No release or delivery claim should be made from the current code-level tests alone.
