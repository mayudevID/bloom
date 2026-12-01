import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloom/core/database/account_context.dart';
import 'package:bloom/core/database/app_database.dart';
import 'package:bloom/core/database/feature_daos.dart';
import 'package:bloom/core/database/sqlite_feature_apis.dart';
import 'package:bloom/features/authentication/data/models/user_data.dart';
import 'package:bloom/features/habit/data/models/habit_model.dart';
import 'package:bloom/features/habit/domain/habits_repository.dart';
import 'package:bloom/features/habit/presentation/bloc/habit_detail/habit_detail_bloc.dart';
import 'package:bloom/features/habit/presentation/bloc/habit_overview/habits_overview_bloc.dart';
import 'package:bloom/features/authentication/data/repositories/local_auth_repository.dart';
import 'package:bloom/features/todolist/data/models/task_model.dart';
import 'package:bloom/features/todolist/domain/todo_reminder_service.dart';
import 'package:bloom/features/todolist/domain/todos_history_repository.dart';
import 'package:bloom/features/todolist/domain/todos_repository.dart';
import 'package:bloom/features/todolist/presentation/bloc/todos_overview/todos_overview_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _BlockingReminderService implements TodoReminderService {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<TodoReminderStatus> reconcileTask(TaskModel task) async {
    if (!entered.isCompleted) entered.complete();
    await release.future;
    return TodoReminderStatus.scheduledExact;
  }

  @override
  Future<void> cancelTask(int taskId) async {}

  @override
  Future<void> reconcileAll(Iterable<TaskModel> tasks) async {}
}

class _SecondUpdateBlockingUserDataRepository extends LocalUserDataRepository {
  _SecondUpdateBlockingUserDataRepository({
    required SharedPreferences sharedPreferences,
  }) : super(sharedPreferences: sharedPreferences);

  final updateStarted = Completer<void>();
  final releaseUpdate = Completer<void>();
  var updateCount = 0;

  @override
  Future<UserData?> updateUserData({
    required String? expectedUserId,
    required UserData Function(UserData current) update,
  }) async {
    updateCount++;
    if (updateCount == 2) {
      updateStarted.complete();
      await releaseUpdate.future;
    }
    return null;
  }
}

TaskModel _task(int id, String title) => TaskModel(
      taskId: id,
      title: title,
      description: '',
      tags: 'Basic',
      isRepeat: false,
      dateTime: DateTime.utc(2026, 12, 2),
      isTime: false,
      isChecked: false,
    );

