# Bloom SQLite Phase 1 Architecture Audit

**Audit date:** 2026-11-30
**Repository:** `/Users/maul089/Work/personal_project/bloom`
**Audited commit:** `36282e598632f16d1d7e5d51dbd8136a9396796b` (`main`)
**Scope:** Read-only audit and proposed design. No SQLite migration or application code changes were made.

## 1. Executive summary

Bloom persists feature collections as whole JSON strings in SharedPreferences. The active task list, task history, habits (including occurrences/progress snapshots), Pomodoro profiles, and recent Pomodoro are separate keys. Repositories cache decoded lists in RxDart `BehaviorSubject`s. `main.dart` constructs the local APIs directly and injects repositories through `RepositoryProvider`s. These API/repository boundaries are suitable seams for switching CRUD persistence to SQLite while retaining most BLoC/Cubit and domain behavior.

The audit found **12 app-owned SharedPreferences keys**. Five are in the SQLite CRUD migration scope; one Pomodoro runtime key should remain SharedPreferences-owned in the initial migration because Android service/receivers and Flutter all read/write it; the other six serve user profile/credit data, backup timestamp, and notification scheduling metadata and remain outside this feature-data migration. Notification code also directly reads task and habit collection JSON, so repository replacement alone cannot complete cutover.

Critical design needs before release: task deletion/history insertion must become one database transaction; migration and SQLite repository activation must be one release cutover to avoid a stale initial snapshot; restore must be all-or-nothing locally and reconcile notifications after commit; habit occurrences need normalized rows while preserving legacy progress and wall-clock/time-zone semantics; and active Pomodoro runtime must not move to SQLite until native ownership and synchronization are redesigned.

The proposed initial database has the seven candidate tables (`tasks`, `task_history`, `habits`, `habit_occurrences`, `pomodoro_profiles`, `pomodoro_recent`, and `migration_metadata`). This is sufficient for the requested local CRUD scope. Notification scheduling state, local profile statistics, and timer runtime are deliberately not folded into this database in Phase 2/3.

**Readiness: READY FOR PHASE 2 WITH CONDITIONS.** Foundation work can proceed with the schema and migration design below. Before the Phase 3 production cutover, decide account ownership of local data and restore replace/merge policy; define how malformed legacy entries are exposed/recovered; and make cross-collection task move and restore transactions part of the repository contract. No migration has been implemented.

## 2. Repository baseline

| Item | Observed |
|---|---|
| Branch / tracking | `main...origin/main` |
| HEAD | `36282e598632f16d1d7e5d51dbd8136a9396796b` |
| Latest commit | `fix(todo): strengthen task reminders and priority notifications` |
| Initial worktree | Clean; no uncommitted changes or untracked files |
| Flutter / Dart | FVM Flutter 3.41.1 stable; Dart 3.11.0 |
| App SDK constraint | `sdk: ">=2.12.0"` in `pubspec.yaml`; effective toolchain is substantially newer |
| Android | `compileSdkVersion 36`, `targetSdkVersion 34`, Flutter-provided min SDK, app ID `com.mayudevid.bloom`, `dev` suffix `.dev` (`android/app/build.gradle:27-61`) |
| iOS | Deployment target 15.0 (`ios/Podfile:51`; project configurations also set 15.0); prod/dev bundle IDs verified below |
| Dependency baseline | `shared_preferences: ^2.5.4` in `pubspec.yaml`; lock resolves 2.5.6. `sqflite` is present transitively at 2.4.2+1, but is not a direct dependency in `pubspec.yaml`. `path` resolves transitively at 1.9.1. `sqflite_common_ffi` is absent. |
| Flavors | Android `prod` and `dev`; iOS shared `prod` and `dev` schemes and separate per-configuration Firebase plists; Dart config validates native app and Firebase identity (`lib/main.dart:44-67`, `lib/core/config/app_config.dart`) |
| Existing data architecture | Feature local storage APIs implement API contracts; domain repositories wrap them; `main.dart` constructs/injects them. RxDart subjects cache and publish whole collections. |
| Test inventory | 9 Dart unit/widget test files, one Flutter integration test, and one Android JVM test class. Existing tests focus on scheduling, migration-like habit normalization, reminders, runtime and flavor config; there are no SQLite repository/migrator tests. |

The repository reports a local graph with 1,530 nodes and 7,981 edges, updated at the audited commit, but the read-only graph status returned `build_incomplete: true`. Graph queries were therefore not used. Source and tests were inspected directly as required by the repository’s graph workflow (`AGENTS.md`); graph output was not used as implementation evidence.

## 3. Current storage architecture

`main()` initializes Firebase and flavor validation, obtains one `SharedPreferences` instance, constructs all local feature APIs and repositories, initializes notifications, then injects repositories (`lib/main.dart:40-120`, `lib/main.dart:180-243`). The APIs expose `Stream` getters and async mutation methods. The repositories for tasks, habits and Pomodoro mostly delegate; task domain repository additionally serializes changes and coordinates reminders (`lib/features/todolist/domain/todos_repository.dart:6-77`).

Each API decodes JSON at construction, maintains a `BehaviorSubject` cache, updates that cache after or before writing depending on the implementation, and serializes whole-list JSON back to the same preference key. There is no storage transaction spanning collections, backup operations, notification operations, or native code. APIs and domain repositories can remain as compatibility façades if their contracts preserve current stream and method semantics; implementations should delegate to DAOs. Add purpose-specific contracts for atomic multi-collection work (e.g. move-to-history and restore), rather than asking callers to compose multiple DAO calls.

Important implementation differences:

- Active tasks serialize writes using an API-local queue and a repository-local queue. Persistence failure is propagated and its subject emits only after storage succeeds (`local_storage_todos_api.dart:21-23,51-90`; `todos_repository.dart:18,72-76`).
- Task history has no mutation queue and emits its subject before awaiting SharedPreferences (`local_storage_history_todos_api.dart:21-29,49-81`).
- Habit API has a static queue shared across instances, but ignores `setString`’s boolean result and emits after the awaited call (`local_storage_habits_api.dart:21-37,59-100`).
- Pomodoro API has no mutation queue and emits before persistence for profile and recent writes (`local_storage_pomodoros_api.dart:21-36,87-129`). Startup swallows malformed profile/recent data and silently filters invalid profiles (`:38-75`).
- `completeAll` is unimplemented in task, habit and Pomodoro local APIs (`local_storage_todos_api.dart:101-104`, `local_storage_habits_api.dart:102-105`, `local_storage_pomodoros_api.dart:140-143`).
- Streams are in-process subject snapshots; they do not observe changes made through another API instance, a second process, or native code.

For SQLite, keep repository stream contracts, but publish fresh query snapshots only after the transaction future resolves successfully. Serialize repository-level state transitions per database instance or rely on SQLite transaction serialization where it fully protects the invariant. Avoid a separate mutable in-memory list as another authority; subjects should be projections/cache only.

## 4. Complete SharedPreferences inventory

The source scan covered `lib/`, `android/app/src/`, `ios/Runner/`, `test/`, and `integration_test/`. Twelve unique app-owned keys were found. “Delete” includes only current source delete/clear behavior; migration itself must not delete legacy values.

