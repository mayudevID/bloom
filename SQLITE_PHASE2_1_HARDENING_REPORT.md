# SQLite Phase 2.1 Hardening Report

**Assessment:** PHASE 2.1 INCOMPLETE — NOT READY FOR PHASE 3
**Date:** 2026-11-30
**Baseline commit:** `36282e598632f16d1d7e5d51dbd8136a9396796b`
**Branch:** `main`

This report supplements the historical Phase 2 report. It does not rewrite the previous incomplete assessment. It records the hardening completed in this pass, the checks run against the current worktree, and the acceptance items that remain open. Because mandatory acceptance work remains incomplete, no commit was created.

## 1. Executive summary

The existing seven-table SQLite foundation was retained. This pass added explicit integrity verification, content-free failure classification, serialized close/reopen lifecycle behavior, strict migration completion metadata validation, and independent-connection migration race coverage. Busy database outcomes now retry the ownership state check a bounded number of times and do not attempt a diagnostic write through a database lock.

The host-side SQLite tests pass (21 tests). The complete Flutter suite passes (85 tests), and both Android flavor JVM test tasks pass. Focused Dart analysis and full Flutter analysis are clean after correcting a test lint. The full acceptance scope remains incomplete: exhaustive DAO/account matrices, habit occurrence source-of-truth corrections, DST round trips, comprehensive transaction fault injection, source mutation races, concurrent restore/write coverage, and other metadata/legacy validation cases have not been completed. Therefore this report supersedes the earlier status only for the verified additions; it does not accept Phase 2 or authorize Phase 3.

## 2. Repository baseline

| Item | Observed |
|---|---|
| Branch | `main...origin/main` |
| HEAD | `36282e598632f16d1d7e5d51dbd8136a9396796b` |
| HEAD message | `fix(todo): strengthen task reminders and priority notifications` |
| FVM Flutter | 3.41.1 stable |
| Dart | 3.11.0 |
| Graph tools | Not available in this session; source was inspected directly |
| Previous reports | Both present untracked at the start of this pass and preserved |

Before this work, the worktree had six modified reminder/task source and test files, plus modified `pubspec.yaml` and `pubspec.lock`; the SQLite reports, implementation, and tests were untracked. The six reminder/task files were preserved. The manifest/lock changes belong to the existing Phase 2 SQLite foundation and were retained. `fvm flutter pub get` completed without broad package upgrades.

## 3. Previous Phase 2 implementation status

The existing implementation described in `SQLITE_PHASE2_FOUNDATION_MIGRATION_REPORT.md` was reused. The seven-table schema, DAOs, row mappers, transactions, legacy reader, ownership resolver, migrator, and 13 original FFI tests were not rebuilt. The old report remains unchanged and continues to document the original test and implementation limitations.

The historical database test suite passed 13 tests before edits in this pass. It now contains 16 foundation tests plus 5 integrity tests (21 total), including new lifecycle, metadata, independent connection, and integrity scenarios.

## 4. Working tree preservation strategy

No destructive Git operation, stash, restore, reset, or cleanup was used. No reminder/task file was edited by this pass. The original Phase 1 and Phase 2 reports remain unchanged. No files were staged, and no commit or push was performed because essential acceptance criteria remain open.

The initial `git status` listed these pre-existing unrelated edits, which remain in the worktree:

- `lib/core/utils/notifications.dart`
- `lib/features/todolist/domain/todo_reminder_service.dart`
- `lib/features/todolist/presentation/bloc/add_todo/add_todo_cubit.dart`
- `lib/features/todolist/presentation/bloc/edit_todo/edit_todo_cubit.dart`
- `test/features/todolist/todo_reminder_planner_test.dart`
- `test/features/todolist/todos_repository_reminders_test.dart`

## 5. Outstanding acceptance requirements

The outstanding requirements are summarized in the traceability matrix below. The largest remaining work is not documentation: DAO behaviors need systematic per-operation/account tests; habit writes need a defined authority rule that preserves normalized occurrence progress; transaction fault injection needs intermediate failure points and persistent-state checks; and legacy validation/mutation/concurrency coverage must be broadened.

