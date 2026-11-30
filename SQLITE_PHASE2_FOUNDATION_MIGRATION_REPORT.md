# SQLite Phase 2 Foundation and Migration Report

**Status: PHASE 2 INCOMPLETE — NOT READY FOR PHASE 3**
**Audit baseline:** `36282e598632f16d1d7e5d51dbd8136a9396796b`
**Current source baseline at start:** branch `main`, HEAD `36282e598632f16d1d7e5d51dbd8136a9396796b`
**Toolchain:** FVM Flutter 3.41.1, Dart 3.11.0

## 1. Executive summary

Implemented an opt-in account-scoped SQLite v1 foundation using `sqflite`, with seven relational tables, account-required DAOs, row mappers, atomic task-to-history movement, atomic account backup replacement, a consistent backup snapshot reader, and an explicitly invoked legacy SharedPreferences migrator. Host SQLite tests use `sqflite_common_ffi` and a real SQLite engine.

The production app still uses SharedPreferences. `AppDatabase` and `LegacyDataMigrator` are not referenced from `lib/main.dart`; no production migration or SQLite-backed repository is activated. The current migration test set demonstrates key safety paths, but does not cover the complete requested acceptance matrix. Automated database corruption detection and a recovery workflow also remain unimplemented. These are acceptance gaps, so no completion commit was created.

## 2. Repository baseline

- Branch and tracking: `main...origin/main`.
- HEAD: `36282e598632f16d1d7e5d51dbd8136a9396796b`, `fix(todo): strengthen task reminders and priority notifications`.
- The supplied Phase 1 report is present as `SQLITE_PHASE1_ARCHITECTURE_AUDIT_REPORT.md` and matches the baseline SHA.
- At task start, the working tree had six unrelated modified reminder/task files. They remain untouched and are excluded from this work.
- FVM reports Flutter 3.41.1 stable and Dart 3.11.0. The package SDK lower bound changed from `>=2.12.0` to `>=2.16.0` because the initialization retry path uses `Error.throwWithStackTrace`.
- Production/development app IDs were rechecked: Android `com.mayudevid.bloom` and suffix `.dev`; iOS bundle IDs `com.mayudevid.bloom` and `com.mayudevid.bloom.dev`.

## 3. Phase 1 audit reconciliation

The audit's storage inventory and proposed seven-table scope match the current source. The five legacy keys are read from `SharedPreferencesLegacyDataReader`. Pomodoro runtime, user statistics, notification metadata, and all other preference keys remain outside the migrator. The current direct SharedPreferences readers in notification and backup services are intentionally unchanged because production CRUD cutover is Phase 3.

The local graph is not available through the tools exposed in this session. `AGENTS.md` therefore could not be followed for its graph-first query; source searches, the audit, model serializers, repositories, startup wiring, and tests were used directly.

## 4. Implemented architecture

- `lib/core/database/app_database.dart`: `AppDatabase` owns the lazy shared connection, platform database path, injected `DatabaseFactory`/path/opener, FK setup, schema version, transactions, close, and test deletion. Failed opens clear the cached future so the caller can retry.
- `lib/core/database/database_schema.dart`: v1 DDL and indexes.
- `lib/core/database/feature_daos.dart`: `TasksDao`, `TaskHistoryDao`, `HabitsDao`, `HabitOccurrencesDao`, `PomodoroProfilesDao`, `PomodoroRecentDao`, and `AccountDataTransactions`.
- `lib/core/database/model_mappers.dart`: existing model to SQLite row and back mappings.
- `lib/core/database/migration/`: explicit legacy reader, owner decision contract, migrator, structured result, and metadata DAO.
- There is no Firebase dependency in database construction or DAO access.

## 5. Dependency changes

Direct dependencies: `sqflite: ^2.4.2+1` and `path: ^1.9.1`. Host integration tests use dev dependency `sqflite_common_ffi: ^2.4.0` (locked as `2.4.0+3`). Existing locked sqflite `2.4.2+1` and path `1.9.1` were promoted to direct dependencies; no broad package upgrade was requested. `fvm flutter pub get` completed successfully.