| Key | Owner / type / serialization | Reads, writes, deletes and consumers | Classification / target / risk |
|---|---|---|---|
| `__todos_collection_key__` | To Do active list; `String`, JSON array of `TaskModel` (`taskId`, `title`, `dateTime`, `description`, `tags`, `isRepeat`, `isTime`, `isChecked`) | API loads, upserts by ID, deletes by ID, replaces from backup, clear writes `[]`; notification code separately decodes this key for task selection/reconciliation. Backup code reads raw JSON. No key removal in normal task clear. `local_storage_todos_api.dart:25-43,51-99`; `notifications.dart:98,287-300,705-723,933-943`; `save_backup_storage_api.dart:23-45`. | **Business data → `tasks` SQLite table.** Preserve integer IDs, full date instant/legacy serialization and arbitrary tag strings. Must migrate notification readers in same cutover. |
| `__todos_history_collection_key__` | To Do history; `String`, JSON array of the same `TaskModel` | API loads, upserts by `taskId`, deletes by ID, removes key on clear. Completion/deletion BLoC currently deletes active then separately appends the task to history. `local_storage_history_todos_api.dart:25-43,49-81`; `todos_overview_bloc.dart:76-83`. | **Business data → `task_history`.** Not included in cloud backup. Transaction required when moving task from active to history. Keep legacy key until migration verified. |
| `__habits_collection_key__` | Habit feature; `String`, JSON array of `HabitModel`; nested `occurrences` JSON plus parallel progress arrays | API loads/saves/upserts/deletes/replaces from backup/removes on clear. Notification service independently reads it for notification taps/reconciliation. `local_storage_habits_api.dart:25,39-52,59-100`; `notifications.dart:99,725-750,802-893`; backup reads it raw. | **Business data → `habits` plus `habit_occurrences`.** Preserve schedule version, old progress, occurrence IDs/time zones and missed baseline. Notification readers must switch to repository/database projections. |
| `__pomodoros_collection_key__` | Pomodoro profiles; `String`, JSON array of `{pomodoroId,title,session,durationMinutes}` | API loads/filter-validates/upserts/deletes/replaces from backup/removes on clear. Notification service reads the key for completion/timer profile lookup. Backup reads raw JSON. `local_storage_pomodoros_api.dart:27,38-59,87-142`; `notifications.dart:209`; backup API `:23-45`. | **Business data → `pomodoro_profiles`.** Notifications must stop reading stale SharedPreferences after cutover. IDs and limits must remain stable. |
| `__pomodoroRl_collection_key__` | Recent Pomodoro; `String`, one serialized `PomodoroModel` object | API loads/saves singleton; `clearCompleted` removes it. No Firebase backup or restore consumer found (`local_storage_pomodoros_api.dart:28,61-75,102-109,131-138`). | **Business data → `pomodoro_recent` singleton row.** Cloud backup currently excludes it; preserve exclusion unless a versioned backup decision is made. |
| `__pomodoro_runtime_v1__` (`flutter.__pomodoro_runtime_v1__` native key) | Active timer state; `String`, versioned JSON runtime snapshot with run/user/template IDs, status, deadline, remaining time, generation, completion IDs and credit guard | Flutter runtime store loads/reloads/saves/removes; timer BLoC mutates it. Android Activity, foreground service, alarm/action/boot/exact-alarm receivers directly read/write the pref. iOS does not read it natively. (`pomodoro_runtime.dart:181-228`; `MainActivity.kt:53-86`; `PomodoroAlarmReceiver.kt:16-56,133-206`; `PomodoroForegroundService.kt:24-27,104-127`). | **Runtime/platform state → retain in SharedPreferences for initial CRUD migration.** Moving it alone to SQLite breaks native recovery and atomic focus-credit coupling. Separate architecture scope needed. |
| `__userdata_key__` (`flutter.__userdata_key__` native key) | Local account profile and aggregate stats; `String`, JSON `UserData` (includes focus credits/run IDs and habit/task counters) | Local repository loads, updates, credits Pomodoro once, deletes; Android final alarm completion reads and atomically updates it with runtime in one `SharedPreferences.Editor.commit`. `local_auth_repository.dart:17-40,44-125`; `PomodoroAlarmReceiver.kt:71-87`. Firestore `stats` has related aggregate fields but backup API writes stats separately. | **Application/account data, outside requested feature CRUD migration.** Keep in SharedPreferences for this phase. A later stats migration must preserve native credit idempotency and explicit account ownership. |
| `__update_key__` | Settings backup timestamp; `String` formatted `yyyy-MM-dd HH:mm:ss` | Backup writes after Firestore backup; settings reads/deletes it (`save_backup_storage_api.dart:21-26,61-73`; settings cubit). | **Application preference → remain SharedPreferences.** It is a local display/cache value, not feature data. |
| `__habit_notification_schedules__` | Notification scheduler metadata; `String`, JSON map notification ID to scheduled epoch milliseconds | Notification reconciliation writes; cancellation removes/updates IDs. `notifications.dart:100,1046-1052,1179-1189`. | **Platform scheduling metadata → remain SharedPreferences** initially; reconciler must derive desired schedules from SQLite. Stale or partial values must be repairable. |
| `__habit_notification_ids_v2__` | Notification ID allocations; `String`, JSON map `habitId:occurrenceId` to integer notification ID | Reconciliation reads/writes stable allocations; habit cancellation deletes allocations (`notifications.dart:101-102,895-986,1156-1170`). | **Platform scheduling metadata → remain SharedPreferences.** Preserve IDs where possible to avoid duplicate pending requests. |
| `__habit_immediate_reminders_v2__` | Immediate reminder de-duplication; `String`, JSON array of active occurrence keys | Reconciliation reads/writes; cancellation prunes (`notifications.dart:103,988-1045,1171-1178`). | **Platform scheduling metadata → remain SharedPreferences.** Rebuild/reconcile only after authoritative SQLite commit. |
| `__notification_permission_prompted_v1__` | Notification permission UX state; boolean | Defined/read/written by `NotificationService` (`notifications.dart:104-105` and permission flow near initialization). No feature data meaning. | **Application preference → remain SharedPreferences.** Not in database migration. |

**Classification summary:**

1. **Feature data that must migrate:** the five keys for tasks, task history, habits, Pomodoro profiles and recent Pomodoro.
2. **Application preferences that remain:** `__update_key__`, `__notification_permission_prompted_v1__`.
3. **Runtime/platform-dependent state:** `__pomodoro_runtime_v1__`, the three habit notification bookkeeping keys; these remain separate from SQLite and are reconciled against the database.
4. **Legacy/account compatibility data:** `__userdata_key__` remains active for profile/stat/credit behavior and is not a stale feature snapshot. The five migrated feature keys become read-only migration inputs after cutover and are retained until cleanup is separately authorized and proven safe.

The actual source has no usage of the prompt’s `__pomodoros__` typo; the current key is exactly `__pomodoros_collection_key__`. No SharedPreferences use was found in iOS native source. Android native code directly accesses runtime and user-data keys only; it does not read feature collections.

## 5. CRUD implementation audit

### 5.1 Contracts and injection

The API interfaces are `TodosApi`, `TodosHistoryApi`, `HabitsApi`, and `PomodorosApi`; domain wrappers are `TodosRepository`, `TodosHistoryRepository`, `HabitsRepository`, and `PomodorosRepository`. `main.dart` directly constructs concrete local APIs with the same `SharedPreferences` instance (`lib/main.dart:83-104`). This supports a controlled replacement with SQLite-backed implementations while keeping BLoCs and most repositories stable. Backup adapters and notification service currently violate that abstraction by reading feature JSON directly and must be adapted.

Task/habit/Pomodoro models use generated JSON serializers. Task fields are scalar (`lib/features/todolist/data/models/task_model.dart:4-51`); Pomodoro profile fields are scalar and validate to the current bounds (`lib/features/pomodoro/data/models/pomodoro_model.dart:4-55`); habits contain arrays and occurrence maps (`lib/features/habit/data/models/habit_model.dart:4-125`). Keep the existing Dart model/JSON contract for UI and cloud compatibility, with row mappers translating to relational storage.

### 5.2 To Do List and History

