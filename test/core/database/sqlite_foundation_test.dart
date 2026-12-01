import 'dart:convert';
import 'dart:io';
import 'dart:async';

import 'package:bloom/core/database/app_database.dart';
import 'package:bloom/core/database/database_exceptions.dart';
import 'package:bloom/core/database/database_schema.dart';
import 'package:bloom/core/database/feature_daos.dart';
import 'package:bloom/core/database/migration/legacy_data_migrator.dart';
import 'package:bloom/core/database/migration/legacy_data_reader.dart';
import 'package:bloom/core/database/migration/legacy_ownership_resolver.dart';
import 'package:bloom/core/database/migration/migration_result.dart';
import 'package:bloom/features/habit/data/models/habit_model.dart';
import 'package:bloom/features/habit/domain/habit_schedule_engine.dart';
import 'package:bloom/features/pomodoro/data/models/pomodoro_model.dart';
import 'package:bloom/features/todolist/data/models/task_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

class _Reader extends LegacyDataReader {
  _Reader(this.data);
  final Map<String, String?> data;
  @override
  Future<Map<String, String?>> readSnapshot() async => Map.of(data);
}

TaskModel _task(int id, {String title = 'Task'}) => TaskModel(
      taskId: id,
      title: title,
      dateTime: DateTime.utc(2026, 1, 2, 3, 4),
      description: 'description',
      tags: 'Historic custom tag',
      isRepeat: false,
      isTime: true,
      isChecked: false,
    );

PomodoroModel _pomodoro(int id) => PomodoroModel(
      pomodoroId: id,
      title: 'Focus',
      session: 3,
      durationMinutes: 25,
    );

HabitModel _habit(int id) => HabitModel(
      habitId: id,
      iconImg: 'icon',
      title: 'Read',
      goals: 'Book',
      timeOfDay: DateTime(2000, 1, 1, 7, 30),
      durationDays: 2,
      missed: 1,
      streak: 1,
      streakLeft: 1,
      dayList: const [1, 3],
      checkedDays: const [true, false],
      openDays: const [false, true],
      scheduleVersion: 1,
      legacyMissed: 1,
      occurrences: [
        {
          'id': 'occ-$id-1',
          'dayNumber': 1,
          'scheduledAt': '2026-01-02T07:30:00.000Z',
          'timeZoneName': 'Asia/Jakarta',
          'completedAt': '2026-01-02T08:00:00.000Z',
        },
      ],
    );