## 6. Final database schema

Schema version 1 creates all seven required tables. Every feature row carries a non-null `user_id TEXT`, with composite account/entity primary keys except the one-row-per-account `pomodoro_recent` table. Dates have epoch-millisecond and ISO text forms where needed to preserve serialized DateTime semantics.

## 7. SQL definitions

The authoritative DDL is `DatabaseSchema.statements` in `lib/core/database/database_schema.dart`. In summary:

```sql
tasks(user_id, task_id, title, description, date_time_ms, date_time_iso,
      tags, is_repeat, is_time, is_checked,
      PRIMARY KEY(user_id, task_id));
task_history(same task snapshot columns,
             PRIMARY KEY(user_id, task_id));
habits(user_id, habit_id, icon_img, title, goals, time_of_day_local,
       legacy_time_of_day_iso, duration_occurrences, day_list_json,
       checked_days_json, open_days_json, missed, streak, streak_left,
       schedule_version, legacy_missed, occurrences_order_json,
       PRIMARY KEY(user_id, habit_id));
habit_occurrences(user_id, occurrence_id, habit_id, day_number,
                  scheduled_at_ms, scheduled_at_iso, time_zone_name,
                  completed_at_ms, completed_at_iso, legacy_checked,
                  legacy_open, payload_json,
                  PRIMARY KEY(user_id, occurrence_id),
                  UNIQUE(user_id, habit_id, day_number),
                  FOREIGN KEY(user_id, habit_id)
                    REFERENCES habits(user_id, habit_id) ON DELETE CASCADE);
pomodoro_profiles(user_id, pomodoro_id, title, session_count,
                  duration_minutes, PRIMARY KEY(user_id, pomodoro_id));
pomodoro_recent(user_id PRIMARY KEY, pomodoro_id, title, session_count,
                 duration_minutes);
migration_metadata(metadata_key PRIMARY KEY, metadata_value, updated_at_ms);
```

Boolean columns use `CHECK (... IN (0,1))`. Account-scoped reminder, history date, occurrence schedule, and occurrence progress indexes are created. Profile table constraints do not reject historical Pomodoro values at DDL level; DAO writes use `PomodoroModel.validate()`, while migration blocks invalid profiles for recovery.

## 8. Keys, foreign keys, constraints, and indexes

The schema enforces account-aware entity keys, nonempty account IDs, boolean values, habit occurrence identity and account-local day uniqueness. `PRAGMA foreign_keys = ON` is executed in `onConfigure`. There is no direct task/history cross-table key because SQLite cannot express the invariant across those tables; task and history mutators check both tables inside transaction boundaries. Habit occurrence cascade deletion is enforced by SQLite.

## 9. Account isolation architecture

Every feature DAO method requires a UID string and uses parameterized account filters. `validateAccountId` rejects empty and whitespace-only IDs while leaving all other UID bytes/case untouched. There is no dynamic Firebase lookup or global current account in database code. Different accounts may store the same entity ID. This is application-level isolation, not file encryption.

## 10. DAO implementations

DAOs provide account-scoped reads, inserts/upserts, updates, deletes, deterministic reads, and clear/replacement operations as appropriate. Pomodoro profiles and recent snapshots are independent. Habit writes persist the parent and occurrence rows transactionally. Bulk backup replacement and schema operations accept the shared transaction executor. DAO coverage is useful but does not yet constitute the exhaustive per-method CRUD/account matrix in the task specification.

## 11. Model mapping strategy

`TaskModel` maps its DateTime to epoch milliseconds plus original ISO text and keeps arbitrary tag strings. `HabitModel` stores local `HH:mm`, original `timeOfDay` ISO, all aggregate counters and legacy arrays, weekday JSON, schedule version, occurrence order, and occurrence payload JSON. Normalized occurrence columns include scheduled/completion instants and IANA zone. The payload column is an intentional addition to preserve occurrence JSON extension fields and legacy records without timestamps. `PomodoroModel` keeps existing IDs and JSON field names (`pomodoroId`, `title`, `session`, `durationMinutes`).