## 6. Database lifecycle hardening

`AppDatabase` retains one shared opening future per wrapper and now also shares a closing future. Calls requesting a database while close is in progress wait for close to finish; close waits for an in-progress open; and the wrapper clears its cached connection after close so a later access opens again. The database factory remains injectable, the path remains injectable, and `singleInstance` can be disabled for tests that need independent FFI connections.

The supported ownership model is one wrapper owning its opened connection. Multiple wrappers can open the same path; instance-local state does not coordinate them, so correctness-critical shared state continues to rely on SQLite transactions. Callers must quiesce active DAO operations before closing a wrapper. Close-during-an-active-operation is not yet proven by a lease-based operation API or a test.

## 7. SQLite integrity verification

Added `DatabaseIntegrityVerifier` with quick and full levels. Both levels check:

- `PRAGMA user_version` against schema version 1.
- `PRAGMA foreign_keys` is enabled on the checked connection.
- `PRAGMA foreign_key_check` returns no rows.
- `PRAGMA quick_check` or `PRAGMA integrity_check` returns exactly `ok`.
- The seven required tables and required columns exist.

Quick verification is the lighter explicit initialization/migration check. Full verification is an explicit diagnostic operation and should not run on every CRUD request. Neither check proves application invariants such as migration ownership or habit aggregate correctness; those require separate validation. The verifier is not called from normal startup.

## 8. Corruption detection and classification

`classifyDatabaseFailure` classifies sqflite result codes for corruption, invalid format, busy/locked, I/O/full, schema mismatch, foreign-key, and ordinary constraint failures. Unknown non-database opening failures are not mislabeled as corruption. `DatabaseIntegrityResult` carries a sanitized `DatabaseFailure` kind and recovery action rather than exposing the underlying exception or SQL arguments.

An invalid-format FFI file was reported as an incomplete check and left byte-for-byte unchanged. The sqflite FFI implementation itself emitted a test diagnostic containing the temporary test path and SQLite error; no user data was present. On a database that cannot be opened, the structured error is returned to the caller; persistence inside that unavailable database is not claimed.

## 9. Non-destructive recovery contract

No auto-delete, recreate, reset, quarantine copy, or data restore was added. The source DB file and legacy SharedPreferences values remain the recovery sources. `DatabaseFailure` exposes a failure category and recovery action suitable for a later recovery UI. Integrity results distinguish healthy, failed, and incomplete checks. Migration statuses already distinguish ownership required, corruption, existing records, retryable failure, completion, and other-account ownership.

Irrecoverable corruption currently blocks the caller and preserves the source; automated repair and user-facing recovery are not implemented. Diagnostics are content-free. A failed diagnostic write is not reported as durable.

## 10. Migration metadata validation

`MigrationMetadataDao.hasValidCompletion` now verifies the installation-wide completion state before import and again inside the ownership transaction. A completed state requires a nonblank owner, supported version, formatted fingerprint, and a valid nonnegative count object with the known collection keys. Partial, unknown, or malformed metadata blocks migration and records a bounded sanitized diagnostic when the database accepts the write.

Testing found that the existing FNV fingerprint can render as a negative hexadecimal string because Dart integers are signed. Validation accepts that existing representation and rejects other malformed values. A test removes the completion counts after a successful import and verifies that the importer blocks both the original and another UID without reimporting or reassigning ownership.

Still open: metadata validation does not yet check every requested combination or imported counts against historical completion semantics, and there is no comprehensive table-driven corruption matrix for unknown states, versions, owner formats, counts, extra rows, and diagnostics.

## 11. Concurrent legacy ownership enforcement

The ownership claim and imported feature rows remain inside one SQLite transaction. The test suite now opens two genuinely distinct FFI connections (`singleInstance: false`) to the same temporary file and concurrently requests migration for two different UIDs. The test verifies distinct connection objects, one completed migration, one explicit other-account claim result, and a single total imported task.

