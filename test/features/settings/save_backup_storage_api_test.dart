import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloom/core/database/account_context.dart';
import 'package:bloom/core/database/app_database.dart';
import 'package:bloom/core/database/feature_daos.dart';
import 'package:bloom/features/authentication/data/models/user_data.dart';
import 'package:bloom/features/habit/data/models/habit_model.dart';
import 'package:bloom/features/pomodoro/data/models/pomodoro_model.dart';
import 'package:bloom/features/settings/data/save_backup_storage_api.dart';
import 'package:bloom/features/todolist/data/models/task_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

TaskModel _task(int id) => TaskModel(
      taskId: id,
      title: 'Task $id',
      dateTime: DateTime.utc(2026, 1, 2),
      description: 'description',
      tags: 'Important',
      isRepeat: false,
      isTime: true,
      isChecked: false,
    );

HabitModel _habit(int id) => HabitModel(
      habitId: id,
      iconImg: 'icon',
      title: 'Read',
      goals: 'Book',
      timeOfDay: DateTime(2000, 1, 1, 7),
      durationDays: 1,
      missed: 0,
      streak: 0,
      streakLeft: 1,
      dayList: const [1],
      checkedDays: const [false],
      openDays: const [true],
    );

PomodoroModel _pomodoro(int id) => PomodoroModel(
      pomodoroId: id,
      title: 'Focus',
      session: 3,
      durationMinutes: 25,
    );

UserData _stats() => const UserData(
      userId: 'uid-A',
      email: 'a@example.test',
      name: 'A',
      habitStreak: 3,
      taskCompleted: 4,
      totalFocus: 5.5,
      missed: 6,
      completed: 7,
      streakLeft: 8,
    );

class _BackupWrite {
  const _BackupWrite(this.collection, this.uid, this.data);

  final String collection;
  final String uid;
  final Map<String, dynamic> data;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late AppDatabase database;
  late AccountContextSession session;
  late SharedPreferences preferences;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('bloom-backup-');
    database = AppDatabase(
      databasePath: '${temp.path}/bloom.db',
      factory: databaseFactoryFfi,
    );
    session = AccountContextSession();
    SharedPreferences.setMockInitialValues({
      '__todos_collection_key__': 'legacy source',
      '__habits_collection_key__': 'legacy source',
      '__pomodoros_collection_key__': 'legacy source',
    });
    preferences = await SharedPreferences.getInstance();
  });
  tearDown(() async {
    await session.close();
    await database.close();
    await temp.delete(recursive: true);
  });

  test('backs up one account snapshot with the existing Firestore contract',
      () async {
    await TasksDao(database).insert('uid-A', _task(1));
    await HabitsDao(database).put('uid-A', _habit(2));
    await PomodoroProfilesDao(database).insert('uid-A', _pomodoro(3));
    await TasksDao(database).insert('uid-B', _task(99));
    final context = session.activate('uid-A');
    final writes = <_BackupWrite>[];
    final api = SaveBackupStorageApi(
      plugin: preferences,
      database: database,
      session: session,
      authenticatedUid: () => session.current?.userId,
      remoteWriter: (collection, uid, data) async {
        writes
            .add(_BackupWrite(collection, uid, Map<String, dynamic>.of(data)));
      },
    );

    final updateAt = await api.backupData(_stats());
    expect(session.isCurrent(context), isTrue);
    expect(writes.map((write) => write.collection), ['backupData', 'stats']);
    expect(writes.every((write) => write.uid == 'uid-A'), isTrue);
    final payload = writes.first.data;
    expect(payload.keys.toSet(), {
      'todosData',
      'habitsData',
      'pomodorosData',
      'updatedAt',
    });
    expect(payload['todosData'], isA<String>());
    expect(payload['habitsData'], isA<String>());
    expect(payload['pomodorosData'], isA<String>());
    expect(
      (jsonDecode(payload['todosData'] as String) as List).single['taskId'],
      1,
    );
    expect(
      (jsonDecode(payload['habitsData'] as String) as List).single['habitId'],
      2,
    );
    expect(
      (jsonDecode(payload['pomodorosData'] as String) as List)
          .single['pomodoroId'],
      3,
    );
    expect(writes.last.data.keys.toSet(), {
      'habitStreak',
      'taskCompleted',
      'totalFocus',
      'missed',
      'completed',
      'streakLeft',
    });

    session.activate('uid-B');
    expect(api.getUpdateDate(), isNull);
    session.activate('uid-A');
    expect(
      api.getUpdateDate(),
      DateTime(
        updateAt.year,
        updateAt.month,
        updateAt.day,
        updateAt.hour,
        updateAt.minute,
        updateAt.second,
      ),
    );
    expect(preferences.getString('__todos_collection_key__'), 'legacy source');
  });

  test('does not mark a backup successful before both remote writes succeed',
      () async {
    session.activate('uid-A');
    final api = SaveBackupStorageApi(
      plugin: preferences,
      database: database,
      session: session,
      authenticatedUid: () => session.current?.userId,
      remoteWriter: (collection, _, __) async {
        if (collection == 'stats') throw StateError('simulated remote failure');
      },
    );

    await expectLater(api.backupData(_stats()), throwsStateError);
    expect(api.getUpdateDate(), isNull);
  });

  test('rejects a statistics snapshot owned by a different account', () async {
    session.activate('uid-A');
    final writes = <_BackupWrite>[];
    final api = SaveBackupStorageApi(
      plugin: preferences,
      database: database,
      session: session,
      authenticatedUid: () => session.current?.userId,
      remoteWriter: (collection, uid, data) async {
        writes.add(_BackupWrite(collection, uid, data));
      },
    );

    await expectLater(
      api.backupData(_stats().copyWith(userId: 'uid-B')),
      throwsA(isA<AccountContextUnavailableException>()),
    );
    expect(writes, isEmpty);
  });

  test('an account switch during backup cannot redirect remote writes',
      () async {
    session.activate('uid-A');
    final writeStarted = Completer<void>();
    final releaseWrite = Completer<void>();
    final writes = <_BackupWrite>[];
    final api = SaveBackupStorageApi(
      plugin: preferences,
      database: database,
      session: session,
      authenticatedUid: () => session.current?.userId,
      remoteWriter: (collection, uid, data) async {
        writes.add(_BackupWrite(collection, uid, data));
        if (collection == 'backupData') {
          writeStarted.complete();
          await releaseWrite.future;
        }
      },
    );

    final backup = api.backupData(_stats());
    await writeStarted.future;
    session.activate('uid-B');
    releaseWrite.complete();
    await backup;

    expect(writes.map((write) => write.uid), ['uid-A', 'uid-A']);
    expect(api.getUpdateDate(), isNull);
    session.activate('uid-A');
    expect(api.getUpdateDate(), isNotNull);
  });
}