Legacy habit migration uses a strict raw validator and constructs the model without the existing backwards-compatible decoder that filters malformed/unscheduled occurrence entries. Valid legacy occurrence maps without a schedule timestamp remain represented with nullable schedule columns; no timestamp is fabricated.

## 12. Transaction infrastructure

`AppDatabase.transaction` owns SQLite transaction execution. `TasksDao` and `TaskHistoryDao` enforce cross-table task identity under transaction; `TaskHistoryDao.moveToHistory` inserts the snapshot and deletes the active task atomically. `HabitsDao.put`, replacement, and future-occurrence replacement preserve completed and elapsed rows. Pomodoro replacement and combined profile/recent clear are transactional. `AccountDataTransactions.readBackupSnapshot` reads tasks, habits/occurrences, and profiles in one transaction; `replaceBackup` atomically replaces exactly those three collections, excluding task history, recent Pomodoro, and runtime.

An injected `beforeCommit` hook allows rollback tests. It is a testable failure boundary, not production notification or platform work. No Firebase call or notification API is called inside these transactions.

## 13. Legacy migration implementation

`LegacyDataMigrator.migrate` explicitly reads the five supported feature keys, fingerprints an immutable snapshot, resolves ownership, validates data, checks existing SQLite rows, imports through one database transaction, and commits owner/fingerprint/version/count/state metadata atomically. It rereads and compares the SharedPreferences snapshot after validation; a changed fingerprint returns retryable failure. Source keys are never removed or rewritten. No call site invokes this from normal startup.

Supported keys: `__todos_collection_key__`, `__todos_history_collection_key__`, `__habits_collection_key__`, `__pomodoros_collection_key__`, and `__pomodoroRl_collection_key__`.

## 14. Legacy ownership resolution contract

`LegacyOwnershipResolver` returns a typed status and optional owner UID. The provided `ExplicitLegacyOwnershipResolver` requires the caller to pass `explicitlyAuthorizedUid`; absent/blank UID returns unresolved, and configured conflicting evidence is distinguishable. It does not inspect the signed-in user or infer ownership from email, profile, or backup state. Phase 2 includes no confirmation UI.

## 15. Global legacy ownership enforcement

Migration state and owner are stored under installation-wide keys in `migration_metadata`, not per account. The importer refuses a different owner after completion. Empty/missing collections return `noLegacyData` without assigning an owner. The same dataset cannot be imported twice by sequential invocations after the global completion marker commits.

## 16. Migration metadata design

Metadata records the state, owner UID, fingerprint, migration version, imported collection counts, and one bounded sanitized diagnostic slot. A partial or unknown state/owner combination blocks as corruption. Diagnostic writes happen separately from the import transaction so rollback does not erase the retry/corruption diagnostic. Raw content is never written to diagnostics or logs; original SharedPreferences values remain the recovery source.

## 17. Malformed data and recovery handling

JSON parse errors, invalid collection shapes, invalid model fields, bad habit arrays/times, duplicate entity IDs, active/history ID conflicts, invalid Pomodoro profiles, and occurrence conflicts block import. Results identify a sanitized collection/index when available. The source remains intact. SQLite initialization failures propagate and are retryable; the implementation does not delete/recreate the database.

**Not implemented:** explicit `PRAGMA integrity_check`/`quick_check`, a persisted SQLite corruption diagnostic/recovery workflow, durable quarantine storage, and a user-facing recovery path. These remain blockers to the requested production-ready corruption recovery requirement.

## 18. Migration idempotency

Repeated completed migration reports already complete and never reimports, so deleting a migrated SQLite row does not resurrect it. Preexisting feature rows for the target account block before import. A failed import rolls back feature rows and success markers, then records a separate sanitized retry diagnostic. The stored source is retained for retry.

