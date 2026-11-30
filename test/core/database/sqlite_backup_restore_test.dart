import 'dart:io';

import 'package:bloom/core/database/app_database.dart';
import 'package:bloom/core/database/feature_daos.dart';
import 'package:bloom/features/habit/data/models/habit_model.dart';
import 'package:bloom/features/pomodoro/data/models/pomodoro_model.dart';
import 'package:bloom/features/todolist/data/models/task_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

TaskModel _task(int id, {String title = 'Task'}) => TaskModel(
      taskId: id,
      title: title,
      dateTime: DateTime.utc(2026, 1, 2),
      description: 'description',
      tags: 'Basic',
      isRepeat: false,
      isTime: false,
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

void main() {
  late Directory temp;
  late AppDatabase database;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('bloom-restore-');
    database = AppDatabase(
      databasePath: '${temp.path}/bloom.db',
      factory: databaseFactoryFfi,
    );
  });
  tearDown(() async {
    await database.close();
    await temp.delete(recursive: true);
  });

  test(
      'restore atomically replaces included collections and preserves local exclusions',
      () async {
    final tasks = TasksDao(database);
    final history = TaskHistoryDao(database);
    final habits = HabitsDao(database);
    final profiles = PomodoroProfilesDao(database);
    final recent = PomodoroRecentDao(database);
    await tasks.insert('uid-A', _task(1));
    await history.insert('uid-A', _task(9));
    await habits.put('uid-A', _habit(7));
    await profiles.insert('uid-A', _pomodoro(2));
    await recent.save('uid-A', _pomodoro(4));
    await tasks.insert('uid-B', _task(1, title: 'Account B'));

    final restore = AccountDataTransactions(database);
    await restore.restoreBackup(
      'uid-A',
      tasks: [_task(3)],
      habits: [_habit(8)],
      pomodoros: [_pomodoro(5)],
    );

    expect((await tasks.getAll('uid-A')).map((item) => item.taskId), [3]);
    expect((await history.getAll('uid-A')).map((item) => item.taskId), [9]);
    expect((await habits.getAll('uid-A')).map((item) => item.habitId), [8]);
    expect(
      (await profiles.getAll('uid-A')).map((item) => item.pomodoroId),
      [5],
    );
    expect((await recent.get('uid-A'))?.pomodoroId, 4);
    expect((await tasks.getAll('uid-B')).single.title, 'Account B');

    await restore.restoreBackup('uid-A', tasks: [_task(6)]);
    expect((await tasks.getAll('uid-A')).map((item) => item.taskId), [6]);
    expect((await habits.getAll('uid-A')).map((item) => item.habitId), [8]);
    expect(
      (await profiles.getAll('uid-A')).map((item) => item.pomodoroId),
      [5],
    );
  });

  test('history identity conflict rolls back every restored collection',
      () async {
    final tasks = TasksDao(database);
    final history = TaskHistoryDao(database);
    final habits = HabitsDao(database);
    final profiles = PomodoroProfilesDao(database);
    await tasks.insert('uid-A', _task(1));
    await history.insert('uid-A', _task(9));
    await habits.put('uid-A', _habit(7));
    await profiles.insert('uid-A', _pomodoro(2));

    await expectLater(
      AccountDataTransactions(database).restoreBackup(
        'uid-A',
        tasks: [_task(9)],
        habits: [_habit(8)],
        pomodoros: [_pomodoro(5)],
      ),
      throwsA(isA<Exception>()),
    );
    expect((await tasks.getAll('uid-A')).map((item) => item.taskId), [1]);
    expect((await history.getAll('uid-A')).map((item) => item.taskId), [9]);
    expect((await habits.getAll('uid-A')).map((item) => item.habitId), [7]);
    expect(
      (await profiles.getAll('uid-A')).map((item) => item.pomodoroId),
      [2],
    );
  });
}