HabitModel _habit(int id) => HabitModel(
      habitId: id,
      iconImg: 'assets/icons/run_habit.png',
      title: 'Run',
      goals: 'Daily',
      timeOfDay: DateTime(2000, 1, 1, 8),
      durationDays: 1,
      missed: 0,
      streak: 0,
      streakLeft: 1,
      dayList: const [1],
      checkedDays: const [false],
      openDays: const [true],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporaryDirectory;
  late AppDatabase database;
  late AccountContextSession session;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('bloom-account-context-');
    database = AppDatabase(
      databasePath: '${temporaryDirectory.path}/bloom.db',
      factory: databaseFactoryFfi,
    );
    session = AccountContextSession();
  });

  tearDown(() async {
    await database.close();
    await session.close();
    await temporaryDirectory.delete(recursive: true);
  });

  test('queued todo mutation cannot be redirected after account switching',
      () async {
    session.activate('uid-A');
    final tasksApi = SqliteTodosApi(database: database, session: session);
    final historyApi =
        SqliteTodosHistoryApi(database: database, session: session);
    final reminders = _BlockingReminderService();
    final repository = TodosRepository(
      todosApi: tasksApi,
      historyRepository: TodosHistoryRepository(todosApi: historyApi),
      reminderService: reminders,
    );

    final firstWrite = repository.saveTodo(_task(1, 'Account A'));
    await reminders.entered.future;
    final queuedWrite = repository.saveTodo(_task(2, 'Captured under A'));
    session.activate('uid-B');
    reminders.release.complete();

    await firstWrite;
    await expectLater(
      queuedWrite,
      throwsA(isA<AccountContextUnavailableException>()),
    );

    final dao = TasksDao(database);
    expect((await dao.getAll('uid-A')).map((task) => task.taskId), [1]);
    expect(await dao.getAll('uid-B'), isEmpty);

    await tasksApi.dispose();
    await historyApi.dispose();
  });

  test('todo completion statistics stay bound to the SQLite account', () async {
    SharedPreferences.setMockInitialValues({
      LocalUserDataRepository.kUserDataKey: jsonEncode(
        const UserData(
          userId: 'uid-B',
          email: 'b@example.test',
          name: 'Account B',
          habitStreak: 0,
          taskCompleted: 4,
          totalFocus: 0,
          missed: 0,
          completed: 0,
          streakLeft: 0,
        ).toJson(),
      ),
    });
    final profile = LocalUserDataRepository(
      sharedPreferences: await SharedPreferences.getInstance(),
    );
    session.activate('uid-A');
    final tasksApi = SqliteTodosApi(database: database, session: session);
    final historyApi =
        SqliteTodosHistoryApi(database: database, session: session);
    final historyRepository = TodosHistoryRepository(todosApi: historyApi);
    final reminders = _BlockingReminderService();
    final repository = TodosRepository(
      todosApi: tasksApi,
      historyRepository: historyRepository,
      reminderService: reminders,
    );
    final task = _task(12, 'Account A');
    await tasksApi.saveTodo(task);
    final bloc = TodosOverviewBloc(
      todosRepository: repository,
      todosHistoryRepository: historyRepository,
      localUserDataRepository: profile,
    );

    bloc.add(
      TodosOverviewTodoCompletionToggled(todo: task, isCompleted: true),
    );
    await reminders.entered.future;
    reminders.release.complete();
    await bloc.close();

    expect((await TasksDao(database).getAll('uid-A')).single.isChecked, isTrue);
    expect(profile.getUserDataDirect().userId, 'uid-B');
    expect(profile.getUserDataDirect().taskCompleted, 4);

    await tasksApi.dispose();
    await historyApi.dispose();
  });

  test('stale habit context cannot write into the newly active account',
      () async {
    session.activate('uid-A');
    final api = SqliteHabitsApi(database: database, session: session);
    final repository = HabitsRepository(habitsApi: api);
    final staleContext = repository.captureAccountContext()!;
    session.activate('uid-B');

    expect(
      () => repository.saveHabit(_habit(7), context: staleContext),
      throwsA(isA<AccountContextUnavailableException>()),
    );
    expect(await HabitsDao(database).getAll('uid-A'), isEmpty);
    expect(await HabitsDao(database).getAll('uid-B'), isEmpty);

    await repository.saveHabit(_habit(7));
    expect(await HabitsDao(database).get('uid-A', 7), isNull);
    expect((await HabitsDao(database).get('uid-B', 7))?.title, 'Run');

    await api.dispose();
  });

  test('habit deletion undo cannot reuse a prior-account snapshot', () async {
    session.activate('uid-A');
    final api = SqliteHabitsApi(database: database, session: session);
    final repository = HabitsRepository(habitsApi: api);
    SharedPreferences.setMockInitialValues({});
    final profile = LocalUserDataRepository(
      sharedPreferences: await SharedPreferences.getInstance(),
    );
    await api.saveHabit(_habit(7));
    final bloc = HabitsOverviewBloc(
      habitsRepository: repository,
      localUserDataRepository: profile,
    );
    final deletionEmitted = bloc.stream.firstWhere(
      (state) => state.lastDeletedHabit?.habitId == 7,
    );
    final deletedFromDatabase =
        api.getHabits().firstWhere((items) => items.isEmpty);
    bloc.add(HabitsOverviewHabitDeleted(_habit(7)));
    await deletionEmitted;
    await deletedFromDatabase;

    session.activate('uid-B');
    await api.saveHabit(_habit(7).copyWith(title: 'Account B'));
    final undoCleared = bloc.stream.firstWhere(
      (state) => state.lastDeletedHabit == null,
    );
    bloc.add(const HabitsOverviewUndoDeletionRequested());
    await undoCleared;

    expect(await HabitsDao(database).get('uid-A', 7), isNull);
    expect((await HabitsDao(database).get('uid-B', 7))?.title, 'Account B');
    await bloc.close();
    await api.dispose();
  });

  test('habit deletion commits before notification cancellation', () async {
    SharedPreferences.setMockInitialValues({
      LocalUserDataRepository.kUserDataKey: jsonEncode(
        const UserData(
          userId: 'uid-A',
          email: 'a@example.test',
          name: 'Account A',
          habitStreak: 0,
          taskCompleted: 0,
          totalFocus: 0,
          missed: 0,
          completed: 0,
          streakLeft: 1,
        ).toJson(),
      ),
    });
    final profile = LocalUserDataRepository(
      sharedPreferences: await SharedPreferences.getInstance(),
    );
    session.activate('uid-A');
    final api = SqliteHabitsApi(database: database, session: session);
    final habit = _habit(9);
    await api.saveHabit(habit);
    final cancellationCompleted = Completer<void>();
    var cancellationObservedCommittedDelete = false;
    var reconciliationCalled = false;
    final bloc = HabitsOverviewBloc(
      habitsRepository: HabitsRepository(habitsApi: api),
      localUserDataRepository: profile,
      cancelHabitNotifications: (deletedHabit) async {
        cancellationObservedCommittedDelete =
            await HabitsDao(database).get('uid-A', deletedHabit.habitId) ==
                null;
        cancellationCompleted.complete();
      },
      reconcileNotifications: () async {
        reconciliationCalled = true;
      },
    );

    bloc.add(HabitsOverviewHabitDeleted(habit));
    await cancellationCompleted.future;

    expect(cancellationObservedCommittedDelete, isTrue);
    expect(reconciliationCalled, isTrue);
    expect(await HabitsDao(database).get('uid-A', 9), isNull);
    expect(profile.getUserDataDirect().streakLeft, 0);

    await bloc.close();
    await api.dispose();
  });

  test('habit completion cannot emit an old account after stats await',
      () async {
    SharedPreferences.setMockInitialValues({
      LocalUserDataRepository.kUserDataKey: jsonEncode(
        const UserData(
          userId: 'uid-A',
          email: 'a@example.test',
          name: 'Account A',
          habitStreak: 0,
          taskCompleted: 0,
          totalFocus: 0,
          missed: 0,
          completed: 0,
          streakLeft: 0,
        ).toJson(),
      ),
    });
    final profile = _SecondUpdateBlockingUserDataRepository(
      sharedPreferences: await SharedPreferences.getInstance(),
    );
    session.activate('uid-A');
    final api = SqliteHabitsApi(database: database, session: session);
    final habit = _habit(8);
    await api.saveHabit(habit);
    final bloc = HabitDetailBloc(
      habitsRepository: HabitsRepository(habitsApi: api),
      localUserDataRepository: profile,
      habitModel: habit,
    );
    var accountSwitched = false;
    var staleCompletionEmitted = false;
    final subscription = bloc.stream.listen((state) {
      if (accountSwitched && state.checkedDays.single) {
        staleCompletionEmitted = true;
      }
    });

    await bloc.stream.first;
    bloc.add(
      const HabitCompletionToggled(dayIndex: 0, isCompleted: true),
    );
    await profile.updateStarted.future;

    session.activate('uid-B');
    accountSwitched = true;
    profile.releaseUpdate.complete();
    await bloc.close();

    expect(staleCompletionEmitted, isFalse);
    expect(await HabitsDao(database).get('uid-A', 8), isNotNull);
    expect(await HabitsDao(database).get('uid-B', 8), isNull);

    await subscription.cancel();
    await api.dispose();
  });

  test('todo history undo cannot act on a same-ID record in another account',
      () async {
    session.activate('uid-A');
    final tasksApi = SqliteTodosApi(database: database, session: session);
    final historyApi =
        SqliteTodosHistoryApi(database: database, session: session);
    final historyRepository = TodosHistoryRepository(todosApi: historyApi);
    final repository = TodosRepository(
      todosApi: tasksApi,
      historyRepository: historyRepository,
      reminderService: _BlockingReminderService(),
    );
    SharedPreferences.setMockInitialValues({});
    final profile = LocalUserDataRepository(
      sharedPreferences: await SharedPreferences.getInstance(),
    );
    await tasksApi.saveTodo(_task(1, 'Account A'));
    final bloc = TodosOverviewBloc(
      todosRepository: repository,
      todosHistoryRepository: historyRepository,
      localUserDataRepository: profile,
    );
    final deletionEmitted = bloc.stream.firstWhere(
      (state) => state.lastDeletedTodo?.taskId == 1,
    );
    final deletedFromDatabase =
        tasksApi.getTodos().firstWhere((items) => items.isEmpty);
    bloc.add(TodosOverviewTodoDeleted(_task(1, 'Account A')));
    await deletionEmitted;
    await deletedFromDatabase;

    session.activate('uid-B');
    await tasksApi.saveTodo(_task(1, 'Account B'));
    await tasksApi.moveToHistory(1);
    final undoCleared = bloc.stream.firstWhere(
      (state) => state.lastDeletedTodo == null,
    );
    bloc.add(const TodosOverviewUndoDeletionRequested());
    await undoCleared;

    expect(await TasksDao(database).get('uid-B', 1), isNull);
    expect(
      (await TaskHistoryDao(database).getAll('uid-B')).single.title,
      'Account B',
    );
    await bloc.close();
    await tasksApi.dispose();
    await historyApi.dispose();
  });
}