## 19. Concurrency protection

The single `AppDatabase` instance shares one opening future; concurrent initialization uses the same connection. SQLite transactions serialize cross-table identity checks, ownership claims, migration, and restore. A host test covers concurrent conflicting task inserts. Multiple independent `AppDatabase` instances/processes racing ownership claims, concurrent migrator calls by different UIDs, and cross-isolate lifecycle behavior are not yet covered by tests.

## 20. Firebase serialization compatibility

Existing model serializers retain current JSON names and are used to validate task, history, habit, profile, and recent round trips. Existing backup code confirms `backupData/{uid}` fields `todosData`, `habitsData`, `pomodorosData`, and `updatedAt`; production backup/restore code was not edited. There is no live Firestore access or end-to-end cloud proof. Task history, recent Pomodoro, and active runtime remain excluded.

## 21. Notification compatibility boundaries

Notification code and scheduling metadata remain unchanged. The database migration service makes no notification calls. Current notification readers still use preference collections, so Phase 3 must replace them, reconcile schedules after commit, isolate metadata per account, cancel/reconcile previous-account notifications, reject stale taps and asynchronous scheduling, and prevent cross-account notification ID collisions.

## 22. Pomodoro runtime compatibility

`SharedPreferencesPomodoroRuntimeStore`, `TimerBloc`, Android native service/receiver code, completion/idempotency guards, and `__userdata_key__` were not changed. A test confirms the runtime and stats keys remain unchanged by feature migration. The native timer concurrency and ownership risks identified by Phase 1 remain unresolved.

## 23. Production and development isolation

Both flavors use logical filename `bloom.db` under their platform-specific app database directory; no external/shared path is used. Production and dev IDs remain `com.mayudevid.bloom` and `com.mayudevid.bloom.dev`. Both Firebase option files still reference project `bloom-f3b03`; app IDs isolate local sandboxes but do not isolate Firebase datasets. Firebase configuration was not changed.

## 24. Test implementation and coverage

`test/core/database/sqlite_foundation_test.dart` uses `sqflite_common_ffi` with temporary database files. It covers v1 schema/FKs, concurrent initialization, failed-open retry, task account isolation and same-ID use, concurrent task conflict, task move rollback/conflict, habit fields and cascade/cross-account FK, Pomodoro isolation/recent/clear, restore rollback and account isolation, ownership requirement/global claim/repeated migration/no resurrection, failed migration retry, empty/corrupt data, five-key import, model JSON round trips, source key preservation, runtime/statistics key preservation, and reopen persistence.

This test suite does **not** cover every requested DAO operation or every enumerated migration matrix case. Specifically absent are comprehensive duplicate policy tests, all DAO CRUD variants, injected failures at each transaction step, DST semantics through SQLite, concurrent migration claims, all malformed schema/metadata variants, source mutation races, and full concurrent restore/write combinations.

## 25. Actual validation results

- `fvm flutter pub get`: passed; locked compatible packages, no broad upgrades.
- `fvm flutter test test/core/database/sqlite_foundation_test.dart`: 13 tests passed.
- `fvm flutter test`: 78 tests passed.
- `fvm flutter analyze`: passed, “No issues found”.
- `fvm dart analyze lib/core/database test/core/database`: passed, no issues.
- `fvm dart format --output=none --set-exit-if-changed lib/core/database test/core/database`: passed after formatting.
- `git diff --check`: passed.
- `cd android && ./gradlew :app:testProdDebugUnitTest`: passed.
- `cd android && ./gradlew :app:testDevDebugUnitTest`: passed.
- Native JVM tasks only show existing test targets and plugin compilation; they do not prove SQLite Android runtime behavior. No iOS build/device/simulator test was run.

