# Bloom SQLite Phase 4 — Final Validation and Stabilization

**Validation date:** 2026-12-01
**Repository:** `/Users/maul089/Work/personal_project/bloom`
**Phase 3 baseline:** `da9e02f4cf4bb5435b41886f153621a0f1dcc31b`
**Result:** `PHASE 4 COMPLETE — SQLITE MIGRATION FINALIZED AT CODE LEVEL`

## 1. Executive summary

Phase 4 validated the committed account-scoped SQLite cutover, added focused FFI and mocked-platform regression coverage, and corrected confirmed stale-state/account-context defects. SQLite remains the production source for tasks, task history, habits and occurrences, Pomodoro profiles, and recent Pomodoro. The existing seven-table schema, `sqflite` engine, backup payload, and SharedPreferences ownership boundaries remain unchanged.

The final host-side SQLite suite passed **50 tests** and the full Flutter suite passed **130 tests**. Flutter analysis, formatting, whitespace checks, and both Android flavor JVM tasks passed. No dependency or schema changes were needed. This is code-level validation; it is not device, OS notification delivery, or live Firebase certification.

## 2. Repository baseline and Phase 3 verification

| Item | Observed |
|---|---|
| Branch | `main`, tracking `origin/main` |
| Baseline HEAD | `da9e02f4cf4bb5435b41886f153621a0f1dcc31b` |
| Phase 3 subject | `feat(storage): migrate core features to account-scoped sqlite` |
| Baseline relationship | HEAD matched `origin/main`; Phase 3 was committed, not an assumed or uncommitted migration |
| Recent history | `36282e5 fix(todo): strengthen task reminders and priority notifications`; `94bebf8 fix(habit): enforce occurrence scheduling and alarm reminders`; `8c94d54 fix(pomodoro): harden concurrency permissions and wakelock lifecycle`; `6360808 feat(pomodoro): improve timer reliability and background execution` |
| Toolchain | FVM Flutter 3.41.1 stable; Dart 3.11.0 |
| Phase 4 starting tree | Unstaged Phase 4 candidate changes were present; no staged changes were present. They were reviewed and retained as task changes. `pub get` did not modify dependency files. |

The Phase 3 report records 105 tests in its detailed validation table and 103 in its mandatory acceptance table. Those historical figures conflict. The current run is authoritative for this working tree: **130 tests passed**. Earlier reports remain unchanged as historical evidence.

Repository instructions requested code-review-graph first. Graph MCP tools were not exposed; the local read-only CLI health check returned 1,851 nodes and 10,913 edges but `build_incomplete: true`. No graph queries were used. Source and tests were inspected directly.

## 3. Final production storage architecture

`lib/main.dart` constructs one `AppDatabase`, an `AccountContextSession`, the four SQLite feature APIs, the legacy migrator, account storage lifecycle, and repositories. Startup opens feature access only after integrity/ownership/migration and account projection initialization succeed. A feature operation without a valid production account context fails closed.

The database remains `bloom.db` in the application sandbox. The schema remains version 1 with the approved tables: `tasks`, `task_history`, `habits`, `habit_occurrences`, `pomodoro_profiles`, `pomodoro_recent`, and `migration_metadata`. No schema, engine, or database-framework change was made.

## 4. Post-migration persistence verification

Production composition uses `SqliteTodosApi`, `SqliteTodosHistoryApi`, `SqliteHabitsApi`, and `SqlitePomodorosApi`. Account-aware DAO predicates and repository projections bind their reads and writes to the captured Firebase UID. Mutations publish after commit and after a still-current account query.

A whole-application key search found no production CRUD, notification, or backup reads/writes to the five migrated SharedPreferences keys. Remaining references are the authorized legacy reader/migrator, inactive SharedPreferences compatibility API implementations (instantiated only by existing tests), historical test fixtures, and one commented-out controller reference. They were retained for recovery and compatibility.

## 5. Remaining SharedPreferences responsibilities

SharedPreferences continues to own active Pomodoro runtime (`__pomodoro_runtime_v1__`), user profile and statistics (`__userdata_key__`), per-account backup-success timestamps, account-scoped notification scheduling metadata, and the notification permission prompt preference. The five migrated collection values remain read-only migration/recovery sources. SharedPreferences has not been eliminated from the application.

## 6. Database integrity and lifecycle validation

Host-side `sqflite_common_ffi` tests verify connection reuse and retry after failed initialization, schema version/required structures, foreign key enforcement/checking, `quick_check` and `integrity_check`, and database reopening. Tests also verify that an invalid database file and an incompatible schema are reported without deleting or modifying the source file, and that FK violations and retryable busy/locked errors are classified appropriately.