When SQLite returns busy, the migrator retries the state check up to three times with bounded backoff. After exhaustion it returns `failedRetryable` without trying to persist a diagnostic through the locked database. This test covers two wrappers/connections in one host process; it does not prove cross-process or cross-isolate scheduling behavior, and the same-UID concurrent case is not separately tested.

## 12. Legacy source mutation protection

The existing migrator takes a map snapshot and fingerprints it, validates that snapshot, rereads the source, and rejects a changed fingerprint before entering its SQLite transaction. Existing source keys remain untouched. This is change detection, not a transaction across SharedPreferences and SQLite.

The enumerated mutation windows (before validation, between snapshot and migration, after ownership resolution, add/remove during preparation, changed retry, post-completion changes, and concurrent readers with differing snapshots) are not all tested. A source can still change after the final reread while the SQLite transaction is committing. Phase 3 must stop legacy feature writes before capturing the final snapshot; no atomicity across the two stores is claimed.

## 13. Duplicate and malformed legacy data policy

Existing migration validation is fail-closed for malformed JSON/shapes, duplicate top-level IDs, task/history identity conflicts, invalid Pomodoro models, and invalid habit progress/occurrence relationships where explicitly validated. Raw habit validation is performed before the permissive domain decoder. The original source remains intact; no quarantine copy or raw user content is logged.

The full requested malformed-value and unknown historical schema matrix is not complete. Existing task/Pomodoro model deserializers may coerce or default fields before validation, duplicate occurrence tests are incomplete, and not all malformed records have asserted collection/index diagnostics. Durable quarantine remains intentionally absent because the source values remain available.

## 14. Account isolation and DAO acceptance

The existing APIs require an explicit UID, reject blank IDs, parameterize account filters, use account-scoped compound keys, and bind occurrence foreign keys to the account. Existing tests cover task account behavior, same IDs under two accounts, task-history movement, habit cascade/cross-account FK, profile/recent separation, and account-scoped restore.

This does not complete the specified isolation matrix across every method in every DAO. In particular, cross-account update/delete/clear/replacement, explicit original-account context across queued async work, and all supported CRUD/upsert/bulk methods need direct coverage. No artificial DAO methods were added.

## 15. Task/history transaction integrity

Existing `moveToHistory` inserts a historical snapshot and removes the active task in one transaction, refuses identity conflicts, and returns safely for a repeated move after the task is already in history. The existing injected failure point after history insertion and before active deletion is tested for rollback. Cross-account identical IDs are supported.

Required failure injection before insertion, after deletion, and immediately before commit, plus concurrent move/create and reopened-database verification for every boundary, remain open. Consequently the full atomic-move requirement is not marked PASS.

## 16. Habit data source of truth and consistency

The database continues to store legacy compatibility arrays/counters and occurrence rows. Existing row reconstruction orders occurrence payloads according to the compatibility order field. However, `HabitsDao.put` currently replaces a habit’s occurrence set, and normalized relational columns are not consistently overlaid as authoritative values during reconstruction. This can overwrite newer occurrence progress with a stale model and needs a focused correction before acceptance.

No authoritative field policy was established for every requested item (configuration, scheduled instant/time zone, completion, timestamp-less progress, counters, missed/streak/remaining values, order, JSON reconstruction). No business scheduling migration was run. Habit source-of-truth acceptance remains open.

## 17. DateTime, timezone, and DST compatibility

Existing mappings retain task epoch milliseconds plus ISO text and preserve habit local wall-clock text, scheduled/completed instants, timezone names, timestamp-less legacy payloads, and Pomodoro JSON field names. Existing tests cover selected UTC/local-like model round trips and legacy timezone fields.

The requested matrix for UTC/local epochs, reminder equivalence, boolean/order preservation, legacy schedule variants, additional occurrence payload fields, Pomodoro snapshots and Firebase compatibility has not been completed. No DST gap/overlap SQLite reopen test was added; DST acceptance is not proven.

## 18. Transaction rollback and failure injection

The original suite verifies rollback for task-to-history movement, legacy migration before completion metadata, and backup replacement before commit. The new lifecycle and ownership tests verify persistence through reopened/independent connections.