Gradle emitted warnings for Gradle 8.12 deprecation, NDK 27 versus plugin NDK 28.2.13676358, and Java 8 source/target deprecation. No Gradle/native configuration was changed to suppress these warnings.

## 26. Files created

- `lib/core/database/app_database.dart`
- `lib/core/database/database_exceptions.dart`
- `lib/core/database/database_schema.dart`
- `lib/core/database/feature_daos.dart`
- `lib/core/database/model_mappers.dart`
- `lib/core/database/migration/legacy_data_migrator.dart`
- `lib/core/database/migration/legacy_data_reader.dart`
- `lib/core/database/migration/legacy_ownership_resolver.dart`
- `lib/core/database/migration/migration_metadata_dao.dart`
- `lib/core/database/migration/migration_result.dart`
- `test/core/database/sqlite_foundation_test.dart`
- `SQLITE_PHASE2_FOUNDATION_MIGRATION_REPORT.md`

## 27. Files modified

- `pubspec.yaml`: added direct `sqflite`, direct `path`, dev `sqflite_common_ffi`, and raised Dart lower bound to 2.16 for stack-preserving failed-open retry.
- `pubspec.lock`: lockfile updated through `fvm flutter pub get`; no manual lock edits.

The six preexisting reminder/task worktree files remain outside this list and are not part of the Phase 2 implementation.

## 28. Differences from the Phase 1 schema proposal

- All feature primary keys now include `user_id`; recent Pomodoro uses `user_id` as its singleton key.
- Tasks/history store both epoch milliseconds and original ISO DateTime text.
- Habits retain original time ISO, weekday/legacy arrays, aggregate counters, and occurrence ordering.
- Occurrences add `payload_json` to retain legacy/unknown JSON fields and represent timestamp-less rows without fabricated dates.
- Migration metadata is key/value based and installation-global, with bounded status/diagnostic entries.
- Occurrence FK and uniqueness constraints are composite account-scoped keys.

The extra occurrence payload is justified by lossless source preservation; no extra table was introduced.

## 29. Resolved and unresolved Phase 1 risks

Foundation now supplies transactional task move and local backup replacement, account-aware normalized habit occurrences, legacy ownership metadata, and tested DAO isolation. The Phase 1 risks around direct notification preference readers, production cutover coordination, choosing ownership in the UI, notification account reconciliation, and native Pomodoro ownership remain unresolved by design. Database corruption detection/recovery and exhaustive failure/concurrency tests are also open.

## 30. Phase 3 cutover prerequisites

Before invoking the migrator in production, Phase 3 must stop legacy feature writes and direct SharedPreferences readers, capture/validate the final source snapshot, resolve owner explicitly, run migration, activate SQLite repositories, switch notification and backup readers, and keep legacy values read-only for recovery. It must reconcile account notifications only after committed data changes. Do not execute the migrator while the existing SharedPreferences writers remain authoritative.

## 31. Remaining technical limitations

- No production repository/API/BLoC wiring or startup invocation exists.
- SQLite native plugin behavior is not proven by the host FFI suite or Android JVM tests; iOS/native plugin build was not run.
- No user-facing owner resolution or corruption recovery flow exists.
- SQLite corruption integrity checks/quarantine are not implemented.
- Migration and ownership concurrency coverage is incomplete.
- External access to the app's SQLite file is not protected by this account partitioning.
- The fingerprint is a stable change detector, not a cryptographic integrity/authentication mechanism.

## 32. Final acceptance assessment

Database infrastructure, schema, account-scoped DAO foundation, core atomic operations, explicit ownership contract, and a safe opt-in migrator are implemented and host tested. Production behavior remains on the approved SharedPreferences path. The required exhaustive matrix and database corruption recovery criteria are incomplete; therefore Phase 2 cannot be marked complete and Phase 3 is not ready to start.

## 33. Commit information

No commit was created. The task requires withholding a completion commit when acceptance criteria are not satisfied. No push was performed. The worktree includes this implementation plus the preexisting unrelated reminder changes listed in Section 2.
