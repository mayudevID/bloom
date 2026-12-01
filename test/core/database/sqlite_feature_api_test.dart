import 'dart:async';
import 'dart:io';

import 'package:bloom/core/database/account_context.dart';
import 'package:bloom/core/database/app_database.dart';
import 'package:bloom/core/database/sqlite_feature_apis.dart';
import 'package:bloom/features/habit/data/models/habit_model.dart';
import 'package:bloom/features/habit/domain/habits_repository.dart';
import 'package:bloom/features/pomodoro/data/models/pomodoro_model.dart';
import 'package:bloom/features/pomodoro/domain/pomodoros_repository.dart';
import 'package:bloom/features/todolist/data/models/task_model.dart';
import 'package:bloom/features/todolist/domain/todo_reminder_service.dart';
import 'package:bloom/features/todolist/domain/todos_history_repository.dart';
import 'package:bloom/features/todolist/domain/todos_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

class _NoopReminders implements TodoReminderService {
  const _NoopReminders();

  @override
  Future<TodoReminderStatus> reconcileTask(TaskModel task) async =>
      TodoReminderStatus.disabled;

  @override
  Future<void> cancelTask(int taskId) async {}

  @override
  Future<void> reconcileAll(Iterable<TaskModel> tasks) async {}
}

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
      scheduleVersion: 1,
      occurrences: [
        {
          'id': '$id:1',
          'dayNumber': 1,
          'scheduledAt': '2026-01-02T07:00:00.000Z',
          'timeZoneName': 'UTC',
        },
      ],
    );

class _DelayedIntProjection extends AccountProjection<int> {
  _DelayedIntProjection(AccountContextSession session) : super(session);

  final requests = <String, Completer<List<int>>>{};

  @override
  Future<List<int>> load(String userId) =>
      (requests[userId] ??= Completer<List<int>>()).future;
}

PomodoroModel _pomodoro(int id) => PomodoroModel(
      pomodoroId: id,
      title: 'Focus',
      session: 3,
      durationMinutes: 25,
    );

void main() {
  late Directory temp;
  late AppDatabase database;
  late AccountContextSession session;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tz_data.initializeTimeZones();
    tz.setLocalLocation(tz.UTC);
  });
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('bloom-feature-api-');
    database = AppDatabase(
      databasePath: '${temp.path}/bloom.db',
      factory: databaseFactoryFfi,
    );
    session = AccountContextSession();
  });
  tearDown(() async {
    await session.close();
    await database.close();
    await temp.delete(recursive: true);
  });

  test('feature repositories commit before publishing and isolate accounts',
      () async {
    final tasks = SqliteTodosApi(database: database, session: session);
    final history = SqliteTodosHistoryApi(database: database, session: session);
    final habits = SqliteHabitsApi(database: database, session: session);
    final pomodoros = SqlitePomodorosApi(database: database, session: session);
    final todoHistoryRepository = TodosHistoryRepository(todosApi: history);
    final todosRepository = TodosRepository(
      todosApi: tasks,
      historyRepository: todoHistoryRepository,
      reminderService: const _NoopReminders(),
    );
    final habitRepository = HabitsRepository(habitsApi: habits);
    final pomodoroRepository = PomodorosRepository(pomodorosApi: pomodoros);

    final accountA = session.activate('uid-A');
    await tasks.refreshFor(accountA);
    await history.refreshFor(accountA);
    await habits.refreshFor(accountA);
    await pomodoros.refreshFor(accountA);
    await todosRepository.createTodo(_task(5));
    expect((await todosRepository.getTodos().first).single.taskId, 5);
    await todosRepository.moveTodoToHistory(_task(5));
    expect(await todosRepository.getTodos().first, isEmpty);
    expect((await todoHistoryRepository.getTodos().first).single.taskId, 5);

    final habit = _habit(5);
    await habitRepository.saveHabit(habit);
    final completed = await habitRepository.setOccurrenceCompletion(
      habitId: 5,
      dayNumber: 1,
      isCompleted: true,
      changedAt: DateTime.utc(2026, 1, 3),
    );
    expect(completed.checkedDays, [true]);
    expect(completed.occurrences.single['completedAt'], isNotNull);
    final undone = await habitRepository.setOccurrenceCompletion(
      habitId: 5,
      dayNumber: 1,
      isCompleted: false,
      changedAt: DateTime.utc(2026, 1, 4),
    );
    expect(undone.checkedDays, [false]);
    expect(undone.occurrences.single.containsKey('completedAt'), isFalse);

    await pomodoroRepository.savePomodoro(_pomodoro(5));
    await pomodoroRepository.saveRecentList(_pomodoro(5));
    expect(
      (await pomodoroRepository.getPomodoros().first).single.pomodoroId,
      5,
    );
    expect((await pomodoroRepository.getRecentList().first).pomodoroId, 5);

    final accountB = session.activate('uid-B');
    await Future.wait([
      tasks.refreshFor(accountB),
      history.refreshFor(accountB),
      habits.refreshFor(accountB),
      pomodoros.refreshFor(accountB),
    ]);
    expect(await todosRepository.getTodos().first, isEmpty);
    expect(await todoHistoryRepository.getTodos().first, isEmpty);
    expect(await habitRepository.getHabits().first, isEmpty);
    expect(await pomodoroRepository.getPomodoros().first, isEmpty);
    expect((await pomodoroRepository.getRecentList().first).pomodoroId, 0);

    await todosRepository.createTodo(_task(5, title: 'Account B'));
    await habitRepository.saveHabit(_habit(5));
    await pomodoroRepository.savePomodoro(_pomodoro(5));
    final backToA = session.activate('uid-A');
    await Future.wait([
      tasks.refreshFor(backToA),
      history.refreshFor(backToA),
      habits.refreshFor(backToA),
      pomodoros.refreshFor(backToA),
    ]);
    expect(await todosRepository.getTodos().first, isEmpty);
    expect((await todoHistoryRepository.getTodos().first).single.taskId, 5);
    expect(
      (await habitRepository.getHabits().first).single.checkedDays,
      [false],
    );
    expect(
      (await pomodoroRepository.getPomodoros().first).single.pomodoroId,
      5,
    );
    expect((await pomodoroRepository.getRecentList().first).pomodoroId, 5);
  });

  test('a delayed previous-account query cannot overwrite the current stream',
      () async {
    final projection = _DelayedIntProjection(session);
    final accountA = session.activate('uid-A');
    final loadA = projection.refreshFor(accountA);
    final accountB = session.activate('uid-B');
    expect(projection.projection.value, isEmpty);

    final loadB = projection.refreshFor(accountB);
    projection.requests['uid-B']!.complete([2]);
    await loadB;
    expect(projection.projection.value, [2]);

    projection.requests['uid-A']!.complete([1]);
    await loadA;
    expect(projection.projection.value, [2]);
    await projection.dispose();
  });
}