The full intermediate failure matrix for habit creation/configuration/future replacement, profile replacement, combined recent clearing, task move boundaries, and backup replacement after partial per-collection replacement remains open. Existing hooks are narrow callbacks on selected operations; they are not a general production failure-control surface.

## 19. Concurrent restore/write behavior

SQLite transactions currently serialize transactional restore calls against other transactional writes through the database engine. Existing tests verify account-scoped atomic restore and rollback, but do not exercise the required concurrent same-account/different-account task, habit, Pomodoro, clear, snapshot-read, competing restore, and queued-write combinations. Valid transaction-order outcomes, absence of hybrid snapshots, and deadlock freedom have not been established with the required test coverage.

## 20. Schema and constraints

The existing schema contains the seven approved tables, account-aware keys/indexes, composite occurrence foreign keys with cascade, a singleton recent row per UID, and boolean checks where applicable. The integrity verifier now checks schema version and required table/column presence.

This pass did not assert every DDL property (primary keys, index definitions, all NOT NULL/check constraints) in tests. Pomodoro bounds remain validated in DAOs/migration rather than in SQLite DDL; direct raw inserts can bypass those bounds. No schema-version change was made. Whether schema v1 has shipped was not independently established, so no DDL compatibility change was introduced.

## 21. Migration idempotency and reopening

Existing tests verify successful repeat calls, deletion after migration does not resurrect rows, failed transaction rollback/retry, legacy source preservation, and database reopening. New metadata validation prevents a partial completion marker from being treated as a clean retry.

The full sequence matrix—successful migration then each update/delete/occurrence/profile/account-switch/source-change operation, incomplete metadata variants, and unexpected existing rows across all tables—remains incomplete.

## 22. Runtime and notification compatibility

Database migration code does not reference or write the timer runtime, profile/statistics, notification metadata, or settings backup timestamp keys. The original foundation test checks runtime/statistics key preservation. Repository searches found the expected keys in their existing SharedPreferences owners. No notification, Pomodoro runtime, or native files were modified.

The complete requested key-by-key matrix for initialization, integrity checks, migration failure/retry, and all feature operations is not independently covered. Native Pomodoro ownership/concurrency risks remain outside Phase 2.1.

## 23. Production cutover protection

`lib/main.dart` contains no `AppDatabase`, `LegacyDataMigrator`, or integrity verifier reference. Production CRUD remains SharedPreferences-backed. No migration invocation, SQLite repository injection, or dual write was introduced. Existing notification readers and backup integration were not modified by the SQLite work.

## 24. Test suite changes

Added `test/core/database/database_integrity_test.dart` with five host-side SQLite cases for quick/full checks, incompatible schema, foreign-key violations, invalid database format preservation, and ordinary constraint classification. Extended `sqlite_foundation_test.dart` with lifecycle close/reopen, incomplete completion metadata, and independent-connection ownership contention cases.

These are real SQLite tests through `sqflite_common_ffi`; they do not establish Android/iOS sqflite runtime behavior.

## 25. Actual validation results

| Command | Result |
|---|---|
| `fvm flutter pub get` | PASS, exit 0; dependency graph resolved, no broad upgrades |
| `fvm dart format --output=none --set-exit-if-changed lib/core/database test/core/database` | PASS, exit 0 |
| `fvm dart analyze lib/core/database test/core/database` | PASS, no issues found |
| `fvm flutter analyze` | PASS, no issues found |
| `fvm flutter test test/core/database` | PASS, 21 tests |
| `fvm flutter test` | PASS, 85 tests |
| `cd android && ./gradlew :app:testProdDebugUnitTest` | PASS, `BUILD SUCCESSFUL` |
| `cd android && ./gradlew :app:testDevDebugUnitTest` | PASS, `BUILD SUCCESSFUL` |
| `git diff --check` | PASS on latest source changes |

The Android tasks emitted existing Gradle deprecation and NDK-version mismatch warnings. Android JVM tests do not validate native sqflite execution. No iOS build, device, simulator, or live Firebase validation was run.