- `saveTodo` is an upsert by `taskId`; `createTodo` checks duplicates against both active and history before saving (`todos_repository.dart:21-35`). This check is currently process-local and not atomic with the save.
- `deleteTodo` cancels reminders, deletes the active record, then reconciles remaining tasks. On storage failure it attempts to restore the old reminder (`todos_repository.dart:37-55`). OS notification cancellation cannot be transactionally coupled with SQLite.
- Completion toggling saves task and separately increments/decrements `taskCompleted` in local user data (`todos_overview_bloc.dart:53-74`). The counter increments on every `true` event, even if already checked; this is an existing statistic idempotency risk.
- “Delete” in the overview actually moves a task: the BLoC awaits active deletion and then history save as two independent persistence calls (`todos_overview_bloc.dart:76-83`). Interruption can lose the task; failure of history save occurs after active deletion. Implement a repository `moveToHistory(taskId)` that updates both collections in a single SQLite transaction. If notification cancellation fails, data should still commit and startup reconciliation should repair the schedule.
- History save upserts by ID and history delete removes it. Creating a task checks ID uniqueness across current/history; enforce uniqueness across both collections in a transaction (or maintain a single task table with explicit state, if that later proves simpler). The proposed separate tables preserve the existing API shape; SQLite cannot directly add one cross-table unique constraint.
- Task IDs are integers passed from the UI/model. Keep them as integer primary keys; do not regenerate IDs during import. `tags` is a string; priority logic treats exactly `Important` as important and other/legacy values as Basic (`todo_reminder_service.dart:14-19`). Preserve original values rather than tightening the enum constraint.
- Task model stores `isRepeat`, but no explicit recurrence rule/next occurrence contract was found in the data model. The scheduler selects future, unchecked, time-enabled tasks and schedules one request per task; do not infer calendar recurrence from the boolean (`todo_reminder_service.dart:76-115`, notification planner in `notifications.dart`). Preserve `isRepeat` for model compatibility and clarify recurring-task behavior before changing it.
- Reminder identity is stable from task ID (`TaskNotificationIdentity`, `todo_reminder_service.dart:117-121`). Basic and Important use different notification channels in `notifications.dart:90-93`; preserve exact-vs-inexact permission behavior and IDs.
- Active task writes are queued at both repository and API layers, but history is not queued. SQLite transaction serialization should replace duplicated queues only after cross-call concurrency tests prove the invariant. Keep a narrow repository queue for non-database side effects if it continues to prevent duplicate reconcile/cancel races.

### 5.3 Habit Tracker and occurrences

`HabitModel` contains identity/configuration (`habitId`, icon, title, goals, time-of-day, duration, weekdays), counters, parallel `checkedDays`/`openDays` arrays, occurrence maps, `scheduleVersion`, and `legacyMissed` (`lib/features/habit/data/models/habit_model.dart:4-57`). Legacy JSON normalization clamps duration to 1–100, normalizes weekday/progress arrays and filters invalid occurrence maps (`:59-125`). This permissive behavior avoids startup crashes but drops invalid nested occurrence records in memory; a migration must preserve their raw source or quarantine them instead of silently discarding them.

`HabitScheduleEngine` generates a finite number of scheduled weekly occurrences, with stable IDs `$habitId:$dayNumber`; duration is occurrence count, not consecutive days. It uses IANA `tz.Location`, normalizes nonexistent DST wall times forward and uses the earlier offset for ambiguous times (`lib/features/habit/domain/habit_schedule_engine.dart:1-89`). `HabitOccurrence` stores occurrence ID/day, scheduled instant, optional zone and completion instant; reminder is exactly five minutes before scheduled time; status is locked before schedule, available until end of local scheduled day, then missed (`lib/features/habit/domain/habit_occurrence.dart:3-82`). These are schema and test invariants.

Schedule-version-0 habits are migrated at notification reconciliation time: completed/opened progress is reduced to a count, remaining occurrences are newly generated, and past checked/open slots do not become independently dated history (`notifications.dart:802-841`). On edit, elapsed occurrences are preserved, future occurrences are regenerated when weekday/time changes, and duration cannot shrink below preserved/unlocked progress (`edit_habit_cubit.dart:125-178`). This means Phase 2’s storage migration must be distinct from the existing business schedule-version migration. Do not “normalize” schedule during database import.

Habit detail completion updates both `checkedDays` and an occurrence record and recomputes progress counters (`habit_detail_bloc.dart:80-190`). Startup reconciliation calculates unlock/missed/progress from occurrence records and mirrors summary stats to `__userdata_key__` (`habit_progress_reconciler.dart`). Treat occurrence rows as authoritative event/progress records; compute current status and aggregate counters from them. Retain `legacyMissed` and legacy day flags during conversion where no accurate timestamped occurrence can be reconstructed. Do not persist derived values as independently mutable truth; materialize only if measured performance requires it and update atomically.

Habit deletion, undo and stats adjustment span repositories. Preserve the current schedule, timezone and reminder cancellation behavior. After configuration change, retain completed/past occurrence records and replace only future ones within a transaction. Reconcile notification requests after commit using the current occurrence IDs.

### 5.4 Pomodoro profiles, recent state and active timer

`PomodoroModel` is a profile (`pomodoroId`, title, session count, duration minutes) with validation bounds: title 1–25 chars, duration 5–45 minutes, sessions 1–5 (`lib/features/pomodoro/data/models/pomodoro_model.dart:4-55`). Profile API upserts, deletes and has backup replacement. Recent Pomodoro is a single snapshot in its own key and emits as a separate stream. Neither profile writes nor recent writes are serialized, and the subjects emit before persistence (`local_storage_pomodoros_api.dart:87-129`). Move profile/recent CRUD to SQLite and publish only after commit.

Active timer runtime is a different data class and lifecycle, not a profile or history table. It has `runId`, `templateId`, `userId`, immutable run snapshot/config, session indexes, status, wall-clock start/deadline, remaining duration, generation, idempotency completion IDs and focus-credit marker (`pomodoro_runtime.dart:1-180`). Flutter stores it as one JSON key with its own static queue (`:181-228`); Android timer service/receiver and Flutter both participate. No Pomodoro session history table exists in the requested scope. Local backup includes profiles only; it excludes recent profile and active run state.

Timer BLoC performs a state transition by persisting a runtime snapshot, then scheduling/canceling notification and updating native service (`timer_bloc.dart:153-204` and subsequent transitions). Android service owns AlarmManager/foreground notification; boot and exact-alarm receivers restore scheduling from the same key. On completion the native receiver checks run/generation/completion ID, writes runtime and user focus credit through one `SharedPreferences.Editor.commit`, and then displays notification (`PomodoroAlarmReceiver.kt:16-56,71-87`). A Kotlin process-local lock protects native callbacks (`PomodoroRuntimeMutationLock`, `PomodoroForegroundService.kt`), but it does not coordinate a Dart queue. Generation checks reduce stale service updates; they do not make a SQLite-native/Dart split safe. Keep runtime in SharedPreferences throughout this migration; do not move it as a side effect of profile migration.

Focus statistics are stored in local user data and Firestore `stats`, not in Pomodoro profile data. `creditPomodoroOnce` uses `creditedPomodoroRuns` to avoid duplicate focus credit in Dart; Android has corresponding logic in its atomic editor update (`local_auth_repository.dart:94-120`; `PomodoroAlarmReceiver.kt:71-87`). Preserve this behavior and test duplicate callbacks. User data and timer runtime are outside Phase 2/3 SQLite CRUD tables.

## 6. Native platform dependency audit

### Android

`MainActivity.kt:53-60,75-86` reads runtime status to gate screen-awake behavior. `PomodoroForegroundService.kt:24-27,104-127` reads/writes the Flutter preferences snapshot and validates current run/generation before accepting an update. `PomodoroAlarmReceiver.kt:16-56` completes the session with an idempotency guard; `:71-87` updates `__userdata_key__` in the same editor commit; `:133-206` supports boot, exact-alarm permission and notification actions against the runtime key. `PomodoroRuntimePolicy.kt` validates schema v1 and alarm delivery policy; its host JVM test covers policy decisions, not service/receiver concurrency.

No native Android code directly reads `__todos_collection_key__`, `__habits_collection_key__`, profile data, or notification allocator metadata. Android's runtime uses the SharedPreferences file name `FlutterSharedPreferences` and Flutter-prefixed keys.