An active transaction was held open while `AppDatabase.close()` ran; the committed record remained present after close and reopen. The tests support the existing contract that database close waits for in-flight work through the SQLite connection. Integrity checks are startup checks, not per-CRUD work. These are FFI results, not native `sqflite` plugin proof.

## 7. Legacy migration regression results

The FFI suite covers fresh/empty data, valid values for all five legacy collections, malformed and raw-type-invalid task JSON, source snapshot mutation, invalid/incomplete ownership metadata, duplicate/identity conflicts, transactional failure and retry, idempotent repeated import, source preservation, and same-UID/different-UID claims through independent connections. Existing SQLite records are not replaced by legacy re-import. No legacy key is deleted and no SharedPreferences/SQLite shared transaction is claimed.

## 8. Account isolation validation

Tests use separate UIDs with overlapping task, history, habit, occurrence, profile, and recent identifiers. They verify UID-scoped reads, mutations, replacement/restore, projections, logout retention, stale context rejection, and account-bound backup data. New race coverage verifies that a queued To Do mutation captured under Account A is rejected if Account B is active when it reaches the queue; a habit deletion undo cannot reuse Account A’s snapshot under Account B; and a delayed statistics write does not update a different UID.

Notification tests use a mocked `FlutterLocalNotificationsPlatform`: prior-account and ownerless feature requests are cancelled, unrelated or malformed requests are left alone, stale activation stops after the pending-request call, and cancellation failure is surfaced. A habit deletion order test confirms SQLite and statistics are committed before notification cancellation begins. A task completion test verifies that a mismatched preference profile cannot receive statistics for the active SQLite account. OS delivery and app-process lifecycle behavior are not inferred from these mocks.

## 9. Transaction integrity and concurrency

Real SQLite transactions are exercised with temporary on-disk databases. Trigger-based failures verify rollback for history restoration and multi-collection restore. Backup snapshot reads racing restore and task writes produce one of the valid serialized snapshots; concurrent task movement leaves one account-scoped history record. Existing migration claim contention tests cover independent database connections. `PRAGMA foreign_key_check` remains clean after tested rollback/retry paths.

## 10. Repository projection consistency

Repository tests verify publish-after-commit and that a delayed previous-account query cannot overwrite the current projection. Account-session changes clear projections and advance generations. Habit list retrieval now reads parent and occurrence rows in one transaction and fetches occurrences in one account-scoped query, avoiding the former per-habit query loop and mixed parent/child snapshots.

## 11. To Do List regression results

The full suite retains create/edit/complete/reverse/delete, reminder priority/timing/capacity, serialization including `isRepeat`, duplicate ID rejection, history retention, and reminder failure behavior. FFI fault injection verifies task-to-history and history-to-active moves roll back atomically. Concurrent moves leave the active/history state valid. Repeated identical completion intent is idempotent, so it does not increment the completion statistic twice.

Reminder work follows committed storage. A failed database mutation does not request scheduling; notification errors do not roll back committed tasks. Lifecycle reconciliation remains the recovery path.

## 12. Habit Tracker regression results

Tests cover configuration and occurrence persistence, completion/undo, timestamp-less legacy progress, schedule engine behavior, stale snapshot preservation, account-bound deletion, and cascading occurrence deletion. Relational occurrence ID, day, scheduled instant, timezone, completion instant, and supported legacy flags override stale payload fields. Unknown supported payload fields survive reconstruction. An older configuration snapshot cannot erase a newer occurrence or delete occurrences missing from the snapshot.

Future schedule replacement remains a separate future-only operation; the existing scheduling engine keeps duration, weekdays, unlock, missed, streak, local wall-clock, and five-minute reminder rules. No scheduling redesign was made.

## 13. DateTime, timezone, and DST validation

On-disk reopen tests preserve UTC and local task reminder ISO values and epoch milliseconds. Habit occurrence instants and `America/New_York` IANA timezone names survive persistence and reopen. The schedule engine’s existing spring gap behavior (02:30 resolves to 03:30) and fall overlap choice (first 01:30 occurrence) are asserted before/after persistence. Existing model/JSON compatibility remains covered by backup and legacy tests. No timezone policy was changed.

## 14. Pomodoro regression results

