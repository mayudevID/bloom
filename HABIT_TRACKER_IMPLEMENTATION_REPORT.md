# Habit Tracker Implementation Report

## 1. Initial repository state and baseline

- Local `HEAD` at inspection: `8c94d54272ad796564bcde705fa4e8144bb1b05b` (`fix(pomodoro): harden concurrency permissions and wakelock lifecycle`).
- Remote `origin/HEAD` was checked with `git ls-remote` and matched the same commit. No newer remote source was available at implementation time.
- The working tree already contained the in-progress Habit Tracker implementation when this continuation began. Its changes were reviewed and retained; no unrelated dirty files were present.
- No history rewrite, force push, or remote push was performed.

## 2. Existing architectural findings

- Habit configuration and progress are stored in `HabitModel` through `LocalStorageHabitsApi` using a SharedPreferences JSON collection.
- Add, edit, overview, and detail behavior is owned by Cubits/BLoCs under `lib/features/habit/presentation/`.
- Habit notifications share `NotificationService` with Task and Pomodoro notifications. The installed plugin is `flutter_local_notifications 22.3.3`, with `timezone 0.11.0` and `flutter_timezone 5.0.1`.
- User profile totals are stored in the same local profile record used by Pomodoro. Habit updates now mutate only Habit fields through the repository's serialized profile mutation queue.
- The baseline's habit notifications repeated by weekday, were scheduled at occurrence time, and could change progress through notification processing. The Android main manifest did not declare the plugin's scheduled notification receivers.
- The repository-provided code-review-graph MCP tools were not exposed in this session, so scope was narrowed through direct source, call-site, manifest, dependency, and test inspection.
- No Figma, Firebase, network, or authentication changes were needed.

## 3. Implemented architecture

- Added `HabitScheduleEngine`, `HabitOccurrence`, `HabitProgressReconciler`, and `HabitReminderPlanner` in the Habit domain.
- The scheduler works with timezone-aware calendar dates and injected clocks in callers/tests. New schedules are finite and their occurrence records are the source for day dates and time-based eligibility.
- Habit configuration remains in `HabitModel`; the versioned `scheduleVersion`, occurrence records, and `legacyMissed` fields support migration without introducing a database or recurrence framework.
- Local persistence mutations, profile mutations, Habit detail operations, and notification reconciliation are serialized at their owning boundaries.

## 4. Scheduling algorithm

- Normalize selected weekdays to a sorted set using Dart's Monday `1` through Sunday `7` representation. Reject empty or invalid selections and durations outside 1–100.
- Starting with the local calendar date containing the start reference, construct each selected weekday's configured local hour and minute with timezone calendar arithmetic. Skip timestamps earlier than the start reference and continue until exactly N occurrences are generated.
- IDs are stable per habit/day number (`habitId:dayNumber`); timestamps are serialized as UTC instants and retain the IANA timezone name.
- Nonexistent DST wall times use the timezone package's normalization to the first valid local time after the gap. Ambiguous fall-back times use the earlier, pre-transition offset. Tests cover both policies.
- Reminder time is the occurrence instant minus five minutes. Occurrence eligibility uses the occurrence instant, not reminder delivery.

## 5. Duration and frequency semantics

- Duration now means the number of scheduled occurrences. The duration selector is still bounded to 1–100 and its label now says “occurrences”.
- Non-selected weekdays do not consume duration. New schedules stop after exactly N occurrences and completion/misses do not create replacements.
- When editing, elapsed/unlocked occurrences are preserved; configuration changes regenerate only future occurrences. A duration cannot be reduced below the preserved occurrence count.
- Legacy records lack reliable historical timestamps. Migration preserves checked/open arrays and counters, leaves their historical dates unknown, and generates only the recoverable remaining schedule. It does not fabricate old dates.

## 6. Occurrence state machine

- Status is derived as `locked`, `available`, `completed`, or `missed` from the scheduled timestamp, completion timestamp, and end of the occurrence's scheduled local day.
- Reconciliation unlocks occurrences automatically, marks an incomplete occurrence missed only after its scheduled local day ends, and is idempotent.
- A direct completion event is rejected while the corresponding occurrence is locked. Retrospective completion and unchecking are allowed for a valid unlocked occurrence and persist the resulting completion timestamp/state.
- Reminder callbacks only validate and navigate to a still-existing habit/occurrence. They do not mutate progress.
- The detail page subscribes to the current BLoC state, refreshes on resume, and schedules a one-shot timer for the next occurrence deadline. Timer and lifecycle subscriptions are disposed with the page.

## 7. Notification scheduling strategy