Native writes serialize one JSON snapshot and synchronize native callbacks with a Kotlin lock. Flutter's preference store has a separate static queue and calls `reload()` before reads. There is no shared cross-language lock. Race cases remain possible when a native callback completes while Flutter writes a later snapshot; run IDs, generation numbers and completion IDs reject several stale/duplicate paths but do not constitute database-level compare-and-swap. If runtime ever migrates, one owner must perform atomic versioned read/modify/write for Flutter and native callers (e.g. a platform-owned SQLite API or single native runtime coordinator), and migration must include boot recovery, process death, notification action and duplicate credit tests.

### iOS

`ios/Runner/AppDelegate.swift` registers `bloom/pomodoro`; it handles screen-awake requests and no-op start/stop calls because iOS notification delivery does not give it Android foreground-service semantics. It does not read SharedPreferences feature collections or timer runtime. Notifications are scheduled through Flutter's local notification plugin. Do not add native SQLite behavior just to mirror Android ownership.

### Runtime ownership recommendation

Keep `__pomodoro_runtime_v1__` in SharedPreferences during the feature CRUD migration. Profiles and recent selection move to SQLite; runtime remains a distinct state machine. Runtime migration is a separately scoped project requiring atomic native/Flutter ownership and recovery guarantees, not a DAO-only change.

## 7. Proposed SQLite architecture

Use one app-scoped `AppDatabase` wrapper under `lib/core/database/`, initialized once before constructing repositories in `main()`. It owns the single `Database` future/connection, schema version, `onCreate`/`onUpgrade`, foreign-key enablement, transaction entry points and close-for-tests lifecycle. Do not pass raw `Database` into BLoCs. Place per-feature DAO adapters beside the feature data repositories; keep current API/domain/repository seams where feasible.

Suggested project shape (adapt to existing `data/repositories` naming):

```text
lib/core/database/
  app_database.dart            # open/close, version, lifecycle
  database_schema.dart         # v1 DDL and indexes
  database_migrations.dart     # ordered upgrades
  legacy_data_migrator.dart    # SP snapshot validation/import
features/<feature>/data/
  repositories/                # existing API contract implementations
  datasources/                 # feature DAO(s), row mappers
```

Use `sqflite` native plugin and standard SQL with parameterized `whereArgs`. In `onConfigure`, enable `PRAGMA foreign_keys = ON`; verify it in integration tests. Use one connection per app instance and database transactions for all multi-row and cross-table invariants. Use `Batch` for bulk import/restore inside an explicit transaction. Map known constraint violations into feature errors; allow unexpected database/I/O failures to propagate to BLoC error states. Never convert write failures into success-shaped empty streams.

`sqflite` does not provide reactive query streams. Each feature repository owns a `BehaviorSubject` projection and a mutation notification mechanism. After DAO mutation returns from a successful transaction commit, requery affected tables and emit an immutable snapshot. For combined task/history move, emit both collection snapshots only after the shared transaction commits. On failure, emit nothing. Route all writes through the same database/repository instance; background/native runtime does not write feature tables. On resume/startup, refresh streams if another in-process owner could have changed them.

Preserve existing method contracts unless the current contract cannot express atomicity: add `moveToHistory` and `replaceFromBackup` transaction methods; do not expose two independent saves for a move. Keep presentation/domain models and BLoC/Cubit behavior where possible. Dependency injection stays in `main.dart`, but database open and legacy migration must finish before repositories/services are made visible.

## 8. Proposed initial database schema

SQLite uses dynamic typing; the DDL below deliberately constrains canonical values. Existing malformed/legacy values must be validated/quarantined before insert. Date instants use integer Unix milliseconds UTC. Local wall-clock fields use a separate normalized text representation and IANA zone name. Booleans use integer 0/1 with checks. Tags/status values remain text where compatibility requires unknown historic values.

### 8.1 Table overview and mapping

| Table | Key and model mapping | Relationships / retention |
|---|---|---|
| `tasks` | `task_id` preserves `TaskModel.taskId`; scalar fields map directly; `date_time_ms` is UTC epoch milliseconds. | Active tasks only. No FK to history because archive/move retains an independent snapshot. Delete removes current task after notification cancellation is requested; notification reconciliation is compensating, not transactional. |
| `task_history` | Same fields as `TaskModel`, preserving original task ID and content as it was moved. | Historical snapshot retained until user deletes/clears history. Not FK-cascaded from `tasks`. ID uniqueness across active/history is guarded in the transaction. |
| `habits` | `habit_id` preserves model ID; config plus schedule version and `legacy_missed`. Do not store current computed streak/missed as mutable truth. | Parent for occurrence rows. Delete habit and occurrences with `ON DELETE CASCADE`; notification cleanup after commit. |
| `habit_occurrences` | Text occurrence ID `$habitId:$dayNumber`, parent ID/day number, UTC schedule/completion times, zone name, optional legacy progress flags. | Unique `(habit_id, day_number)`. Past/completed rows are retained when schedule changes; future rows may be replaced transactionally. |
| `pomodoro_profiles` | `pomodoro_id` preserves ID; title/session/duration direct mapping. | Independent templates, delete by user action. No timer runtime FK because active runs can outlive profile edits/deletion. |
| `pomodoro_recent` | Singleton row ID 1 with profile ID and full profile snapshot. | Upsert singleton. Snapshot fields allow restore even if selected profile is later removed; no FK. |
| `migration_metadata` | `key`/`value` for one-time migration version, completion, source fingerprints and quarantine payloads. | Local technical metadata. Keep quarantine payloads until verified recovery/cleanup policy is approved. |

`HabitModel.timeOfDay` is a `DateTime`, but scheduling uses its hour/minute as local wall-clock fields. Store canonical `time_of_day_local` as `HH:mm` and retain `legacy_time_of_day_iso` for exact pre-migration model/backup reconstruction until compatibility is verified. Store each occurrence's absolute scheduled instant in UTC and its IANA zone. Do not derive future DST behavior by adding 24-hour durations; continue using `HabitScheduleEngine` timezone calendar arithmetic. Recurring tasks currently have only `isRepeat`; retain the bit and do not invent a recurrence schema until semantics are specified.

### 8.2 Proposed SQL (report only; not executed)