## 26. Acceptance traceability matrix

`PASS` is limited to the explicit evidence and executed tests shown. Broader requirements remain `NOT EXECUTED` where implementation exists but the requested coverage is missing, and `NOT IMPLEMENTED` where a required invariant or correction is absent.

| Requirement ID | Requirement | Implementation Evidence | Test Evidence | Execution Result | Status |
|---|---|---|---|---|---|
| DB-01 | Quick/full SQLite structural integrity | `database_integrity.dart`, `PRAGMA quick_check` / `integrity_check` | Quick and full healthy schema test | FFI PASS | PASS |
| DB-02 | Foreign-key enforcement and violation check | Verifier checks `foreign_keys` and `foreign_key_check` | Disabled FK insert then check | FFI PASS | PASS |
| DB-03 | Schema version and required tables/columns | `DatabaseSchema.requiredColumns`, `user_version` | Incompatible schema test | FFI PASS | PASS |
| DB-04 | Corruption / invalid format distinguished from ordinary constraints and busy | `classifyDatabaseFailure` result codes | Invalid format and ordinary constraint tests | FFI PASS | PASS |
| DB-05 | Preserve corrupt DB and return recovery information | No delete/recreate; content-free `DatabaseFailure` | Invalid-format bytes remain unchanged | FFI PASS | PASS |
| DB-06 | Complete lifecycle behavior including in-flight operations | Shared opening/closing futures | Close during open and reopen tested; close during active DAO operation absent | Partial | NOT EXECUTED |
| MIG-01 | Validate completion metadata combinations and values | `hasValidCompletion` checks core completion data | Missing completion counts block both UIDs | FFI PASS | NOT EXECUTED |
| MIG-02 | Concurrent ownership across independent connections | Transactional claim; bounded busy retry | Two separate FFI DB connections, two UIDs | FFI PASS, one race execution | NOT EXECUTED |
| MIG-03 | Same-UID concurrent requests and rollback then retry | Transactional ownership/import | Existing rollback retry; same-UID race not tested | Partial | NOT EXECUTED |
| MIG-04 | Legacy source mutation windows and retry behavior | Snapshot fingerprint and final reread | Existing static source-preservation cases only | Partial | NOT EXECUTED |
| MIG-05 | Fail-closed duplicate/malformed record policy across all listed types | Existing strict migration checks | Partial cases in original 16 tests | Partial | NOT EXECUTED |
| DAO-01 | Full CRUD/upsert/bulk/clear/order/propagation per DAO | Existing account-scoped DAOs | No exhaustive operation matrix | Partial | NOT EXECUTED |
| ISO-01 | Cross-account read/update/delete/clear/replace for every DAO | UID predicates and composite IDs | Task/habit/Pomodoro/restore subsets only | Partial | NOT EXECUTED |
| ISO-02 | Cross-account occurrence FK and same IDs | Composite FK and account keys | Existing test covers cross-account orphan rejection and same IDs in selected tables | FFI PASS subset | NOT EXECUTED |
| TASK-01 | Atomic task/history move and identity conflict | One transaction for insert/delete | Existing rollback at one boundary and conflict cases | FFI PASS subset | NOT EXECUTED |
| TASK-02 | All task move injection points, concurrency, reopen | Existing single hook | Remaining boundaries not covered | Not run | NOT EXECUTED |
| HAB-01 | Relational occurrence authority and stale model protection | Current mapper uses payload reconstruction; `put` replaces rows | No preservation tests for newer progress | Known gap | NOT IMPLEMENTED |
| HAB-02 | Preserve elapsed/completed rows and future-only replacement | Existing future replacement filter | Comprehensive preservation/failure tests absent | Partial | NOT EXECUTED |
| TIME-01 | DateTime/serialization contract matrix | Existing mappers | Partial legacy roundtrip tests | Partial | NOT EXECUTED |
| TIME-02 | IANA timezone DST gap/overlap through SQLite reopen | No new DST verifier/test | Not run | Not run | NOT EXECUTED |
| TX-01 | Migration and restore rollback | Existing transactions | Existing failure tests | FFI PASS selected points | NOT EXECUTED |
| TX-02 | Every specified intermediate transaction fault point | Selected callbacks only | Required boundary matrix absent | Not run | NOT EXECUTED |
| RST-01 | Concurrent restore/write/snapshot serializability | SQLite transactions | Concurrent combinations not exercised | Not run | NOT EXECUTED |
| IDEM-01 | Reopen, no resurrection, failed retry, ownership persistence | Existing metadata/DAO behavior | Existing plus metadata corruption/reopen tests | FFI PASS subset | NOT EXECUTED |
| COMP-01 | Runtime/stats/notification key compatibility | No startup or key writes in migrator | Existing runtime/stat key preservation; not every key/op pair | Partial | NOT EXECUTED |
| CUT-01 | Production CRUD stays SharedPreferences; no migration/dual-write | `main.dart` has no database/migrator references | Source search performed | PASS | PASS |
| DOC-01 | Full acceptance report and prior report preservation | This report plus untouched Phase 2 report | File/source review | Implemented; report reflects open gaps | PASS |