void main() {
  late Directory temp;
  late AppDatabase appDb;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tz_data.initializeTimeZones();
  });
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('bloom-sqlite-');
    appDb = AppDatabase(
      databasePath: '${temp.path}/bloom.db',
      factory: databaseFactoryFfi,
    );
  });
  tearDown(() async {
    await appDb.close();
    await temp.delete(recursive: true);
  });

  test('opens one connection and creates version one schema with FKs',
      () async {
    final futures = List.generate(8, (_) => appDb.database);
    final dbs = await Future.wait(futures);
    expect(dbs.toSet(), hasLength(1));
    expect(await dbs.first.getVersion(), DatabaseSchema.version);
    expect(
      await dbs.first.query(
        'sqlite_master',
        where: "type = 'table' AND name IN (?, ?, ?, ?, ?, ?, ?)",
        whereArgs: [
          'tasks',
          'task_history',
          'habits',
          'habit_occurrences',
          'pomodoro_profiles',
          'pomodoro_recent',
          'migration_metadata',
        ],
      ),
      hasLength(7),
    );
    expect(
      (await dbs.first.rawQuery('PRAGMA foreign_keys')).single['foreign_keys'],
      1,
    );
    expect(
      await dbs.first
          .rawQuery('PRAGMA user_version')
          .then((r) => r.first.values.first),
      1,
    );
  });

  test('failed initialization can be retried without deleting the database',
      () async {
    var opens = 0;
    final retrying = AppDatabase(
      databasePath: '${temp.path}/retry.db',
      factory: databaseFactoryFfi,
      opener: (
        path, {
        required version,
        required onConfigure,
        required onCreate,
        required onUpgrade,
      }) async {
        opens++;
        if (opens == 1) throw StateError('injected open failure');
        return databaseFactoryFfi.openDatabase(
          path,
          options: OpenDatabaseOptions(
            version: version,
            onConfigure: onConfigure,
            onCreate: onCreate,
            onUpgrade: onUpgrade,
          ),
        );
      },
    );
    await expectLater(retrying.database, throwsStateError);
    expect(await (await retrying.database).getVersion(), 1);
    expect(opens, 2);
    await retrying.close();
  });

  test('close waits for an in-progress open and permits a fresh connection',
      () async {
    final allowOpen = Completer<void>();
    var opens = 0;
    final closingDb = AppDatabase(
      databasePath: '${temp.path}/close-race.db',
      factory: databaseFactoryFfi,
      opener: (
        path, {
        required version,
        required onConfigure,
        required onCreate,
        required onUpgrade,
      }) async {
        opens++;
        if (opens == 1) await allowOpen.future;
        return databaseFactoryFfi.openDatabase(
          path,
          options: OpenDatabaseOptions(
            version: version,
            onConfigure: onConfigure,
            onCreate: onCreate,
            onUpgrade: onUpgrade,
          ),
        );
      },
    );
    final firstOpen = closingDb.database;
    final close = closingDb.close();
    allowOpen.complete();
    final first = await firstOpen;
    await close;
    expect(() => first.rawQuery('SELECT 1'), throwsA(anything));
    expect(await (await closingDb.database).getVersion(), 1);
    expect(opens, 2);
    await closingDb.close();
  });

  test('close during an active transaction preserves its committed result',
      () async {
    final started = Completer<void>();
    final release = Completer<void>();
    final operation = appDb.transaction((tx) async {
      await TasksDao(appDb).insert('uid-A', _task(2), inExecutor: tx);
      started.complete();
      await release.future;
    });
    await started.future;
    final closing = appDb.close();
    release.complete();
    await operation;
    await closing;

    appDb = AppDatabase(
      databasePath: '${temp.path}/bloom.db',
      factory: databaseFactoryFfi,
    );
    expect((await TasksDao(appDb).get('uid-A', 2))?.taskId, 2);
  });

  test('account-scoped tasks preserve identifiers and unknown tags', () async {
    final dao = TasksDao(appDb);
    await dao.insert('uid-A', _task(7));
    await dao.insert('uid-B', _task(7, title: 'Other account'));
    expect((await dao.get('uid-A', 7))!.tags, 'Historic custom tag');
    expect((await dao.get('uid-B', 7))!.title, 'Other account');
    expect(await dao.get('uid-C', 7), isNull);
    await dao.update('uid-B', _task(7, title: 'Updated'));
    expect((await dao.get('uid-A', 7))!.title, 'Task');
    await dao.delete('uid-B', 7);
    expect(await dao.get('uid-B', 7), isNull);
    await dao.insert('uid-A', _task(8));
    await dao.insert('uid-B', _task(8));
    await dao.clear('uid-A');
    expect(await dao.getAll('uid-A'), isEmpty);
    expect(await dao.getAll('uid-B'), hasLength(1));
    await expectLater(
      dao.getAll('  '),
      throwsA(isA<InvalidAccountIdException>()),
    );
  });

  test('UTC and local task reminder times preserve ISO and epoch on reopen',
      () async {
    final utcReminder = DateTime.utc(2026, 1, 2, 3, 4, 5, 678);
    final localReminder = DateTime(2026, 1, 2, 9, 14, 15, 678);
    final tasks = TasksDao(appDb);
    await tasks.insert('uid-A', _task(81).copyWith(dateTime: utcReminder));
    await tasks.insert('uid-A', _task(82).copyWith(dateTime: localReminder));

    final rows = await (await appDb.database).query(
      'tasks',
      where: 'user_id = ?',
      whereArgs: ['uid-A'],
      orderBy: 'task_id',
    );
    expect(rows[0]['date_time_ms'], utcReminder.millisecondsSinceEpoch);
    expect(rows[0]['date_time_iso'], utcReminder.toIso8601String());
    expect(rows[1]['date_time_ms'], localReminder.millisecondsSinceEpoch);
    expect(rows[1]['date_time_iso'], localReminder.toIso8601String());

    await appDb.close();
    appDb = AppDatabase(
      databasePath: '${temp.path}/bloom.db',
      factory: databaseFactoryFfi,
    );
    final restored = await tasks.getAll('uid-A');
    final restoredById = {for (final task in restored) task.taskId: task};
    expect(restoredById[81]!.dateTime.isUtc, isTrue);
    expect(
      restoredById[81]!.dateTime.toIso8601String(),
      utcReminder.toIso8601String(),
    );
    expect(
      restoredById[81]!.dateTime.millisecondsSinceEpoch,
      utcReminder.millisecondsSinceEpoch,
    );
    expect(restoredById[82]!.dateTime.isUtc, isFalse);
    expect(
      restoredById[82]!.dateTime.toIso8601String(),
      localReminder.toIso8601String(),
    );
    expect(
      restoredById[82]!.dateTime.millisecondsSinceEpoch,
      localReminder.millisecondsSinceEpoch,
    );
  });

  test('concurrent conflicting task inserts leave one committed record',
      () async {
    final dao = TasksDao(appDb);
    Future<bool> insert() async {
      try {
        await dao.insert('uid-A', _task(700));
        return true;
      } on Object {
        return false;
      }
    }

    final outcomes = await Future.wait([insert(), insert()]);
    expect(outcomes.where((success) => success), hasLength(1));
    expect(await dao.count('uid-A'), 1);
  });

  test('task history move commits together and rolls back on injected failure',
      () async {
    final tasks = TasksDao(appDb);
    final history = TaskHistoryDao(appDb);
    await tasks.insert('uid-A', _task(12));
    await expectLater(
      history.moveToHistory(
        'uid-A',
        12,
        beforeDelete: () async => throw StateError('injected'),
      ),
      throwsStateError,
    );
    expect(await tasks.get('uid-A', 12), isNotNull);
    expect(await history.get('uid-A', 12), isNull);
    await history.moveToHistory('uid-A', 12);
    expect(await tasks.get('uid-A', 12), isNull);
    expect(await history.get('uid-A', 12), isNotNull);
    await expectLater(
      tasks.insert('uid-A', _task(12)),
      throwsA(isA<DatabaseConflictException>()),
    );
    await tasks.insert('uid-B', _task(12));
  });

  test('history restoration rolls back its delete when active insert fails',
      () async {
    final tasks = TasksDao(appDb);
    final history = TaskHistoryDao(appDb);
    await tasks.insert('uid-A', _task(13));
    await history.moveToHistory('uid-A', 13);
    await tasks.insert('uid-B', _task(13, title: 'Account B'));

    final db = await appDb.database;
    await db.execute('''
      CREATE TRIGGER reject_history_restore
      BEFORE INSERT ON tasks
      WHEN NEW.user_id = 'uid-A'
      BEGIN
        SELECT RAISE(ABORT, 'injected restore failure');
      END
    ''');
    await expectLater(
      history.moveToActive('uid-A', 13),
      throwsA(isA<Exception>()),
    );
    expect(await history.get('uid-A', 13), isNotNull);
    expect(await tasks.get('uid-A', 13), isNull);
    expect((await tasks.get('uid-B', 13))!.title, 'Account B');

    await db.execute('DROP TRIGGER reject_history_restore');
    await history.moveToActive('uid-A', 13);
    expect(await history.get('uid-A', 13), isNull);
    expect(await tasks.get('uid-A', 13), isNotNull);
    expect((await tasks.get('uid-B', 13))!.title, 'Account B');
  });

  test('concurrent task movement leaves one account-scoped history record',
      () async {
    final tasks = TasksDao(appDb);
    final history = TaskHistoryDao(appDb);
    await tasks.insert('uid-A', _task(14));
    await tasks.insert('uid-B', _task(14, title: 'Account B'));

    final moved = await Future.wait([
      history.moveToHistory('uid-A', 14),
      history.moveToHistory('uid-A', 14),
    ]);

    expect(moved.map((task) => task.taskId), [14, 14]);
    expect(await tasks.get('uid-A', 14), isNull);
    expect((await history.getAll('uid-A')).map((task) => task.taskId), [14]);
    expect((await tasks.get('uid-B', 14))!.title, 'Account B');
    expect(await history.getAll('uid-B'), isEmpty);
  });

  test(
      'habit occurrences are account-bound, round-trip legacy fields, and cascade',
      () async {
    final habits = HabitsDao(appDb);
    final occurrences = HabitOccurrencesDao(appDb);
    await habits.put('uid-A', _habit(5));
    await habits.put('uid-B', _habit(5));
    final restored = (await habits.get('uid-A', 5))!;
    expect(restored.timeOfDay, _habit(5).timeOfDay);
    expect(restored.checkedDays, [true, false]);
    expect(restored.legacyMissed, 1);
    expect(restored.occurrences.single['timeZoneName'], 'Asia/Jakarta');
    expect((await occurrences.getForHabit('uid-B', 5)), hasLength(1));
    await habits.put('uid-A', _habit(999));
    await expectLater(
      (await appDb.database).insert('habit_occurrences', {
        'user_id': 'uid-B',
        'occurrence_id': 'cross-account',
        'habit_id': 999,
        'day_number': 1,
        'scheduled_at_ms': null,
        'scheduled_at_iso': null,
        'time_zone_name': null,
        'completed_at_ms': null,
        'completed_at_iso': null,
        'legacy_checked': null,
        'legacy_open': null,
        'payload_json': '{}',
      }),
      throwsA(anything),
    );
    await habits.delete('uid-A', 5);
    expect(await occurrences.getForHabit('uid-A', 5), isEmpty);
    expect(await occurrences.getForHabit('uid-B', 5), hasLength(1));
  });

  test('stale habit snapshots retain normalized progress and unknown payload',
      () async {
    final dao = HabitsDao(appDb);
    final initial = _habit(26).copyWith(
      checkedDays: const [false, false],
      streak: 0,
      streakLeft: 2,
      occurrences: [
        {
          'id': 'occ-26-1',
          'dayNumber': 1,
          'scheduledAt': '2026-01-02T07:30:00.000Z',
          'timeZoneName': 'Asia/Jakarta',
          'customPayload': 'retained',
        },
      ],
    );
    await dao.put('uid-A', initial);
    await HabitOccurrencesDao(appDb).markCompleted(
      'uid-A',
      'occ-26-1',
      DateTime.utc(2026, 1, 2, 8),
    );
    await dao.put(
      'uid-A',
      initial.copyWith(
        title: 'Updated title',
        occurrences: [
          {
            'id': 'occ-26-1',
            'dayNumber': 1,
            'scheduledAt': '2026-01-02T07:30:00.000Z',
            'timeZoneName': 'Asia/Jakarta',
          },
        ],
      ),
    );
    final restored = (await dao.get('uid-A', 26))!;
    expect(restored.title, 'Updated title');
    expect(restored.checkedDays, [true, false]);
    expect(
      restored.occurrences.single['completedAt'],
      '2026-01-02T08:00:00.000Z',
    );
    expect(restored.occurrences.single['customPayload'], 'retained');
  });

  test('stale habit configuration cannot replace relational occurrence fields',
      () async {
    final dao = HabitsDao(appDb);
    final initial = _habit(29).copyWith(
      checkedDays: const [false, false],
      streak: 0,
      streakLeft: 2,
      occurrences: [
        {
          'id': 'occ-29-1',
          'dayNumber': 1,
          'scheduledAt': '2026-01-02T12:00:00.000Z',
          'timeZoneName': 'Asia/Jakarta',
          'customPayload': 'keep me',
        },
      ],
    );
    await dao.put('uid-A', initial);
    final stale = (await dao.get('uid-A', 29))!;

    final newerScheduledAt = DateTime.utc(2026, 1, 5, 8);
    await (await appDb.database).update(
      'habit_occurrences',
      {
        'day_number': 2,
        'scheduled_at_ms': newerScheduledAt.millisecondsSinceEpoch,
        'scheduled_at_iso': newerScheduledAt.toIso8601String(),
        'time_zone_name': 'America/New_York',
      },
      where: 'user_id = ? AND occurrence_id = ?',
      whereArgs: ['uid-A', 'occ-29-1'],
    );
    final staleOccurrence = Map<String, dynamic>.from(stale.occurrences.single)
      ..['dayNumber'] = 1
      ..['scheduledAt'] = '2026-01-02T12:00:00.000Z'
      ..['timeZoneName'] = 'Asia/Jakarta';
    await dao.put(
      'uid-A',
      stale.copyWith(title: 'Edited title', occurrences: [staleOccurrence]),
    );

    final restored = (await dao.get('uid-A', 29))!;
    expect(restored.title, 'Edited title');
    expect(restored.occurrences.single['id'], 'occ-29-1');
    expect(restored.occurrences.single['dayNumber'], 2);
    expect(
      restored.occurrences.single['scheduledAt'],
      newerScheduledAt.toIso8601String(),
    );
    expect(restored.occurrences.single['timeZoneName'], 'America/New_York');
    expect(restored.occurrences.single['customPayload'], 'keep me');
  });

  test('DST occurrence instants and IANA zones survive SQLite reopen',
      () async {
    final location = tz.getLocation('America/New_York');
    const engine = HabitScheduleEngine();
    final dates = [
      [2026, 3, 7], // before the spring transition
      [2026, 3, 8], // nonexistent 02:30 wall time
      [2026, 3, 9], // after the spring transition
      [2026, 11, 1], // ambiguous 01:30 wall time
      [2026, 11, 2], // after the fall transition
    ];
    final occurrences = <Map<String, dynamic>>[];
    for (var index = 0; index < dates.length; index++) {
      final year = dates[index][0];
      final month = dates[index][1];
      final day = dates[index][2];
      final localMidnight = tz.TZDateTime(location, year, month, day);
      final hour = month == 3 ? 2 : 1;
      final generated = engine
          .generate(
            habitId: 30,
            startReference: localMidnight,
            duration: 1,
            weekdays: [localMidnight.weekday],
            hour: hour,
            minute: 30,
            location: location,
          )
          .single;
      occurrences.add({
        'id': 'dst-${index + 1}',
        'dayNumber': index + 1,
        'scheduledAt': generated.scheduledAt.toIso8601String(),
        'timeZoneName': location.name,
      });
    }
    final springGap = DateTime.parse(occurrences[1]['scheduledAt'] as String);
    final fallOverlap = DateTime.parse(occurrences[3]['scheduledAt'] as String);
    expect(tz.TZDateTime.from(springGap, location).hour, 3);
    expect(fallOverlap.toUtc(), DateTime.utc(2026, 11, 1, 5, 30));

    await HabitsDao(appDb).put(
      'uid-A',
      _habit(30).copyWith(
        timeOfDay: DateTime(2000, 1, 1, 2, 30),
        durationDays: 5,
        occurrences: occurrences,
      ),
    );
    await HabitOccurrencesDao(appDb).markCompleted(
      'uid-A',
      'dst-1',
      DateTime.utc(2026, 3, 7, 15),
    );
    final beforeClose = (await HabitsDao(appDb).get('uid-A', 30))!;
    await appDb.close();
    appDb = AppDatabase(
      databasePath: '${temp.path}/bloom.db',
      factory: databaseFactoryFfi,
    );
    final afterReopen = (await HabitsDao(appDb).get('uid-A', 30))!;

    expect(
      afterReopen.occurrences.map((item) => item['scheduledAt']),
      beforeClose.occurrences.map((item) => item['scheduledAt']),
    );
    expect(
      afterReopen.occurrences.every(
        (item) => item['timeZoneName'] == 'America/New_York',
      ),
      isTrue,
    );
    expect(
      afterReopen.occurrences.first['completedAt'],
      beforeClose.occurrences.first['completedAt'],
    );
    expect(afterReopen.timeOfDay.hour, 2);
    expect(afterReopen.timeOfDay.minute, 30);
    expect(
      DateTime.parse(afterReopen.occurrences[3]['scheduledAt'] as String)
          .toUtc(),
      DateTime.utc(2026, 11, 1, 5, 30),
    );
  });

  test('occurrence completion can be intentionally undone', () async {
    final dao = HabitsDao(appDb);
    await dao.put('uid-A', _habit(27));
    final occurrences = HabitOccurrencesDao(appDb);
    await occurrences.markCompleted(
      'uid-A',
      'occ-27-1',
      DateTime.utc(2026, 1, 2, 8),
    );
    await occurrences.markCompleted('uid-A', 'occ-27-1', null);
    final restored = (await dao.get('uid-A', 27))!;
    expect(restored.checkedDays, [false, false]);
    expect(restored.occurrences.single.containsKey('completedAt'), isFalse);
  });

  test('timestamp-less legacy habit progress stays timestamp-less', () async {
    final habit = _habit(28).copyWith(
      checkedDays: const [true, false],
      openDays: const [true, false],
      scheduleVersion: 0,
      occurrences: [
        {'id': 'legacy-occ', 'dayNumber': 1, 'legacyField': 'kept'},
      ],
    );
    final dao = HabitsDao(appDb);
    await dao.put('uid-A', habit);
    final restored = (await dao.get('uid-A', 28))!;
    expect(restored.checkedDays, [true, false]);
    expect(restored.openDays, [true, false]);
    expect(restored.occurrences.single.containsKey('scheduledAt'), isFalse);
    expect(restored.occurrences.single.containsKey('completedAt'), isFalse);
    expect(restored.occurrences.single['legacyField'], 'kept');
  });

  test('Pomodoro profiles and recent snapshots isolate and clear per account',
      () async {
    final profiles = PomodoroProfilesDao(appDb);
    final recent = PomodoroRecentDao(appDb);
    await profiles.insert('uid-A', _pomodoro(4));
    await profiles.insert('uid-B', _pomodoro(4));
    await recent.save('uid-A', _pomodoro(4));
    await recent.save('uid-B', _pomodoro(8));
    expect((await recent.get('uid-A'))!.pomodoroId, 4);
    expect((await recent.get('uid-B'))!.pomodoroId, 8);
    await profiles.clear('uid-A');
    expect(await profiles.getAll('uid-A'), isEmpty);
    expect(await profiles.getAll('uid-B'), hasLength(1));
    expect(await recent.get('uid-A'), isNotNull);
    await recent.save('uid-A', PomodoroModel.empty);
    expect(await recent.get('uid-A'), isNull);
  });

  test('restore replacement is account scoped and rolls back across features',
      () async {
    final tasks = TasksDao(appDb);
    final habits = HabitsDao(appDb);
    final profiles = PomodoroProfilesDao(appDb);
    await tasks.insert('uid-A', _task(1));
    await habits.put('uid-A', _habit(1));
    await profiles.insert('uid-A', _pomodoro(1));
    await tasks.insert('uid-B', _task(1));
    final restore = AccountDataTransactions(appDb);
    await expectLater(
      restore.replaceBackup(
        'uid-A',
        tasks: [_task(2)],
        habits: [_habit(2)],
        pomodoros: [_pomodoro(2)],
        beforeCommit: () async => throw StateError('injected'),
      ),
      throwsStateError,
    );
    expect((await tasks.getAll('uid-A')).single.taskId, 1);
    expect((await habits.getAll('uid-A')).single.habitId, 1);
    expect((await profiles.getAll('uid-A')).single.pomodoroId, 1);
    expect((await tasks.getAll('uid-B')).single.taskId, 1);
    await restore.replaceBackup(
      'uid-A',
      tasks: [_task(2)],
      habits: [_habit(2)],
      pomodoros: [_pomodoro(2)],
    );
    expect((await tasks.getAll('uid-A')).single.taskId, 2);
    expect((await tasks.getAll('uid-B')).single.taskId, 1);
  });

  test(
      'legacy import requires ownership, is atomic, idempotent, and globally claimed',
      () async {
    final rawTask = jsonEncode([_task(33).toJson()]);
    final reader = _Reader({'__todos_collection_key__': rawTask});
    final migrator = LegacyDataMigrator(
      database: appDb,
      reader: reader,
      ownershipResolver: const ExplicitLegacyOwnershipResolver(),
    );
    expect(
      (await migrator.migrate()).status,
      LegacyMigrationStatus.ownershipRequired,
    );
    expect((await TasksDao(appDb).getAll('uid-A')), isEmpty);
    expect(
      (await migrator.migrate(explicitlyAuthorizedUid: 'uid-A')).status,
      LegacyMigrationStatus.completed,
    );
    await TasksDao(appDb).delete('uid-A', 33);
    expect(
      (await migrator.migrate(explicitlyAuthorizedUid: 'uid-A')).status,
      LegacyMigrationStatus.alreadyCompleted,
    );
    expect(
      (await migrator.migrate(explicitlyAuthorizedUid: 'uid-B')).status,
      LegacyMigrationStatus.claimedByAnotherAccount,
    );
    expect(await TasksDao(appDb).getAll('uid-A'), isEmpty);
    expect(await TasksDao(appDb).getAll('uid-B'), isEmpty);
    expect(reader.data['__todos_collection_key__'], rawTask);
  });

  test('failed migration transaction leaves no rows and supports retry',
      () async {
    final reader = _Reader({
      '__todos_collection_key__': jsonEncode([_task(101).toJson()]),
    });
    final failed = LegacyDataMigrator(
      database: appDb,
      reader: reader,
      ownershipResolver: const ExplicitLegacyOwnershipResolver(),
      beforeCommit: () async => throw StateError('injected'),
    );
    expect(
      (await failed.migrate(explicitlyAuthorizedUid: 'uid-A')).status,
      LegacyMigrationStatus.failedRetryable,
    );
    expect(await TasksDao(appDb).getAll('uid-A'), isEmpty);
    final retry = LegacyDataMigrator(
      database: appDb,
      reader: reader,
      ownershipResolver: const ExplicitLegacyOwnershipResolver(),
    );
    expect(
      (await retry.migrate(explicitlyAuthorizedUid: 'uid-A')).status,
      LegacyMigrationStatus.completed,
    );
    expect((await TasksDao(appDb).getAll('uid-A')).single.taskId, 101);
  });

  test('legacy task validates raw field types before model decoding', () async {
    final raw = jsonEncode([
      {..._task(818).toJson(), 'isChecked': 'false'},
    ]);
    final reader = _Reader({'__todos_collection_key__': raw});
    final migrator = LegacyDataMigrator(
      database: appDb,
      reader: reader,
      ownershipResolver: const ExplicitLegacyOwnershipResolver(),
    );
    final result = await migrator.migrate(explicitlyAuthorizedUid: 'uid-A');
    expect(result.status, LegacyMigrationStatus.blockedByCorruption);
    expect(reader.data['__todos_collection_key__'], raw);
    expect(await TasksDao(appDb).getAll('uid-A'), isEmpty);
  });

  test('changed legacy snapshot invalidates explicit ownership authorization',
      () async {
    final reader = _Reader({
      '__todos_collection_key__': jsonEncode([_task(819).toJson()]),
    });
    final migrator = LegacyDataMigrator(
      database: appDb,
      reader: reader,
      ownershipResolver: const ExplicitLegacyOwnershipResolver(),
    );
    final preview = await migrator.preview();
    reader.data['__todos_collection_key__'] = jsonEncode([_task(820).toJson()]);
    final result = await migrator.migrate(
      explicitlyAuthorizedUid: 'uid-A',
      authorizedFingerprint: preview.fingerprint,
    );
    expect(result.status, LegacyMigrationStatus.ownershipRequired);
    expect(await TasksDao(appDb).getAll('uid-A'), isEmpty);
  });

  test('incomplete completion metadata blocks retry without reassignment',
      () async {
    final reader = _Reader({
      '__todos_collection_key__': jsonEncode([_task(222).toJson()]),
    });
    final migrator = LegacyDataMigrator(
      database: appDb,
      reader: reader,
      ownershipResolver: const ExplicitLegacyOwnershipResolver(),
    );
    expect(
      (await migrator.migrate(explicitlyAuthorizedUid: 'uid-A')).status,
      LegacyMigrationStatus.completed,
    );
    await (await appDb.database).delete(
      'migration_metadata',
      where: 'metadata_key = ?',
      whereArgs: ['legacy_feature_migration_counts'],
    );

    expect(
      (await migrator.migrate(explicitlyAuthorizedUid: 'uid-A')).status,
      LegacyMigrationStatus.blockedByCorruption,
    );
    expect(
      (await migrator.migrate(explicitlyAuthorizedUid: 'uid-B')).status,
      LegacyMigrationStatus.blockedByCorruption,
    );
    expect((await TasksDao(appDb).getAll('uid-A')).single.taskId, 222);
    expect(await TasksDao(appDb).getAll('uid-B'), isEmpty);
  });

  test('independent SQLite connections allow at most one legacy owner',
      () async {
    final path = '${temp.path}/independent.db';
    final firstDb = AppDatabase(
      databasePath: path,
      factory: databaseFactoryFfi,
      singleInstance: false,
    );
    final secondDb = AppDatabase(
      databasePath: path,
      factory: databaseFactoryFfi,
      singleInstance: false,
    );
    try {
      final connections =
          await Future.wait([firstDb.database, secondDb.database]);
      expect(identical(connections[0], connections[1]), isFalse);
      final snapshot = {
        '__todos_collection_key__': jsonEncode([_task(314).toJson()]),
      };
      final first = LegacyDataMigrator(
        database: firstDb,
        reader: _Reader(snapshot),
        ownershipResolver: const ExplicitLegacyOwnershipResolver(),
      );
      final second = LegacyDataMigrator(
        database: secondDb,
        reader: _Reader(snapshot),
        ownershipResolver: const ExplicitLegacyOwnershipResolver(),
      );
      final results = await Future.wait([
        first.migrate(explicitlyAuthorizedUid: 'uid-A'),
        second.migrate(explicitlyAuthorizedUid: 'uid-B'),
      ]);
      expect(
        results.where((r) => r.status == LegacyMigrationStatus.completed),
        hasLength(1),
      );
      expect(
        results.where(
          (r) => r.status == LegacyMigrationStatus.claimedByAnotherAccount,
        ),
        hasLength(1),
      );
      expect(
        await TasksDao(firstDb).count('uid-A') +
            await TasksDao(firstDb).count('uid-B'),
        1,
      );
    } finally {
      await firstDb.close();
      await secondDb.close();
    }
  });

  test('independent same-account migration requests import once', () async {
    final path = '${temp.path}/same-owner.db';
    final firstDb = AppDatabase(
      databasePath: path,
      factory: databaseFactoryFfi,
      singleInstance: false,
    );
    final secondDb = AppDatabase(
      databasePath: path,
      factory: databaseFactoryFfi,
      singleInstance: false,
    );
    try {
      await Future.wait([firstDb.database, secondDb.database]);
      final snapshot = {
        '__todos_collection_key__': jsonEncode([_task(315).toJson()]),
      };
      final results = await Future.wait([
        for (final database in [firstDb, secondDb])
          LegacyDataMigrator(
            database: database,
            reader: _Reader(snapshot),
            ownershipResolver: const ExplicitLegacyOwnershipResolver(),
          ).migrate(explicitlyAuthorizedUid: 'uid-A'),
      ]);
      expect(
        results.every(
          (result) =>
              result.status == LegacyMigrationStatus.completed ||
              result.status == LegacyMigrationStatus.alreadyCompleted,
        ),
        isTrue,
      );
      expect(await TasksDao(firstDb).count('uid-A'), 1);
      expect(await TasksDao(firstDb).count('uid-B'), 0);
    } finally {
      await firstDb.close();
      await secondDb.close();
    }
  });

  test(
      'empty legacy collections do not claim ownership; corrupt input is blocked',
      () async {
    final empty = LegacyDataMigrator(
      database: appDb,
      reader: _Reader({
        '__todos_collection_key__': '[]',
        '__habits_collection_key__': '[]',
      }),
      ownershipResolver: const ExplicitLegacyOwnershipResolver(),
    );
    expect(
      (await empty.migrate(explicitlyAuthorizedUid: 'uid-A')).status,
      LegacyMigrationStatus.noLegacyData,
    );
    final corrupt = LegacyDataMigrator(
      database: appDb,
      reader: _Reader({'__todos_collection_key__': '{bad'}),
      ownershipResolver: const ExplicitLegacyOwnershipResolver(),
    );
    expect(
      (await corrupt.migrate(explicitlyAuthorizedUid: 'uid-A')).status,
      LegacyMigrationStatus.blockedByCorruption,
    );
    expect(await TasksDao(appDb).getAll('uid-A'), isEmpty);
  });

  test('legacy import maps all feature keys and preserves runtime and stats',
      () async {
    final task = _task(91).toJson();
    final history = _task(92).toJson();
    final habit = _habit(93).copyWith(
      occurrences: [
        ..._habit(93).occurrences,
        {'id': 'legacy-no-date', 'dayNumber': 2, 'legacyChecked': true},
      ],
    ).toJson();
    final profile = _pomodoro(94).toJson();
    SharedPreferences.setMockInitialValues({
      '__todos_collection_key__': jsonEncode([task]),
      '__todos_history_collection_key__': jsonEncode([history]),
      '__habits_collection_key__': jsonEncode([habit]),
      '__pomodoros_collection_key__': jsonEncode([profile]),
      '__pomodoroRl_collection_key__': jsonEncode(profile),
      '__pomodoro_runtime_v1__': 'runtime-preserved',
      '__userdata_key__': 'stats-preserved',
    });
    final prefs = await SharedPreferences.getInstance();
    final migrator = LegacyDataMigrator(
      database: appDb,
      reader: SharedPreferencesLegacyDataReader(prefs),
      ownershipResolver: const ExplicitLegacyOwnershipResolver(),
    );
    expect(
      (await migrator.migrate(explicitlyAuthorizedUid: 'uid-A')).status,
      LegacyMigrationStatus.completed,
    );
    expect((await TasksDao(appDb).getAll('uid-A')).single.toJson(), task);
    expect(
      (await TaskHistoryDao(appDb).getAll('uid-A')).single.toJson(),
      history,
    );
    expect((await HabitsDao(appDb).getAll('uid-A')).single.toJson(), habit);
    expect(
      (await PomodoroProfilesDao(appDb).getAll('uid-A')).single.toJson(),
      profile,
    );
    expect((await PomodoroRecentDao(appDb).get('uid-A'))!.toJson(), profile);
    expect(prefs.getString('__todos_collection_key__'), jsonEncode([task]));
    expect(prefs.getString('__pomodoro_runtime_v1__'), 'runtime-preserved');
    expect(prefs.getString('__userdata_key__'), 'stats-preserved');
  });

  test('database reopening retains records', () async {
    await TasksDao(appDb).insert('uid-A', _task(80));
    await appDb.close();
    appDb = AppDatabase(
      databasePath: '${temp.path}/bloom.db',
      factory: databaseFactoryFfi,
    );
    expect((await TasksDao(appDb).getAll('uid-A')).single.taskId, 80);
  });
}