```sql
CREATE TABLE tasks (
  task_id INTEGER PRIMARY KEY,
  title TEXT NOT NULL,
  date_time_ms INTEGER NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  tags TEXT NOT NULL DEFAULT '',
  is_repeat INTEGER NOT NULL DEFAULT 0 CHECK (is_repeat IN (0, 1)),
  is_time INTEGER NOT NULL DEFAULT 0 CHECK (is_time IN (0, 1)),
  is_checked INTEGER NOT NULL DEFAULT 0 CHECK (is_checked IN (0, 1))
);
CREATE INDEX idx_tasks_reminder ON tasks(is_time, is_checked, date_time_ms);

CREATE TABLE task_history (
  task_id INTEGER PRIMARY KEY,
  title TEXT NOT NULL,
  date_time_ms INTEGER NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  tags TEXT NOT NULL DEFAULT '',
  is_repeat INTEGER NOT NULL DEFAULT 0 CHECK (is_repeat IN (0, 1)),
  is_time INTEGER NOT NULL DEFAULT 0 CHECK (is_time IN (0, 1)),
  is_checked INTEGER NOT NULL DEFAULT 0 CHECK (is_checked IN (0, 1))
);
CREATE INDEX idx_task_history_date ON task_history(date_time_ms);

CREATE TABLE habits (
  habit_id INTEGER PRIMARY KEY,
  icon_img TEXT NOT NULL DEFAULT '',
  title TEXT NOT NULL DEFAULT '',
  goals TEXT NOT NULL DEFAULT '',
  time_of_day_local TEXT NOT NULL,
  legacy_time_of_day_iso TEXT,
  duration_occurrences INTEGER NOT NULL CHECK (duration_occurrences BETWEEN 1 AND 100),
  weekdays_json TEXT NOT NULL,
  schedule_version INTEGER NOT NULL DEFAULT 0 CHECK (schedule_version >= 0),
  legacy_missed INTEGER NOT NULL DEFAULT 0 CHECK (legacy_missed >= 0)
);
CREATE INDEX idx_habits_schedule_version ON habits(schedule_version);

CREATE TABLE habit_occurrences (
  occurrence_id TEXT PRIMARY KEY,
  habit_id INTEGER NOT NULL REFERENCES habits(habit_id) ON DELETE CASCADE,
  day_number INTEGER NOT NULL CHECK (day_number >= 1),
  scheduled_at_ms INTEGER,
  time_zone_name TEXT,
  completed_at_ms INTEGER,
  legacy_checked INTEGER NOT NULL DEFAULT 0 CHECK (legacy_checked IN (0, 1)),
  legacy_open INTEGER NOT NULL DEFAULT 0 CHECK (legacy_open IN (0, 1)),
  UNIQUE (habit_id, day_number),
  CHECK (scheduled_at_ms IS NOT NULL OR legacy_checked = 1 OR legacy_open = 1)
);
CREATE INDEX idx_habit_occurrences_schedule ON habit_occurrences(habit_id, scheduled_at_ms);
CREATE INDEX idx_habit_occurrences_completion ON habit_occurrences(habit_id, completed_at_ms);

CREATE TABLE pomodoro_profiles (
  pomodoro_id INTEGER PRIMARY KEY,
  title TEXT NOT NULL CHECK (length(trim(title)) BETWEEN 1 AND 25),
  session_count INTEGER NOT NULL CHECK (session_count BETWEEN 1 AND 5),
  duration_minutes INTEGER NOT NULL CHECK (duration_minutes BETWEEN 5 AND 45)
);

CREATE TABLE pomodoro_recent (
  singleton_id INTEGER PRIMARY KEY CHECK (singleton_id = 1),
  pomodoro_id INTEGER NOT NULL CHECK (pomodoro_id >= 0),
  title TEXT NOT NULL,
  session_count INTEGER NOT NULL CHECK (session_count BETWEEN 1 AND 5),
  duration_minutes INTEGER NOT NULL CHECK (duration_minutes BETWEEN 5 AND 45)
);

CREATE TABLE migration_metadata (
  metadata_key TEXT PRIMARY KEY,
  metadata_value TEXT NOT NULL
);
```

The table DDL is illustrative but complete for the listed persisted models. If database checks reveal historical profiles outside the current UI validation range or task IDs in a special range, adapt constraints only after proving old data compatibility; never silently coerce IDs or profile values. The SQL deliberately does not add a table for statistics, notification requests, or active timer state.

## 9. Legacy data migration strategy

Run one migration before repository injection, once, from a single `LegacyDataMigrator`. Read the five raw legacy keys before opening the migration transaction; parse/validate each record using explicit version-tolerant adapters; retain raw original values. Perform all normalized inserts, validation counts and completion marker writes within one SQLite transaction. Do not delete old keys.

Recommended sequence:

1. Open database at current schema version; enable foreign keys.
2. Read migration metadata. If the data migration marker is complete, do not inspect/import legacy collections again.
3. If no marker exists, inspect target tables. Empty tables indicate a fresh database; pre-existing target rows without a completed marker are a recovery/conflict state and must stop automatic import pending deterministic reconciliation. Never overwrite rows from SharedPreferences.
4. Read raw legacy strings for all five feature keys. Missing key means empty collection only for that key; a key present with malformed JSON is not equivalent to empty.
5. Decode and validate per collection, preserving current generated model semantics where safe. Preserve task/profile/habit IDs, task date instants, unknown task tags, schedule version and occurrence/time-zone fields. For old habits without occurrences, create legacy occurrence rows from available arrays without inventing timestamps; `legacy_checked` and `legacy_open` preserve what the old model can represent.
6. Detect duplicate IDs before insertion. Exact duplicate canonical records may be collapsed only under an explicit deterministic rule and with an audit record; conflicting same-ID records must be quarantined and block automatic completion or require an explicit resolution decision. Do not use `INSERT OR REPLACE`.
7. Begin transaction. Insert valid normalized rows with parameterized statements; validate foreign-key checks, counts, IDs and serialization round trip. Store per-key source fingerprints, imported counts, migration version and quarantine payloads/status. Write `feature_data_migration_v1=complete` only when the policy’s completion criterion has been met. Commit.
8. After commit, repositories use SQLite only. Start notification reconciliation from SQLite projections. Any exception rolls back data and completion marker together; leave SharedPreferences intact and retry on next startup.

Malformed records must not disappear inside `fromJson` normalization. Preserve raw source keys and store quarantined record bytes/index/error in `migration_metadata`, or stop cutover until fixed. Quarantine values should be size-bounded and retained until recoverable; never mark failed records as successfully migrated without visible, reviewable evidence. A whole malformed collection requires preserving the full raw string and a blocked state. Migration startup must surface a recoverable error/state rather than initialize empty tables and proceed.

This is idempotent because the success marker and inserted rows commit atomically, and after success the importer never runs again. Within an incomplete/conflicted database, do not replay blindly; verify source fingerprint and row IDs, then resume under a deterministic recovery policy. App downgrade compatibility is limited: older app versions ignore the SQLite file and continue reading stale legacy preferences, so a database-backed release cannot safely downgrade and accept writes without a rollback export/compatibility plan. Document that downgrade boundary in release controls; keep legacy keys unmodified for forward recovery.

Database initialization failure must fail closed for migrated CRUD rather than fall back to SharedPreferences writes. That fallback would create dual sources and a stale snapshot. Provide an explicit startup error/retry path; never mark migration complete before repository cutover is ready.

## 10. Phase 2 / Phase 3 migration cutover

**Do not ship a released build that imports SharedPreferences into SQLite while all feature CRUD continues to write only SharedPreferences.** That creates the exact stale SQLite snapshot the next app version would trust.

Phase 2 can build schema, DAOs and a migrator behind tests without invoking it against user data, or be an unreleased branch commit. The first production build that invokes the migrator must, in the same app release, initialize SQLite, migrate, inject SQLite-backed feature repositories, replace direct SharedPreferences consumers, and route every subsequent CRUD/backup/restore write to SQLite. No dual-write period is recommended.

If product/release staging requires a separate Phase 2 release, the only safe variant is to leave legacy repositories authoritative and not create/import the database in released startup until the coordinated Phase 3 cutover build. Keep migration marker and repository source selection deterministic, not user-configurable.

## 11. Firebase backup and restore compatibility

The current Firestore payload is `backupData/{uid}` with `pomodorosData`, `habitsData`, `todosData`, and `updatedAt`; the three data fields are JSON strings copied from SharedPreferences. A second `stats/{uid}` document holds `habitStreak`, `taskCompleted`, `totalFocus`, `missed`, `completed`, and `streakLeft` (`save_backup_storage_api.dart:28-59`). Load reads those exact fields and decodes to existing model classes (`load_backup_storage_api.dart:21-85`). Keep this wire format unchanged in Phase 3: query SQLite, map rows to existing Dart models, encode the same JSON arrays, and write the same keys/types. Historical backup strings remain readable through the current model deserializers, including HabitModel legacy normalization.

Current coverage excludes task history, recent Pomodoro, and active runtime. Do not silently add them to existing fields. A future versioned backup format can explicitly decide whether they belong in cloud backup. Backup should snapshot relevant local data consistently (read transaction or immutable serialized snapshot) before Firestore writes; Firestore writes are not part of the local SQLite transaction. Do not advance `__update_key__` until required Firestore writes succeed.

