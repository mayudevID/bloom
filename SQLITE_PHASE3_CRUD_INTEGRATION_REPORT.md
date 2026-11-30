# SQLite Phase 3 CRUD Integration Report

## 1. Executive summary

Bloom now uses the existing `sqflite` foundation as the production persistence source for tasks, task history, habits and their occurrences, Pomodoro profiles, and recent Pomodoro state. Production APIs require an authenticated Firebase UID, publish repository projections only after committed writes, and stop exposing the prior account's projections on account changes.

Startup now verifies the database, resolves legacy ownership explicitly when local feature data exists, migrates that snapshot transactionally, then activates SQLite repositories. Firebase backup keeps its existing Firestore format; restore validates the complete supported payload and replaces the included collections atomically. The active Pomodoro runtime and user profile/statistics remain in SharedPreferences.

**Phase 3 status: `PHASE 3 COMPLETE — SQLITE CRUD ACTIVE — READY FOR PHASE 4`.** The required host validation passed. This is not release readiness; Phase 4 validation and native/device proof remain outstanding.

## 2. Repository baseline

- Repository: `/Users/maul089/Work/personal_project/bloom`
- Branch: `main`
- Baseline HEAD: `36282e598632f16d1d7e5d51dbd8136a9396796b`
- Flutter: `3.41.1`; Dart: `3.11.0`
- The starting worktree contained uncommitted Phase 2 and Phase 2.1 SQLite implementation, historical reports, and current integration edits. No files were staged. All changes included in the final commit are within SQLite integration, its required feature touch points, tests, dependencies, or reports.
- `AGENTS.md` and the Phase 1, Phase 2, and Phase 2.1 reports were read. Graph tools were unavailable for direct interactive narrowing; the automatic commit hook later analyzed the changed graph. Source and tests remain the implementation evidence.

## 3. Existing SQLite foundation reused

Reused the existing single-sandbox `bloom.db`, schema, DAOs, row mappers, account context, integrity verifier, migration metadata, explicit ownership resolver, legacy reader/migrator, and account-scoped backup transactions. The seven-table schema and `sqflite` engine were retained; no alternate database or new repository layer was introduced.

## 4. Outstanding Phase 2 and Phase 2.1 issues resolved

- Activated the foundation through production startup and repository wiring.
- Hardened migration validation and installation-wide ownership metadata checks.
- Connected database integrity and migration failures to a blocked/retryable startup gate.
- Added independent-connection migration contention coverage for different UIDs and the same UID.
- Replaced task delete-then-history-insert with the existing atomic task/history operation.
- Replaced account-agnostic feature notification and backup reads with account-bound sources.

## 5. Habit occurrence consistency corrections

`HabitsDao.put` now reads current configuration and occurrence rows inside the same transaction. Existing relational occurrence completion, schedule timestamps, time zones, and legacy flags override stale model snapshots. Missing occurrences from an ordinary configuration snapshot are retained; intentional schedule edits use the future-only schedule replacement path. Unknown occurrence payload fields and timestamp-less historical progress are preserved. Completion and undo update the relational occurrence and derived compatibility arrays/counters transactionally. `payload_json` is no longer allowed to replace newer relational values during reconstruction.

Focused tests cover stale snapshot preservation, payload extension-field preservation, completion undo, timestamp-less progress, account scoping, and cascading deletion.

## 6. Legacy migration validation improvements

The migrator validates source JSON before permissive model decoding. It rejects malformed JSON and collection shapes, invalid task/habit/Pomodoro fields, invalid dates, duplicate IDs, conflicting active/history IDs, invalid occurrence IDs/days/relationships, and invalid Pomodoro profiles or recent snapshots. Unrecognized or corrupt values return structured blocked outcomes; source preference values remain intact. Supported legacy habit defaults and timestamp-less progress are retained where the existing model explicitly supports them.

## 7. Account-scoped repository architecture