- Replaced indefinite weekday reminders with a finite plan from persisted occurrence records.
- Reconciliation selects the earliest upcoming Habit reminders, uses stable persisted notification ID allocations, removes obsolete Habit requests, and serializes reconciliation to prevent overlapping calls.
- Reminders more than five minutes away use a timezone-aware one-shot `zonedSchedule`; if the five-minute reminder point has passed but the occurrence is still upcoming, one immediate reminder is shown and recorded to prevent repeat delivery.
- Notifications carry habit and occurrence identity. Invalid payloads, deleted habits, deleted occurrences, and old payloads are ignored or cleaned up.
- A partial scheduling failure leaves the persisted habit intact. Stable IDs are persisted before scheduling so a later reconciliation replaces accepted requests instead of allocating duplicates. Add/edit surfaces a retry-on-next-open message when scheduling fails.
- Habit IDs use a dedicated range outside the existing Pomodoro notification range; Task IDs remain unchanged. The allocator checks pending IDs and stored allocations.

## 8. Android configuration and permissions

- Added the `ScheduledNotificationReceiver` and `ScheduledNotificationBootReceiver` declarations required by plugin 22.3.3, including boot and package-update actions, to the shared main manifest used by both flavors.
- A versioned `habit_alarm_v2` channel uses maximum importance, alarm audio attributes, alarm category, high priority, vibration, and audible default notification sound.
- Exact scheduling uses `exactAllowWhileIdle` when `canScheduleExactNotifications()` reports access and falls back to `inexactAllowWhileIdle` otherwise. Existing notification permission handling is reused.
- Exact-alarm permission, notification permission denial, Do Not Disturb, battery/OEM restrictions, and reboot delivery were inspected in code but were not verified on an Android device. The plugin's boot receiver reschedules persisted requests after reboot; it does not make a guarantee against vendor restrictions.
- No Habit full-screen intent or Habit foreground service was added. Existing manifest permissions/services belonging to other functionality were left intact.

## 9. iOS configuration and notification capacity

- iOS local notifications request alert, sound, and badge authorization through existing initialization, with foreground banner/list/sound presentation and time-sensitive interruption level.
- Habit planning subtracts current non-Habit pending requests from the 64-request application limit, then prioritizes earliest Habit reminders. It does not remove Task or Pomodoro requests.
- The finite queue is replenished on app startup/resume and other Habit reconciliation events. iOS cannot replenish a finite queue while the app remains terminated after pending requests are exhausted.
- Focus, silent mode, authorization, and operating-system delivery behavior remain controlled by iOS. No Critical Alerts entitlement is assumed.

## 10. Persistence and migration

- `HabitModel` now holds immutable copies of weekday, progress, and occurrence collections. JSON normalization tolerates malformed/missing legacy arrays and counters while preserving recoverable values.
- `scheduleVersion` prevents repeat migration. Migration retains Habit IDs/configuration and checked/open progress, preserves old missed totals separately, and does not invent historical timestamps.
- Generated JSON serialization was refreshed through the project's `build_runner` tooling.
- Backup restoration writes the restored collection before notification reconciliation. Clearing the collection reconciles away obsolete Habit notifications; deletion and undo retain/restore the original occurrence history.
- SharedPreferences writes are serialized but are not transactional across Habit storage, notification platform calls, and profile storage. On a partial failure, persisted Habit data remains available and startup/resume reconciliation can repair derived state; this is recovery behavior, not a cross-store transaction guarantee.

## 11. Lifecycle reconciliation

- Cold start and app resume reconcile occurrence progress independently of notification permission/delivery.
- Detail-page initialization and resume perform the same reconciliation; the page refreshes again at the next scheduled instant while open.
- On return after multiple days, elapsed occurrences become available/missed based on their own scheduled local dates and future occurrences remain locked. Expired reminders are excluded from the plan.
- Timezone lookup is refreshed during notification reconciliation. A timezone/system-clock change is repaired on the next startup, resume, or explicit reconciliation. Immediate handling while the app remains terminated is not established by this Dart implementation.

## 12. Statistics consistency

- The reconciler derives completed/open/missed/remaining Habit values from persisted occurrence state and checked-day data, then updates Habit totals without changing `taskCompleted`, `totalFocus`, or other profile fields.
- Profile writes share the serialized queue with Pomodoro credit operations and reload the latest persisted profile before applying changes.
- Existing `streak` behavior is preserved as the completed occurrence count; it is not silently redefined as a consecutive-day streak. `streakLeft` remains the remaining occurrence count.
- Reconciliation clamps remaining counters to valid bounds and repeated runs do not add duplicate missed counts.

## 13. Modified and new files

Modified:

- `android/app/src/main/AndroidManifest.xml`
- `lib/core/utils/notifications.dart`
- `lib/features/authentication/data/repositories/local_auth_repository.dart`
- `lib/features/habit/data/models/habit_model.dart`
- `lib/features/habit/data/models/habit_model.g.dart`
- `lib/features/habit/data/repositories/local_storage_habits_api.dart`
- `lib/features/habit/domain/habits_repository.dart`
- `lib/features/habit/presentation/bloc/add_habit/add_habit_cubit.dart`
- `lib/features/habit/presentation/bloc/edit_habit/edit_habit_cubit.dart`
- `lib/features/habit/presentation/bloc/edit_habit/edit_habit_state.dart`
- `lib/features/habit/presentation/bloc/habit_detail/habit_detail_bloc.dart`
- `lib/features/habit/presentation/bloc/habit_detail/habit_detail_event.dart`
- `lib/features/habit/presentation/bloc/habit_detail/habit_detail_state.dart`
- `lib/features/habit/presentation/bloc/habit_overview/habits_overview_bloc.dart`
- `lib/features/habit/presentation/pages/add_habit_page.dart`
- `lib/features/habit/presentation/pages/edit_habit_page.dart`
- `lib/features/habit/presentation/pages/habit_detail_page.dart`
- `lib/features/habit/presentation/pages/habit_tracker_page.dart`
- `lib/features/habit/presentation/widgets/day_streak_widget.dart`
- `lib/features/habit/presentation/widgets/get_duration_days.dart`
- `lib/features/home/presentation/bloc/main/main_cubit.dart`
- `lib/features/home/presentation/pages/home_page.dart`
- `lib/features/settings/presentation/bloc/settings_cubit.dart`
- `lib/main.dart`

New:

- `lib/features/habit/domain/habit_occurrence.dart`
- `lib/features/habit/domain/habit_progress_reconciler.dart`
- `lib/features/habit/domain/habit_reminder_planner.dart`
- `lib/features/habit/domain/habit_schedule_engine.dart`
- `test/features/habit/habit_schedule_engine_test.dart`
- `test/features/habit/habit_progress_reconciler_test.dart`
- `HABIT_TRACKER_IMPLEMENTATION_REPORT.md`

## 14. Unit test coverage

- Schedule generation for durations 1, 30, and 100; one and multiple weekdays; weekday normalization; exact count/order/IDs; invalid selections; before/at/after configured time; month/year/leap-year boundaries; midnight reminder crossing; New York DST gap/overlap; finite end; reminder timing/capacity; notification ID allocation; malformed legacy model data.
- Occurrence lock at reminder time, unlock at the scheduled instant, completion, missed cutoff, and completion persistence.
- Idempotent progress reconciliation and preservation of unrelated profile statistics.

## 15. Code-level integration test coverage

- Create → generate → persist finite schedule; duplicate save is idempotent.
- Premature completion is rejected; eligible completion is persisted with timestamp and profile totals.
- Startup recovery reconciles unlock/missed state repeatedly without duplicate statistics.
- Edit changes future schedule while preserving elapsed completion history.
- Delete and undo remove/restore occurrence history and reconcile profile totals.
- Habit tests pass without live plugin, Firebase, or network services.

Coverage is not exhaustive for all requested notification platform branches: exact-alarm granted/denied method-channel behavior, permission denial, partial plugin failures, duplicate callback delivery, native reboot handling, iOS's actual 64-request behavior, backup-restore failure injection, and widget timer transitions do not have dedicated automated integration tests in this change.

## 16. Executed validation and results

- `fvm flutter pub get` — PASS; dependencies resolved without changing dependency constraints.
- `fvm dart run build_runner build --delete-conflicting-outputs` — PASS; generated outputs built. The installed builder reported that this version ignores the removed `--delete-conflicting-outputs` option and emitted existing SDK/json_annotation constraint warnings.
- `fvm dart format` on modified Dart sources — PASS; formatted sources.
- `fvm flutter analyze` — PASS; no issues found.
- `fvm flutter test test/features/habit` — PASS; 18 Habit tests.
- `fvm flutter test` — PASS; 42 tests total, including all current Habit tests.
- `git diff --check` — PASS.
- `xmllint --noout android/app/src/main/AndroidManifest.xml` — PASS.
- Android APK/AAB, iOS build, device delivery, simulator behavior, and visual parity were not tested, per the no-device validation boundary.

## 17. Acceptance criteria verification matrix