SQLite tests cover account-scoped profiles/recent snapshots, profile/recent clearing, and restore exclusions. The existing Pomodoro runtime suite passes, including snapshot compatibility, recovery, run-credit idempotency, timer progression, and foreground/wakelock orchestration. Active runtime, run IDs, deadlines, native alarms/actions, and focus credit remain on their existing SharedPreferences/native path. Flutter/native concurrent writes were not redesigned or newly claimed as safe.

## 15. Notification reliability and account isolation

Notification reconciliation and account activation share a serial operation queue. Each activation cancels stale/ownerless feature notifications through a mocked platform boundary; cancellation failure propagates so `main.dart` leaves account entry gated and retryable. Habit deletion now commits SQLite and updates preference statistics before plugin cancellation; a cancellation failure leaves the committed deletion intact for lifecycle reconciliation. Generation checks stop stale work after asynchronous platform calls. Task identity and habit metadata remain UID-scoped. Taps require a matching UID and current account before repository access.

The new mock-platform tests prove orchestration for cancellation, stale activation, and queue ordering. Existing To Do repository/reminder tests cover commit-before-schedule, persistence failure, and reminder retry/reconciliation paths. Actual pending-request capacity, OS delivery, permission prompts, and notification behavior after reboot/background execution remain platform-unverified.

## 16. Firebase backup compatibility

Backup tests use an injected remote writer and preserve `backupData/{uid}` with JSON-string `todosData`, `habitsData`, `pomodorosData`, and ISO `updatedAt`; existing model field names and empty collections remain compatible. Task history, recent Pomodoro, and active runtime remain excluded. The snapshot uses the originally captured UID even if the account changes while a remote write is pending. Statistics identity must match that UID. Remote failure does not write local backup-success metadata.

## 17. Firebase restore compatibility

Payload validation distinguishes explicitly empty, missing, malformed, duplicate, invalid, and history-conflicting collections. Restore replaces only included collections, leaves missing historical collections and local exclusions unchanged, and validates before opening its transaction. Trigger-injected failure rolls back all included collection writes; a safe retry succeeds, unrelated-account rows remain intact, and repository projections refresh after commit. Tests use local SQLite and Firebase test doubles; no live Firebase request was made.

## 18. Statistics consistency assessment

Task completion is idempotent at the SQLite state transition, habit aggregate updates derive current completion/missed/remaining values from authoritative active habit rows, and Pomodoro focus credit retains its SharedPreferences run-ID guard. Account-dependent preference updates now require the expected UID and no-op when the persisted profile belongs to another account. Backup also rejects statistics for a mismatched UID.

SQLite and SharedPreferences do not share an atomic transaction. A process interruption after a feature commit but before a preference update can leave statistics stale. Task completion totals and focus totals are cumulative and cannot be safely reconstructed from current active feature rows; deleted-task or deleted-habit history is not an event ledger. The existing live habit summary continues to represent current persisted habit progress. This limitation is documented rather than “repaired” by overwriting cumulative values from incomplete active records.

## 19. Database performance findings

The application reuses one database connection. Account filters and current indexes are used for task reminders, habit schedules, and habit projections. `HabitsDao.getAll` now uses one transaction plus one occurrence query instead of an N+1 loop. A read-only `EXPLAIN QUERY PLAN` probe against the exact schema showed `idx_tasks_reminders` used for account/status/date filtering, `idx_habit_occurrences_schedule` used for schedule selection, and the account/day unique index used for occurrence projections. The task query still uses a temporary B-tree for its final task-ID tie-break; no workload baseline justified a schema/index migration. No speculative cache or index was added.

## 20. Production and development isolation

Static configuration still reports `com.mayudevid.bloom` for production and `com.mayudevid.bloom.dev` for development. Both resolve `bloom.db` in their own app sandbox; no shared external path was added. Firebase project configuration remains unchanged and both flavors continue to use the existing shared Firebase project. Code/config checks do not prove installed Android/iOS sandbox behavior.

## 21. Legacy retention and downgrade limitations

Legacy values and installation-wide ownership metadata remain available for recovery. Normal CRUD neither changes legacy values nor reimports them after a completed migration. No cleanup or downgrade export was added. An older version that reads only SharedPreferences may show stale legacy data after SQLite cutover; retaining it is not a complete rollback strategy. Any source-key cleanup requires a separate, proven compatibility decision.

## 22. Confirmed defects discovered