Production repositories use `SqliteTodosApi`, `SqliteTodosHistoryApi`, `SqliteHabitsApi`, and `SqlitePomodorosApi`, backed by account-scoped DAOs. Each mutation captures the immutable account context before persistence. It cannot retarget a write after an account switch. Feature operations without a valid account context fail rather than selecting a guest/default UID. `main.dart` is the only production composition root for the SQLite APIs.

## 8. Firebase Authentication lifecycle integration

Firebase UID is the canonical owner. Startup blocks feature access while database checks, ownership resolution, migration, and repository projection loading run. Login activates only the matching UID. Switching accounts invalidates prior repository generations, clears old projections, loads the new UID's rows, and reconciles notifications. Logout invalidates the context, stops feature operations, clears projections, and retains all SQLite rows. Local CRUD uses the already available Firebase identity and does not require a network request.

## 9. Legacy ownership resolution behavior

Non-empty installation-wide legacy collections are not assigned to the current or first account automatically. Startup asks the user to authorize import to the displayed account. Authorization is bound to that UID and the exact source fingerprint; changed data or account identity invalidates it. Choosing “Later” leaves the source untouched, makes no ownership claim, and keeps feature access gated until retry or sign-out. Empty/fresh installations initialize without claiming legacy ownership.

## 10. Production migration cutover

The startup order is database integrity check, immutable legacy snapshot and ownership preview, explicit authorization if needed, transactional import and ownership metadata, account-bound repository refresh, notification isolation/reconciliation, then feature navigation. A migration or integrity failure does not activate empty repositories or fall back to SharedPreferences writes. Migration metadata and imported rows commit together. Original legacy keys remain as recovery sources and are not cleared. Repeated startup does not resurrect deleted rows.

## 11. To Do List and history integration

Task and history CRUD now use SQLite. Existing IDs, tags, reminder timestamps, `isRepeat`, and task serialization remain intact. Create rejects active/history identifier conflicts. Completion reads current persisted state and is idempotent for repeated stale completion events. Moving to history and restoring from history use account-scoped atomic transactions and refresh both projections after commit. Reminder cancellation/rescheduling follows the committed database change. Existing history and undo flows are retained.

Task completion statistics remain SharedPreferences-backed. SQLite completion and preference counter changes cannot share one atomic transaction; a process failure between them can leave counters out of sync. This is not represented as cross-store atomicity.

## 12. Habit Tracker and occurrence integration

Habit CRUD and occurrence state now use SQLite. Creation, ordinary configuration updates, future schedule replacement, occurrence completion/undo, backup replacement, and deletion follow distinct operations. Existing local wall-clock scheduling, timezone/DST policy, finite occurrence count, unlock semantics, streak/missed rules, and five-minute reminder offset remain in the existing scheduling engine and progress logic. Persisted occurrence relationships are validated; the storage migration does not regenerate every schedule.

Habit summary statistics remain SharedPreferences-backed and are updated after SQLite changes. They do not participate in the same transaction.

## 13. Pomodoro profile and recent integration

Pomodoro profile CRUD and recent profile snapshots use SQLite with UID scope, existing identifiers, titles, session counts, duration validation, and serialization. Profile/recent clearing is transactional. Notification profile lookup now goes through the account-bound repository. Active runtime snapshots, run identifiers, deadlines, completion guards, focus credit, foreground service, alarms, and native notification actions remain on their existing SharedPreferences/native path.

## 14. Reactive repository state management

Repository subjects are projections of committed SQLite rows. A mutation commits before querying and publishing the new projection. Account changes increment projection generations and clear old emissions. Delayed queries publish only if both their query generation and immutable account context remain current. Cross-table task moves and backup restores refresh their affected projections after the shared transaction commits.

## 15. Notification integration and account isolation

Task, habit, and Pomodoro notification paths now query account-bound repositories instead of migrated SharedPreferences feature collections. Task IDs use a stable UID-namespaced identity. Habit metadata keys are UID-scoped; notification payloads carry the owner UID; taps reject missing, stale, or mismatched ownership. Reconciliation uses account generations and checks before platform operations. Legacy notifications without a UID are conservatively cancelled during account activation. If cancellation of prior-account notifications fails, the startup gate remains closed with a retry action rather than entering the new account.