| Acceptance area | Status | Evidence / remaining limit |
|---|---|---|
| Exactly N new scheduled occurrences; weekly frequency; Monday=1 through Sunday=7 | PASS | Engine implementation and schedule unit tests. |
| Local wall time, calendar boundaries, DST policy | PASS | Timezone-aware construction and deterministic engine tests. |
| Reminder at occurrence minus five minutes; reminder does not unlock | PASS | Planner/state unit tests; plugin delivery itself not verified. |
| Automatic unlock, missed cutoff, retrospective completion, idempotent recovery | PASS | Reconciler/BLoC implementation and focused tests. |
| Detail refresh at deadline and on app resume | PASS, DEVICE NOT VERIFIED | Deadline timer/lifecycle observer inspected; widget timing lacks a dedicated widget test. |
| Finite notifications, stable IDs, obsolete cancellation, earliest Habit capacity plan | PASS, PLATFORM NOT VERIFIED | Planner/allocator code and manifest inspection; no plugin method-channel integration tests. |
| Android scheduled/boot receivers, exact/inexact selection | PASS, DEVICE NOT VERIFIED | Plugin 22.3.3 APIs and manifest inspected; no OS delivery test. |
| iOS sound/banner/time-sensitive request and 64-request accounting | PASS, PLATFORM NOT VERIFIED | Plugin API configuration and budget logic inspected; no iOS request-capacity/delivery test. |
| Legacy data retained without fabricated timestamps | PASS WITH LIMITATION | JSON migration and model test; legacy historical dates cannot be recovered. |
| Profile totals preserve unrelated Task/Pomodoro fields | PASS | Shared profile mutation queue and integration assertions. |
| Backup restore, permission denial, callback duplicates, failed persistence recovery | NOT VERIFIED | Some code paths reconcile/retry; specific failure-injection tests are absent. |
| Production/development flavor compatibility | PASS, STATIC | Shared manifest and existing flavor definitions; no flavor device builds performed. |
| Required broad notification/native integration test matrix | NOT VERIFIED | The tests listed above do not cover every requested matrix case. |

## 18. Backward compatibility considerations

- Existing JSON keys remain present and are normalized instead of clearing local storage. New fields default to schema version 0 and are migrated once.
- Checked/open progress, old missed totals, IDs, and Habit configuration are preserved. Historical schedule dates that were never persisted remain unavailable and are intentionally not synthesized.
- Task and Pomodoro notification IDs/channels and profile fields are preserved. The Habit channel is versioned as `habit_alarm_v2` so Android can apply new channel behavior.

## 19. Known limitations and remaining risks

- Historical legacy progress cannot be represented as dated occurrence records without inventing timestamps; its recoverable counters/checkboxes remain the migration bridge.
- SharedPreferences does not provide a transaction spanning Habit storage, user profile, and OS notification requests. Startup/resume reconciliation repairs derived state after partial operations, but a crash between stores can briefly expose inconsistent values.
- Exact alarm permission, OS permission denial, channel user settings, Do Not Disturb, Focus, silent mode, OEM battery policy, and actual sound/banner delivery require platform verification.
- Timezone or system-clock changes are reconciled when the app starts/resumes or another reconciliation occurs. Re-zoning while the application remains terminated is not verified.
- iOS cannot maintain an unbounded queue while terminated. Existing Task/Pomodoro pending requests consume the 64-request budget; Habit reminders are limited to the remaining capacity.
- Some explicitly required notification failure, permission, restore, and UI-timer tests remain absent, so the broad automated test matrix is incomplete.

## 20. Behavior requiring future physical-device verification

- Android exact and inexact reminder delivery, permission revocation, boot/package-update rescheduling, alarms while idle, channel sound/vibration/heads-up, Do Not Disturb, and OEM battery constraints.
- iOS banner/lock-screen/sound behavior, time-sensitive handling under Focus, denied authorization, and actual pending request behavior at the 64-request limit.
- Foreground, background, and cold-start navigation from a reminder payload; detail unlock timing on a real lifecycle/timezone transition.
- No such device verification was performed or is claimed.

## 21. Decisions and assumptions

- Duration is N scheduled weekly occurrences and remains limited to 1–100.
- A nonexistent DST time moves to the first valid local time after the gap; a repeated wall time uses the earlier offset.
- Legacy elapsed/checked progress is retained conservatively. Its exact historic dates are considered unknown.
- Existing `streak` semantics are retained as a completed-count field because the baseline increments/decrements it with checkbox changes; no consecutive streak feature was added.
- New reminder requests use an app-owned notification ID range disjoint from the current Pomodoro range, then validate against stored allocations and pending requests.

## 22. Final implementation status

**INCOMPLETE — core scheduling, persistence, progress, notification planning, and Android/iOS request configuration are implemented, and the current analyzer/test suite passes.** The explicitly requested broad automated notification/platform failure matrix is not complete, and actual Android/iOS delivery remains unverified. The implementation must not be treated as fully accepted until those remaining test and platform checks are addressed.