Current restore loads each feature separately and writes into local APIs. Pomodoro save is not awaited in `MainCubit` (`main_cubit.dart:41-57`); task and habit writes are. Existing saves replace each local collection rather than merge. The proposed default is **replace all three backed-up collections atomically** after full decode/validation, since partial replacement is worse and current semantics replace. However, the current code can leave some collections restored if a later operation fails; introduce a documented restore policy before Phase 3. A single SQLite transaction can replace profiles, active tasks and habits/occurrences; history/recent remain unchanged because they are absent from payload. Reject duplicate IDs in a backup; do not silently overwrite conflicting records. Run notification reconciliation after local commit for tasks and habits, and surface external scheduling failure as degraded/retryable status without rolling back committed records.

Firestore document paths are UID-scoped, but local collections are app-sandbox global and do not include user ID. Login/account changes can therefore expose local data from a prior account unless restore intentionally replaces it. Current logout cancellation applies to Pomodoro runtime only (`main.dart:331-343`); no local feature collection clearing is present. Before migration, decide whether local data is device-local/shared across accounts or owner-scoped. If account-scoped, add an explicit owner marker/isolation policy in a separately reviewed schema decision; do not casually key all rows by current UID because this changes local behavior and existing restore semantics.

## 12. Notification and scheduling compatibility

Task notifications use active task data, stable task-derived IDs and separate Basic/Important channels (`notifications.dart:90-99`, `todo_reminder_service.dart:14-19,76-121`). Task scheduling is at the selected task date/time, not five minutes early; completed, non-time and past tasks are omitted. Habit reminders are five minutes before each future occurrence; the code records stable per-occurrence IDs, respects pending-notification platform capacity, and reconciles old/current requests (`notifications.dart:895-1052`). Pomodoro completion uses stable run/session IDs; Android returns early from Flutter scheduling because native AlarmManager owns it (`notifications.dart:1055-1084`). Preserve plugin initialization and existing permission/exact-alarm handling.

SQLite and OS notification services cannot participate in one atomic commit. Use a two-step outbox-style reconciliation without adding a required SQL table: commit feature data first, then call idempotent reconciler that derives all desired requests from current DB rows. On failure, report scheduling failure and retry on next startup/resume or after a future feature mutation. For cancellation-before-delete, avoid losing data when OS cancellation fails: commit delete/move, then reconcile; reconciliation cancels orphaned request IDs. For create/edit, commit first then replace request under stable ID. If DB mutation fails, do not schedule the new version. During restore/migration, wait until DB commit, then reconcile once from the complete resulting state. Existing notification ID allocation preferences stay temporarily; their state is repairable and must not be interpreted as authoritative business data.

Notification taps currently find active task/habit by directly decoding SharedPreferences (`notifications.dart:699-750`) and reconcile tasks from direct JSON (`:287-300,933-943`). Replace these paths with repository/database queries before cutover. Keep stable IDs/payload schemas so already pending requests still route correctly after an upgrade; canceled/rescheduled requests can be repaired by reconciliation.

## 13. Concurrency and integrity

Current safeguards are uneven: task API and domain queues; static habit mutation queue; Pomodoro profile/recent without a queue; static local-user-data queue; notification reconciliation queue; native Pomodoro lock; no common mutex across these boundaries. Whole-list JSON read/modify/write makes concurrent independent API instances vulnerable to lost updates. BehaviorSubjects can emit before writes (history/Pomodoro) and streams do not observe native/other-instance updates. Current queues reduce some UI races but are not cross-process locks.

Critical transaction boundaries for SQLite:

- Active-task insert/update/delete and active/history move, including cross-table ID conflict validation.
- Complete restore replacement of tasks, habits and Pomodoro profiles (and child occurrences) with duplicate validation.
- Habit configuration/progress update plus occurrence insert/update/delete and canonical schedule version. Keep past/completed rows while replacing future schedule rows.
- Any bulk clear/restore across one feature’s parent/child records.
- Migration rows, migration marker, source fingerprints and quarantine state.

User stats in SharedPreferences are not part of the SQLite transaction. Avoid making claims that task/habit CRUD and user counters are atomic until that storage is migrated or an explicit recovery strategy is designed. Pomodoro runtime/focus credit stays under current native-compatible SharedPreferences ownership.

For repository stream consistency, await transaction commit, query the actual committed database snapshot, then emit. On commit failure emit an error/rethrow and keep last successful projection. Queue writes where a larger invariant spans notification or user-stat work; otherwise let SQLite serialize transactions and use conflict-aware SQL. Do not hold a transaction while calling Firebase, notifications, platform channels or other external services. Avoid `INSERT OR REPLACE` because it can delete/reinsert rows and trigger foreign-key cascades unexpectedly. Use parameterized SQL and explicit `INSERT`, `UPDATE`, conflict handling.

## 14. Flavor isolation

Both Android application IDs and iOS bundle IDs are distinct: production `com.mayudevid.bloom`; development `com.mayudevid.bloom.dev` (`android/app/build.gradle:44-61`; `ios/Runner.xcodeproj/project.pbxproj` configurations around lines 423-471, 642-658, 726-775). Each installed flavor receives a separate application sandbox, so default path-provider database paths and SharedPreferences are already isolated. Keep a common database filename/schema across flavors; no flavor-specific SQL or runtime branching is justified. Do not hardcode a shared external file path. Existing Firebase prod/dev configuration is distinct per app registration, but both currently point to project `bloom-f3b03` (as validated by flavor config tests); Firebase data is therefore not backend-isolated. Local DB isolation is sufficient for local files but cannot isolate cloud accounts/documents across flavors.

During Phase 3 verify both install variants resolve their own sandbox database and retain their matching SharedPreferences migration source. Keep notification IDs and database names isolated naturally by sandbox; no global shared preferences or external storage.

## 15. Dependency assessment

| Package | Recommendation | Compatibility / role |
|---|---|---|
| `sqflite` | Add as a **direct runtime dependency** in Phase 2, pinning a compatible stable release after resolving against the project lock and Android/iOS build. The current lock has 2.4.2+1 transitively; pub.dev lists 2.4.6 as current during this audit. | Native Android/iOS SQLite plugin. Official pub.dev currently lists Android/iOS/macOS and iOS 12 minimum, compatible with app iOS 15 deployment and Flutter 3.41.1. The app’s declared Dart lower bound is stale relative to the existing dependency set; verify package solving on actual FVM SDK and do not assume the old constraint is a real supported toolchain. |
| `path` | Add as direct runtime dependency only if database path construction imports it directly; current lock resolves 1.9.1 transitively. | Standard Dart path joining; current package is compatible with Dart/Flutter and all host platforms. |
| `sqflite_common_ffi` | Add as a **dev dependency** for host-side SQLite integration tests if Phase 2 uses `flutter test` with real temporary databases. pub.dev currently lists 2.4.7. | Provides same sqflite API on Dart VM/host tests; does not replace native `sqflite` app runtime. Configure `databaseFactoryFfi` once in test bootstrap and use temp DB paths. |