## 27. Files created

- `lib/core/database/database_integrity.dart`
- `test/core/database/database_integrity_test.dart`
- `SQLITE_PHASE2_1_HARDENING_REPORT.md`

The original SQLite foundation files and reports were already untracked at the initial baseline and remain so; they were not newly created in this pass.

## 28. Files modified

- `lib/core/database/app_database.dart`
- `lib/core/database/database_exceptions.dart`
- `lib/core/database/database_schema.dart`
- `lib/core/database/migration/legacy_data_migrator.dart`
- `lib/core/database/migration/migration_metadata_dao.dart`
- `test/core/database/sqlite_foundation_test.dart`

No unrelated reminder/task source files were modified by this pass.

## 29. Dependencies changed

No dependency was added or upgraded in this hardening pass. Existing Phase 2 changes declare direct `sqflite` and `path`, plus development `sqflite_common_ffi`; `fvm flutter pub get` retained compatible locked versions.

## 30. Resolved Phase 2 limitations

- Added quick/full SQLite integrity operations and schema/FK checks.
- Added structured failure category and recovery action without raw error persistence.
- Verified invalid database bytes are preserved.
- Prevented concurrent close/open from leaving a stale wrapper cache and verified reopen.
- Rejected incomplete migration completion metadata rather than treating it as an import opportunity.
- Verified one owner wins against a second independent FFI connection and fixed a busy-diagnostic lock failure.

## 31. Remaining limitations

- Full account isolation and DAO operation coverage is incomplete.
- Habit normalized/source-of-truth behavior can overwrite occurrence progress and needs correction.
- DST/timezone compatibility matrix is not tested.
- Legacy malformed/duplicate and source-mutation matrices are incomplete.
- Same-owner concurrency and complete metadata combinations need additional deterministic tests.
- Transaction intermediate failure injection and concurrent restore/write coverage are incomplete.
- Close-during-active-operation semantics are not protected by operation leases.
- SQLite Android/iOS plugin behavior is not proven by FFI or JVM tests.
- Diagnostic writes cannot be persisted when the DB is unavailable; only returned structured failure is available.
- Cross-process/isolate ownership behavior is not claimed.
- Native Pomodoro runtime ownership remains unchanged and outside scope.

## 32. Phase 3 readiness assessment

Production CRUD remains SharedPreferences-backed. SQLite repositories and production migration invocation remain inactive. No dual-write path was introduced. Phase 3 is **not ready** because several mandatory Phase 2.1 code-level requirements remain incomplete, especially habit source-of-truth safety, comprehensive DAO/account isolation, transaction rollback boundaries, and migration regression matrices.

## 33. Git commit information

No commit was created because this pass does not satisfy the mandatory acceptance criteria. The required commit message remains reserved for a later fully accepted completion:

```text
feat(storage): add account-scoped sqlite foundation and legacy migration
```

No push was performed. Existing reminder/task edits remain preserved in the worktree.