Database mutation precedes notification scheduling/cancellation. A platform scheduling error does not roll back committed feature data; To Do save/edit and restore surfaces retryable scheduling outcomes, with lifecycle reconciliation available on resume. Domain reminder planner and repository tests cover priority, timing, capacity, post-commit ordering, persistence failure, and stable account-scoped task identity. Full platform-plugin cancellation/switch race tests and actual delivery remain unverified.

## 16. Firebase backup compatibility

Backup reads one transaction-scoped SQLite snapshot for the captured UID and preserves the existing `backupData/{uid}` fields: JSON-string `todosData`, `habitsData`, `pomodorosData`, and ISO `updatedAt`. Task history, recent Pomodoro, and runtime remain excluded. Existing Firestore stats writes remain separate. UID-scoped local backup metadata is written only after both remote writes succeed. Tests use an injected remote writer; no live Firebase calls were made.

## 17. Firebase restore integration

Restore captures and revalidates the current account context, validates the full payload before opening a write transaction, then atomically replaces only included active tasks, habits/occurrences, and Pomodoro profiles. Historical backups with missing collections leave those collections unchanged. Malformed values, duplicate IDs, and task/history conflicts reject the restore without clearing existing rows. Task history, recent Pomodoro, and active runtime remain unchanged. After commit, repository projections refresh and notifications reconcile. Network access is injected in tests; no live Firebase tests were run.

## 18. Remaining SharedPreferences responsibilities

SharedPreferences continues to own active Pomodoro runtime (`__pomodoro_runtime_v1__`), user profile/statistics (`__userdata_key__`), per-account backup success metadata, account-scoped habit notification metadata, and installation-wide notification permission preference. The five migrated feature keys remain physically available as read-only migration/recovery sources. No production startup, notification, or backup path uses them for normal CRUD. Legacy SharedPreferences API implementations remain only as inactive compatibility/test fixtures; production composition injects SQLite APIs.

## 19. Database initialization and failure handling

Healthy, retryable, corruption/schema, ownership, migration, and existing-record outcomes remain structured. Integrity or terminal migration failures keep feature access blocked; retry is shown only for retryable conditions. No automatic database deletion/recreation or SharedPreferences fallback was introduced. Notification isolation failure also blocks account entry until retry succeeds.

## 20. Production and development isolation

No application identifiers, Firebase project configuration, native build configuration, or flavor behavior were changed. Production remains `com.mayudevid.bloom`; development remains `com.mayudevid.bloom.dev`. Each app sandbox owns its own `bloom.db`.

## 21. Test implementation and results

Added account-context unit tests for activation, generation changes, invalidation, and missing/blank identity. Added host-side FFI SQLite tests for repository account isolation and commit-before-publish behavior, stale habit snapshots and undo, migration ownership/metadata and rollback, same-UID and different-UID claims across independent connections, restore atomicity/exclusions, backup parsing and account changes, and task notification identity. Existing habit, task, Pomodoro runtime, and reminder regression tests remain part of the full suite.

Final executed results:

| Validation | Result |
|---|---|
| `fvm flutter pub get` | PASS, exit 0; no broad dependency upgrades |
| `fvm dart format --output=none --set-exit-if-changed` on changed Dart files | PASS, 47 files, 0 changed |
| `fvm flutter analyze` | PASS, no issues found |
| `fvm flutter test test/core/database` | PASS, 32 tests |
| Focused home/settings/habit/To Do tests | PASS, 49 tests |
| `fvm flutter test` | PASS, 105 tests |
| `cd android && ./gradlew :app:testProdDebugUnitTest` | PASS, `BUILD SUCCESSFUL` |
| `cd android && ./gradlew :app:testDevDebugUnitTest` | PASS, `BUILD SUCCESSFUL` |
| `git diff --check` | PASS |

## 22. Files created and modified