The `pubspec.yaml` baseline has `sqflite` missing from direct dependencies, despite its transitive lock entry (`pubspec.lock:1356-1394`). Do not rely on a transitive dependency. No package was added or updated during this audit. Platform package compatibility was checked against current pub.dev package pages on audit date: [sqflite](https://pub.dev/packages/sqflite), [path](https://pub.dev/packages/path), [sqflite_common_ffi](https://pub.dev/packages/sqflite_common_ffi).

## 16. Existing tests and baseline validation

Existing Dart tests cover flavor/config identity, habit schedule generation and DST, habit progress reconciliation, task reminder planning/repository behavior, Pomodoro runtime persistence/idempotency, and Todo Cubit interactions. The one Android JVM test covers `PomodoroRuntimePolicy` only. `integration_test/flavor_configuration_test.dart` validates build flavor/runtime integration and reads SharedPreferences. There are no DAO, SQLite schema, legacy feature migrator, SQLite stream, Firestore adapter, notification plugin integration, native service/receiver, or task-history transaction tests.

Commands executed:

| Command | Result |
|---|---|
| `fvm flutter --version` / `fvm dart --version` | Flutter 3.41.1 stable; Dart 3.11.0 |
| `fvm flutter analyze` | Exit 1: 41 issues, all reported as `info` lint findings (examples: trailing comma, redundant defaults, braces); no errors shown. |
| `fvm flutter test` | Passed, 64 tests. |
| `./gradlew :app:testProdDebugUnitTest` | `BUILD SUCCESSFUL`; `PomodoroRuntimePolicyTest`: 2 tests, 0 failures/errors. Gradle warned Gradle 8.12 is deprecated and NDK 27 is lower than the NDK 28.2.13676358 requested by current plugins; build still succeeded. |
| `fvm flutter devices` | macOS and Chrome plus wireless Android 14 and iOS 27 devices detected. Device-based integration test was not run because this audit’s baseline requirement is limited to tests executable without physical devices and prohibits manual device validation. |

These are static/code-level baseline results. They do not verify notification delivery, native foreground service behavior, iOS behavior, Firebase restore, UI visuals or production data recovery.

## 17. Proposed testing strategy

### Pure Dart and repository tests

- Row/model mappers round-trip existing TaskModel, HabitModel (including old shapes), PomodoroModel and legacy backup JSON without ID or enum drift.
- Habit schedule remains weekly occurrence-count semantics; DST gaps/overlaps, IANA zone, completion/missed rules, five-minute reminder offset, legacy schedule version behavior and preserving completed history on edits.
- Repository stream emits only committed snapshots; failed writes retain last successful state; multi-consumer subscription and concurrent writes preserve final database state.
- Task create rejects IDs already in active/history; move-to-history is idempotent or returns a conflict and cannot leave neither/both after injected failure; history delete and undo preserve existing behavior.
- Pomodoro profile CRUD, recent singleton upsert, profile deletion while an active runtime exists, and focus credit de-duplication remain compatible.

### SQLite integration tests

Use `sqflite_common_ffi` in dev dependencies for host tests where useful. Test database open/close/reopen, fresh schema, each version upgrade, migration rollback, foreign keys, all primary/unique/check constraints, parameter binding, indexes, and temporary DB isolation. Test all CRUD and restore transaction boundaries against real SQLite, not mocks alone.

Migration cases: missing/empty keys; valid current and legacy JSON; malformed collection and malformed individual row; missing fields; invalid field types; duplicate same-ID equal and conflicting records; old habits with parallel arrays/no occurrence rows; partial marker/target rows; startup retry; kill/failure before commit; repeated startup after commit; newer SQLite records; stale legacy snapshot must never overwrite edits or resurrect a deleted row; quarantine remains recoverable; downgrade policy documented.

Restore and backup cases: exact Firestore key names/types and old JSON shape, historical backup compatibility, replace-all semantics, duplicate IDs, transaction rollback across features, `updatedAt` and stats ordering, current backup exclusions (history/recent/runtime), account switch behavior, and notification reconciliation after restore.

### Flutter/native boundary tests

- Mocked notification plugin tests cover task Basic/Important channels, recurring boolean compatibility, task and habit edits/deletes, stable existing IDs, pending request capacity, five-minute habit offset, startup/restart reconciliation, notification call failures after successful commit, and no notification call after failed commit.
- Keep current Pomodoro runtime tests; add compatibility tests proving SQLite profile migration never changes the SharedPreferences runtime snapshot. Test runtime load/reopen, duplicate native/Dart completion events, generation rejection, one focus credit per run, logout cancellation and Android boot/exact-alarm policy.
- Run Android JVM tests for pure policy only. Foreground service/receiver, actual shared preference commits, alarm scheduling, notification delivery and process death require Android instrumentation/device coverage in a later release validation phase. iOS notification delivery and lifecycle likewise need platform testing; host FFI cannot prove OS behavior.
- Flavor tests should create/open both prod/dev DB paths and verify no cross-sandbox file/key contamination. Host-side tests can verify path policy; actual installed app sandbox requires flavor integration/build validation.

## 18. Risk assessment

Severity distinguishes confirmed current failure modes from prospective migration risks. “Confirmed” means directly evident in source; “risk” is a failure possible under the listed condition.

| ID | Component | Severity | Evidence | Description / impact | Mitigation | Target phase |
|---|---|---|---|---|---|---|
| R1 | Task deletion/history | **Critical** | `todos_overview_bloc.dart:76-83`; `todos_repository.dart:37-55` | Confirmed separate active delete then history insert; process termination or history write failure can lose a task permanently. | One transaction with cross-table ID validation; emit both streams after commit. | 3 |
| R2 | Migration cutover | **Critical** | `main.dart:83-120`; feature APIs listed in §4 | Risk: importing once while old repositories keep writing SharedPreferences causes stale DB; later cutover can lose newer edits or resurrect deleted rows. | Activate migrator and all SQLite writes/direct readers in same released cutover; no dual writes. | 2/3 |
| R3 | Pomodoro runtime ownership | **Critical** | `PomodoroAlarmReceiver.kt:16-56,71-87,133-206`; `PomodoroForegroundService.kt:24-27,104-127`; `pomodoro_runtime.dart:187-228` | Confirmed native/Flutter dual access and focus credit atomicity depend on FlutterSharedPreferences; a DAO-only move breaks timer recovery and may duplicate completion/credit. | Keep runtime and user stats in prefs; separate atomic ownership redesign before any runtime move. | 3/4 |
| R4 | Legacy corruption/data loss | **High** | `local_storage_pomodoros_api.dart:38-75`; `habit_model.dart:59-125` | Confirmed startup ignores malformed Pomodoro content/records and habit normalization filters invalid occurrence records; a naive import can silently omit data. | Raw snapshot retention, quarantine by key/index, visible blocked/recovery state, never mark unresolved migration complete. | 2 |
| R5 | Notification stale reads | **High** | `notifications.dart:287-300,699-750,933-943` | Confirmed notification service reads task/habit collections directly from SharedPreferences, outside repositories; after cutover it can schedule from stale data. | Replace all feature-key readers with SQLite-backed repository projections before cutover; startup/resume reconcile. | 3 |
| R6 | Restore partial overwrite | **High** | `main_cubit.dart:41-57`; `load_backup_storage_api.dart:21-85` | Confirmed restore writes profiles without awaiting, then tasks and habits separately; failure can leave a mixed snapshot. | Validate all payloads, atomically replace relevant local tables, await result, reconcile notifications after commit. | 3 |
| R7 | Cloud backup omissions | **High** | `save_backup_storage_api.dart:28-59` | Confirmed backup excludes task history, recent Pomodoro and runtime. Users may expect these to restore although current contract does not include them. | Preserve current contract; document omissions; future versioned format decision. | 3/4 |
| R8 | Cross-account local data | **High** | `local_auth_repository.dart:17`; `main.dart:331-343`; backup doc paths in backup APIs | Confirmed local feature keys are global to app sandbox, while cloud docs are UID-scoped; logout clears runtime but not feature collections. Account changes may expose/restore data across users. | Explicitly decide device-local vs account-owned data and UX before migration; test account switch/restore. | 2/3 |
| R9 | Habit schedule/progress normalization | **High** | `habit_model.dart:59-125`; `notifications.dart:802-841`; `edit_habit_cubit.dart:125-178` | Risk: flattening to habit config or regenerating all occurrences can destroy checked history, legacy progress, local time zone/DST intent, or occurrence-count semantics. | Normalize occurrences with legacy flags, preserve elapsed rows, do not run schedule-version upgrade as DB import. | 2/3 |
| R10 | Competing writes / stream state | **High** | `local_storage_history_todos_api.dart:49-81`; `local_storage_pomodoros_api.dart:87-129`; `local_storage_habits_api.dart:59-92` | Confirmed uneven queues and optimistic pre-persistence emissions can expose data that failed to persist; whole-collection writes can lose independent concurrent updates. | SQLite transactions, commit-then-query-then-emit, repository ownership and concurrent mutation tests. | 3 |
| R11 | Profile/recent transactional semantics | **Medium** | `local_storage_pomodoros_api.dart:87-138` | Profile/recent subjects emit before write; profile+recent clear is two removals with no atomicity. | SQLite transactions and post-commit stream refresh. | 3 |
| R12 | Stats consistency | **Medium** | `todos_overview_bloc.dart:53-74`; `habit_progress_reconciler.dart`; `local_auth_repository.dart:70-120` | Feature rows and SharedPreferences aggregate counters are separate writes; repeated completion events may increment task stats more than once. | Keep scope explicit; add idempotent transition checks and define later stats ownership/repair. | 3/4 |
| R13 | Flavor backend sharing | **Medium** | `app_config.dart`; flavor configuration tests; Android/iOS flavor files | Local sandbox IDs are separate, but dev/prod Firebase options currently validate against project `bloom-f3b03`; cloud data/services may be shared. | Keep local file isolation; do not assume cloud isolation; confirm expected policy separately. | 3 |
| R14 | SQLite downgrade | **Medium** | Proposed SQLite-only repositories; no current DB | Older binary reads stale SharedPreferences after a newer binary has stopped writing it; downgrade can lose recent local changes. | Define rollback/release support; preserve old values, but do not dual-write; migration export/repair only if rollback is required. | 3/4 |
| R15 | Validation baseline | **Low** | `fvm flutter analyze`; Gradle output | Current analyze exits 1 for 41 info lint findings; Gradle warns Gradle 8.12 deprecated and NDK version mismatch though JVM test passes. | Treat analyzer issue as baseline, avoid unrelated lint cleanup; resolve native build toolchain warnings in normal platform maintenance if required. | 4 |

## 19. Phase 2 — SQLite foundation and legacy migration

**Scope:** Add direct `sqflite` runtime dependency; optionally `sqflite_common_ffi` dev dependency; database lifecycle/versioning; seven-table schema; DAOs and row mappers; foreign-key setup; legacy migrator and quarantine metadata; test infrastructure. Keep feature runtime wiring dormant until coordinated cutover.

**Expected files:** `pubspec.yaml`/lock; `lib/core/database/{app_database,database_schema,database_migrations,legacy_data_migrator}.dart`; feature DAO/datasource and mappers under the existing `data/` directories; focused `test/core/database/` and repository integration tests. No native Pomodoro runtime edits in this phase.

**Prerequisites/risks:** Confirm account ownership, malformed-row policy, table mapping for old habit arrays/occurrences, DB filename, downgrade expectation and task/history ID invariant. Treat locked transitive sqflite version as evidence only, not direct runtime support.

**Acceptance criteria:** schema create/reopen/upgrades pass; foreign keys/checks/indexes verified; every legacy key’s valid data round-trips without ID change; malformed entries remain recoverable; migration plus completion marker rolls back atomically; repeated startup does not re-import; existing database rows never get overwritten by legacy data; no app repository writes switch to dual mode; all DAO writes use parameterized SQL and transaction methods for multi-row operations.

**Commit:** consolidate all Phase 2 implementation into one Conventional Commit, e.g. `feat(storage): add sqlite foundation and legacy migrator`.

## 20. Phase 3 — CRUD integration and feature compatibility

**Scope:** Run migrator before repository construction; inject SQLite-backed repositories; implement CRUD for tasks/history, habits/occurrences, profiles/recent; use explicit atomic `moveToHistory`; migrate notification service direct readers to repository queries; convert backup serialization to SQLite model snapshots while preserving Firestore key names/types; make restore replace transaction atomic; publish reactive updates after commit; reconcile notifications after commit; leave Pomodoro runtime/profile stats in SharedPreferences.

**Expected files:** `lib/main.dart`; current local storage APIs or their implementations; feature repositories/DAOs; `notifications.dart` and reminder adapters; `save_backup_storage_api.dart`, `load_backup_storage_api.dart`, `main_cubit.dart`; feature tests and Firebase adapter tests. No native runtime key changes.

**Prerequisites/risks:** Phase 2 migration proven; final decisions from Phase 2; complete search for direct reads of five feature keys (including notifications and backups); define restore policy and account-switch behavior. Releasing this phase is the actual cutover—do not release an importer-only build.

**Acceptance criteria:** SQLite is the sole source for the five feature CRUD collections; no feature mutation writes their old keys; UI/domain contracts continue working; task/history move and backup restore are atomic locally; habit semantics and notification IDs survive; cloud payload contract remains unchanged; test confirms failure/restart cannot lose, duplicate or resurrect data; notifications reconcile idempotently; active timer resumes and credits exactly as before using existing prefs/native path.

**Commit:** consolidate all Phase 3 work into one Conventional Commit, e.g. `feat(storage): move feature repositories to sqlite`.

## 21. Phase 4 — Integrity and final validation

**Scope:** migration regression/fault injection, concurrency and transaction integrity, app reopen/recovery, backup/restore compatibility, notification reconciliation, Android runtime compatibility, flavor isolation, release downgrade strategy, legacy-key cleanup eligibility and final static checks.

**Expected files:** tests plus a final implementation report or migration notes if project practice requires; cleanup of old keys only after separate explicit eligibility decision and after all supported versions no longer depend on them. Do not delete legacy keys merely because one migration succeeded.

**Acceptance criteria:** complete test matrix in §17 passes; simulated interruption at each migration boundary preserves source and yields retry/recovery; task move/restore and habit updates are all-or-nothing; concurrent repository calls emit committed state only; duplicate timer callbacks add at most one focus credit; production/dev data paths are isolated; account-change behavior is explicit; no SQLite corruption or foreign-key violations; cleanup approval and retention window documented; final analyze/build/test results recorded separately from device validation.

**Commit:** consolidate all Phase 4 implementation/docs belonging to the phase into one Conventional Commit, e.g. `test(storage): verify sqlite migration integrity`.

## 22. Open architectural decisions

1. Is local feature data device-local and intentionally shared across account changes, or does each authenticated account own an isolated local dataset?
2. On restore, should three existing collections be replaced atomically (recommended to match current replacement behavior), or should a user-visible merge be introduced? How should a duplicate ID with different data be presented?
3. Should malformed records block the entire feature cutover, or may valid rows become active while malformed rows remain quarantined and visible for repair? No silent skip is acceptable.
4. What downgrade/rollback support is required after a SQLite-only release? Old binaries cannot see new writes unless there is an explicit export/rollback path.
5. What are the intended behavioral semantics of `TaskModel.isRepeat`? Current model stores the boolean but no explicit recurrence rule was found.
6. Are task history and recent Pomodoro intentionally excluded from Firebase backup? Current contract excludes them; changing it requires a versioned decision.
7. Should app aggregate statistics remain in SharedPreferences/Firestore after Phase 3, and what idempotent repair rules apply when feature commits and counters diverge?
8. Should notification metadata remain preference-backed long term? Recommendation: yes as OS scheduling bookkeeping, with SQLite authoritative for desired reminder state.

No decision in this report changes cloud contract or account semantics.

## 23. Final implementation readiness assessment

### READY FOR PHASE 2 WITH CONDITIONS

Phase 2 foundation work is technically feasible. Existing repository/API seams and current toolchain support sqflite; Android/iOS app minimums are compatible with the published plugin requirements. Proceed with schema/migrator implementation only after writing down the account data ownership and legacy corruption policy, and keep migration invocation disabled until Phase 3 repository cutover. Before production Phase 3, close the task-history transaction, backup restore policy, direct notification reads and runtime boundary items. Active Pomodoro runtime must remain SharedPreferences-backed in the planned migration.

The audit did not modify source, configuration, dependencies, native code, or Git history. Baseline commands may have produced ignored build/cache outputs; the final tracked worktree should contain only this report.