1. A stale habit model payload could override newer relational occurrence identity, day, schedule, or timezone fields.
2. A queued To Do mutation could execute after account switching and bind to the newly active UID instead of its original account context.
3. Habit deletion undo retained an account-unbound snapshot, and delayed statistics writes lacked a UID check.
4. Habit deletion attempted plugin cancellation before the SQLite delete, so a platform failure blocked the user’s delete and its statistics update.
5. Notification account activation was not itself serialized with reconciliation operations.
6. Habit detail callbacks could publish their captured account’s completion after an awaited statistics write completed under a newer session.
7. Habit list reads queried occurrences separately per parent and did not share one read transaction.
8. Task completion selected the statistics owner independently from the captured SQLite account context, allowing a stale preference profile to receive another account’s completion increment.

## 23. Targeted corrections implemented

- Relational occurrence fields now override stale payload snapshots while preserving unknown payload fields.
- Habit account reads use a transaction and a single scoped occurrence query.
- To Do and habit mutations capture and revalidate account context; undo snapshots are invalidated across account changes.
- Profile/statistics updates compare the expected UID with the persisted profile UID.
- Account activation and reconciliation are serialized; activation cleanup cancellation errors remain visible to the account gate.
- Habit deletion and preference statistics now commit before plugin cancellation, leaving persisted state intact if that external operation fails.
- Task completion carries its captured SQLite account context through both the feature mutation and statistics owner check.
- Habit detail refresh/completion paths recheck context after awaited projection and statistics work before emitting.
- Restore/history rollback, DST persistence, backup identity, and notification cancellation behaviors gained focused regression tests.

## 24. Tests added or modified

- `test/core/database/database_integrity_test.dart`: non-destructive failure and retryable SQLite classification cases.
- `test/core/database/sqlite_backup_restore_test.dart`: restore rollback/retry and backup/restore/write ordering.
- `test/core/database/sqlite_feature_api_test.dart`: delayed stale projection protection.
- `test/core/database/sqlite_foundation_test.dart`: close/reopen, rollback, concurrent history, stale occurrence, and DST persistence cases.
- `test/core/database/sqlite_account_context_test.dart`: queued writes, stale undo, post-commit notification cancellation, delayed habit completion across account switches, and task statistics ownership.
- `test/core/utils/notification_account_isolation_test.dart`: mocked cancellation, stale activation, failure, and queue ordering.
- `test/features/authentication/local_user_data_repository_test.dart`: UID-bound preference update.
- `test/features/settings/save_backup_storage_api_test.dart`: mismatched statistics UID and in-flight account switch.

## 25. Actual validation results

| Command | Result |
|---|---|
| `fvm flutter pub get` | PASS, exit 0; 77 packages have newer versions outside current constraints |
| `fvm dart format --output=none --set-exit-if-changed` on changed Dart paths | PASS, 22 files, 0 changed |
| `fvm flutter analyze` | PASS, exit 0, no issues found |
| `fvm flutter test test/core/database` | PASS, exit 0, 50 tests |
| Focused account-context test | PASS, exit 0, 7 tests |
| Focused notification/auth/backup/restore tests | PASS, exit 0, 13 tests |
| `fvm flutter test` | PASS, exit 0, 130 tests |
| `cd android && ./gradlew :app:testProdDebugUnitTest` | PASS, exit 0, `BUILD SUCCESSFUL` |
| `cd android && ./gradlew :app:testDevDebugUnitTest` | PASS, exit 0, `BUILD SUCCESSFUL` |
| `git diff --check` | PASS, exit 0 |
| SQLite query-plan probe | PASS; account-aware indexes used as described above |

The invalid-format database test emits SQLite’s expected “file is not a database” diagnostic while proving the original file is retained. Android Gradle reports the existing Gradle 8.12 deprecation and NDK 27/28.2 mismatch warnings; native configuration was not changed. These diagnostics did not fail the gates.

## 26. Files created and modified

Created:

- `SQLITE_PHASE4_FINAL_VALIDATION_REPORT.md`
- `lib/core/utils/notification_account_isolation.dart`
- `test/core/database/sqlite_account_context_test.dart`
- `test/core/utils/notification_account_isolation_test.dart`
- `test/features/authentication/local_user_data_repository_test.dart`

Modified:

- `lib/core/database/app_database.dart`
- `lib/core/database/feature_daos.dart`
- `lib/core/utils/notifications.dart`
- `lib/features/authentication/data/repositories/local_auth_repository.dart`
- `lib/features/habit/domain/habit_progress_reconciler.dart`
- `lib/features/habit/domain/habits_repository.dart`
- `lib/features/habit/presentation/bloc/add_habit/add_habit_cubit.dart`
- `lib/features/habit/presentation/bloc/edit_habit/edit_habit_cubit.dart`
- `lib/features/habit/presentation/bloc/habit_detail/habit_detail_bloc.dart`
- `lib/features/habit/presentation/bloc/habit_overview/habits_overview_bloc.dart`
- `lib/features/settings/data/save_backup_storage_api.dart`
- `lib/features/todolist/domain/todos_repository.dart`
- `lib/features/todolist/presentation/bloc/todos_overview/todos_overview_bloc.dart`
- `test/core/database/database_integrity_test.dart`
- `test/core/database/sqlite_backup_restore_test.dart`
- `test/core/database/sqlite_feature_api_test.dart`
- `test/core/database/sqlite_foundation_test.dart`
- `test/features/settings/save_backup_storage_api_test.dart`

## 27. Dependencies changed

None in Phase 4. `pubspec.yaml` and `pubspec.lock` remain unchanged.

## 28. Final acceptance summary

| Area | Implementation evidence | Validation evidence | Result |
|---|---|---|---|
| Database integrity/lifecycle | Reused connection, schema verifier, fail-closed recovery | FFI integrity/FK/schema/failure/reopen tests | PASS |
| Legacy migration and retention | Transactional UID ownership, source fingerprint, no source deletion | Import/idempotence/contention/invalid-source tests | PASS |
| Account isolation/projections | UID predicates, captured contexts, projection generations | Two-account FFI and delayed-switch tests | PASS |
| Transactions/concurrency | Atomic task movement and backup restore | Trigger rollback and ordered race tests | PASS |
| To Do List | SQLite CRUD/history and post-commit reminders | Full Flutter suite plus on-disk rollback tests | PASS |
| Habit Tracker | Relational occurrence authority, post-commit notification cancellation, context-safe callbacks | Stale snapshot, undo, commit/cancel ordering, schedule, DST, account tests | PASS |
| DateTime/timezone | ISO/epoch and IANA timezone persistence | UTC/local/DST round trips after reopen | PASS |
| Pomodoro | SQLite profiles/recent; runtime remains SharedPreferences-backed | Database tests and runtime regression suite | PASS |
| Notifications | UID payload/metadata, serialized activation, failure gating | Mock plugin boundary and reminder orchestration tests | PASS |
| Firebase backup/restore | Existing contract, captured UID, atomic local restore | Test-double payload, failure, exclusion, rollback tests | PASS |
| Statistics | Idempotency and expected-UID checks; cross-store gap documented | Task/habit/Pomodoro and account-race tests | PASS |
| Performance | Reuse, bulk occurrence query, indexed account predicates | `EXPLAIN QUERY PLAN` against current schema | PASS |
| Flavor configuration | Existing identifiers and sandbox-relative filename | Static config and both JVM flavor tasks | PASS |
| Device/OS notification/live Firebase behavior | Explicitly excluded from this phase | Not run; limitations documented | OUT OF SCOPE — DOCUMENTED |

## 29. Remaining technical and platform limitations

- FFI tests exercise host SQLite, not native Android/iOS `sqflite` behavior.
- Android JVM tasks do not prove installed sandbox separation, device UI behavior, OS notification delivery, permission behavior, reboot, or background execution.
- No iOS simulator, physical device, emulator, manual UI, or live Firebase test was run.
- Backup document and remote statistics writes are separate Firebase writes. Local success metadata is written only after both succeed, but the remote documents are not one transaction.
- SQLite feature commits and SharedPreferences aggregate updates remain separate; interruption can leave statistics stale.
- User statistics are not a complete event ledger. Cumulative task/focus totals and deleted-item history cannot be reconstructed from current active rows.
- The task reminder plan still performs a small tie-break sort; no representative workload showed that a new index is warranted.
- The existing Gradle deprecation and NDK mismatch warnings remain.
- Account scoping is not database encryption or protection against unrestricted access to the app’s database file.

## 30. Final migration completion assessment

Applicable mandatory code-level acceptance checks pass, confirmed migration-related defects found in this phase were corrected, and the required test/analyzer/JVM gates pass. The documented cross-store statistics limitation and excluded platform/live-service behavior do not block this code-level phase. No native Pomodoro ownership redesign, all-preferences migration, schema migration, or production release certification is claimed.

**`PHASE 4 COMPLETE — SQLITE MIGRATION FINALIZED AT CODE LEVEL`**

## 31. Git commit information

The Phase 4 implementation corrections, regression coverage, and this report are consolidated into one local commit with subject:

```text
fix(storage): finalize sqlite migration and regression validation
```

No push was performed. The resulting SHA is reported in the completion response because this report is part of that commit.