Created: `lib/core/database/` (account context/lifecycle, database open/schema/integrity, DAOs, mappers, migration metadata/reader/resolver/migrator/results, SQLite feature APIs); `lib/features/home/data/load_backup_payload.dart`; database, backup, and settings tests under `test/core/database/`, `test/features/home/`, and `test/features/settings/`; and this report. The Phase 1, 2, and 2.1 reports remain historical evidence; only trailing Markdown whitespace in the Phase 2 and 2.1 reports was cleaned for the staged whitespace check. Their assessments were not changed.

Modified: production composition in `lib/main.dart`; notification integration in `lib/core/utils/notifications.dart`; habit API/repository/cubits; task API/repositories/cubits and reminder identity; backup API/repository/cubit/page; settings backup metadata integration; `pubspec.yaml`/`pubspec.lock`; and task reminder regression tests. All modified feature files are required SQLite cutover touch points.

## 23. Dependencies changed

Declared `sqflite` and `path` as direct dependencies and `sqflite_common_ffi` as a development dependency. The minimum Dart constraint changed from `>=2.12.0` to `>=2.16.0` for the selected storage dependencies. `pub get` resolved the checked-in-compatible versions; it did not upgrade unrelated packages. No Firebase, notifications, or native runtime dependency was added.

## 24. Mandatory acceptance results

| Category | Result |
|---|---|
| Critical integrity: occurrence authority, stale snapshot protection, validation, ownership, atomic migration/restore/task move | **Completed**; focused SQLite tests pass |
| Production CRUD: tasks, task history, habits/occurrences, profiles/recent Pomodoro | **Completed**; production composition uses SQLite APIs |
| Account isolation: UID scope, projection invalidation, stale operation protection, logout retention | **Completed** in implementation and host repository/lifecycle paths |
| Migration: startup cutover, explicit ownership, fresh install, idempotence, source preservation, fail-closed behavior | **Completed**; source ownership tests pass |
| Compatibility: reminders, existing backup shape, excluded collections, Pomodoro runtime, flavors | **Completed**; no live service or device claim |
| Essential code validation | **Completed**; analysis, 103 Flutter tests, focused FFI, and both Android JVM tasks pass |
| Failed mandatory requirements | **None identified by executed validation** |

## 25. Remaining Phase 4 work

Expand fault injection across every transaction boundary; broader DAO/account isolation matrices; additional malformed historical fixtures; long-running concurrent mutation/restore coverage; more DST/timezone round trips through database reopen; mocked plugin coverage for notification cancellation failures, account switches, stale taps, and scheduling retry; and final release stabilization/performance review. These are validation expansions; no known data-loss, ownership, or cross-account repository defect is intentionally deferred.

## 26. Known technical and platform limitations

- `sqflite_common_ffi` validates real host SQLite behavior, not the Android/iOS `sqflite` plugin implementation.
- Android Prod/Dev JVM tests validate compilation and JVM tests only; no device, emulator, iOS simulator, OS notification delivery, permission, reboot, or background behavior was tested.
- No live Firebase service tests were run; backup/restore network boundaries use test doubles.
- Plugin-level notification delivery and cancellation failure behavior has not been exercised end-to-end; source-level account checks and domain-level reminder tests are the available evidence.
- Task/habit statistics remain in SharedPreferences and cannot commit atomically with SQLite feature changes.
- Android Gradle emitted existing Gradle deprecation and NDK mismatch warnings. Native configuration was not changed to suppress them.

## 27. Commit information

All Phase 2, Phase 2.1, and Phase 3 SQLite implementation, tests, dependencies, and reports are consolidated into one local commit with the required subject:

```text
feat(storage): migrate core features to account-scoped sqlite
```

No push was performed. The final commit SHA and post-commit worktree verification are recorded in the completion response. This report is part of that commit, so it cannot embed its own resulting SHA without changing the commit.

## 28. Final readiness assessment

**`PHASE 3 COMPLETE — SQLITE CRUD ACTIVE — READY FOR PHASE 4`**

Production CRUD is account-scoped SQLite; explicit legacy ownership and transactional migration are active; backup/restore retain their current contract; and required code-level validation passes. Phase 4 and release readiness are not claimed.
