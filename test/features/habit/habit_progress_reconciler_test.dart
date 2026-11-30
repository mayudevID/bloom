import 'dart:convert';

import 'package:bloom/features/authentication/data/models/user_data.dart';
import 'package:bloom/features/authentication/data/repositories/local_auth_repository.dart';
import 'package:bloom/features/habit/data/models/habit_model.dart';
import 'package:bloom/features/habit/data/repositories/habits_api.dart';
import 'package:bloom/features/habit/domain/habit_occurrence.dart';
import 'package:bloom/features/habit/domain/habit_progress_reconciler.dart';
import 'package:bloom/features/habit/domain/habits_repository.dart';
import 'package:bloom/features/habit/domain/habit_schedule_engine.dart';
import 'package:bloom/features/habit/presentation/bloc/add_habit/add_habit_cubit.dart';
import 'package:bloom/features/habit/presentation/bloc/habit_detail/habit_detail_bloc.dart';
import 'package:bloom/features/habit/presentation/bloc/edit_habit/edit_habit_cubit.dart';
import 'package:bloom/features/habit/presentation/bloc/habit_overview/habits_overview_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

class _MemoryHabitsApi extends HabitsApi {
  _MemoryHabitsApi(this.items);

  List<HabitModel> items;

  @override
  Stream<List<HabitModel>> getHabits() =>
      Stream.value(List.unmodifiable(items));

  @override
  Future<void> saveHabit(HabitModel habitModel) async {
    final index =
        items.indexWhere((item) => item.habitId == habitModel.habitId);
    if (index == -1) {
      items = [...items, habitModel];
    } else {
      items = [...items]..[index] = habitModel;
    }
  }

  @override
  Future<void> deleteHabit(String id) async {
    items = items.where((item) => item.habitId.toString() != id).toList();
  }

  @override
  Future<int> clearCompleted() async => 0;

  @override
  Future<int> completeAll({required bool isCompleted}) async => 0;

  @override
  Future<void> saveFromBackup(List<HabitModel> listHabit) async {
    items = listHabit;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    tz_data.initializeTimeZones();
    tz.setLocalLocation(tz.UTC);
  });

  test('startup reconciliation unlocks by time and persists missed once',
      () async {
    final scheduled = tz.TZDateTime(tz.UTC, 2025, 1, 6, 10);
    final occurrence = HabitOccurrence(
      id: '17:1',
      dayNumber: 1,
      scheduledAt: scheduled,
    );
    final habit = HabitModel(
      habitId: 17,
      iconImg: 'assets/icons/run_habit.png',
      title: 'Run',
      goals: '',
      timeOfDay: DateTime(2025, 1, 6, 10),
      durationDays: 1,
      missed: 0,
      streak: 0,
      streakLeft: 1,
      dayList: const [1],
      checkedDays: [false],
      openDays: [false],
      occurrences: [occurrence.toJson()],
      scheduleVersion: 1,
    );

    SharedPreferences.setMockInitialValues({
      LocalUserDataRepository.kUserDataKey: json.encode(
        const UserData(
          userId: 'u1',
          email: 'u@example.test',
          name: 'User',
          habitStreak: 0,
          taskCompleted: 9,
          totalFocus: 4.5,
          missed: 0,
          completed: 0,
          streakLeft: 0,
        ).toJson(),
      ),
    });
    final preferences = await SharedPreferences.getInstance();
    final profile = LocalUserDataRepository(sharedPreferences: preferences);
    final api = _MemoryHabitsApi([habit]);
    final repository = HabitsRepository(habitsApi: api);
    var now = DateTime.utc(2025, 1, 6, 9, 55);
    final reconciler = HabitProgressReconciler(
      habitsRepository: repository,
      localUserDataRepository: profile,
      clock: () => now,
    );

    await reconciler.reconcile();
    expect(api.items.single.openDays.single, isFalse);
    expect(api.items.single.checkedDays.single, isFalse);

    now = DateTime.utc(2025, 1, 6, 10);
    await reconciler.reconcile();
    expect(api.items.single.openDays.single, isTrue);
    expect(api.items.single.missed, 0);

    now = DateTime.utc(2025, 1, 7);
    await reconciler.reconcile();
    await reconciler.reconcile();
    expect(api.items.single.missed, 1);
    final user = profile.getUserDataDirect();
    expect(user.missed, 1);
    expect(user.streakLeft, 1);
    expect(user.taskCompleted, 9);
    expect(user.totalFocus, 4.5);
  });

  test('completion and notification timing remain separate', () {
    final occurrence = HabitOccurrence(
      id: '1:1',
      dayNumber: 1,
      scheduledAt: DateTime.utc(2025, 1, 6, 10),
    );
    expect(occurrence.reminderAt(), DateTime.utc(2025, 1, 6, 9, 55));
    expect(
      occurrence.statusAt(DateTime.utc(2025, 1, 6, 9, 55), tz.UTC),
      HabitOccurrenceStatus.locked,
    );
    expect(
      occurrence.statusAt(DateTime.utc(2025, 1, 6, 10), tz.UTC),
      HabitOccurrenceStatus.available,
    );
  });

  test('habit creation persists a finite schedule before optional reminders',
      () async {
    SharedPreferences.setMockInitialValues({
      LocalUserDataRepository.kUserDataKey: json.encode(
        const UserData(
          userId: 'u1',
          email: 'u@example.test',
          name: 'User',
          habitStreak: 0,
          taskCompleted: 4,
          totalFocus: 2,
          missed: 0,
          completed: 0,
          streakLeft: 0,
        ).toJson(),
      ),
    });
    final preferences = await SharedPreferences.getInstance();
    final profile = LocalUserDataRepository(sharedPreferences: preferences);
    final api = _MemoryHabitsApi([]);
    final repository = HabitsRepository(habitsApi: api);
    final cubit = AddHabitCubit(
      habitsRepository: repository,
      localUserDataRepository: profile,
      scheduleEngine: HabitScheduleEngine(
        clock: () => DateTime.utc(2025, 1, 6, 9),
      ),
    )
      ..titleChanged('Read')
      ..dayListChanged(1)
      ..dayListChanged(3)
      ..timeChanged(DateTime.utc(2025, 1, 6, 10))
      ..durationChanged(3);

    await cubit.saveHabit();
    await cubit
        .saveHabit(); // A repeated save from the same form is idempotent.
    expect(api.items, hasLength(1));
    expect(api.items.single.occurrences, hasLength(3));
    expect(
      api.items.single.occurrences
          .map((record) => HabitOccurrence.fromJson(record).scheduledAt.weekday)
          .toList(),
      [1, 3, 1],
    );
    expect(profile.getUserDataDirect().streakLeft, 3);
    expect(profile.getUserDataDirect().taskCompleted, 4);
    expect(profile.getUserDataDirect().totalFocus, 2);
    await cubit.close();
  });

  test(
      'detail rejects early completion and persists completion at occurrence time',
      () async {
    SharedPreferences.setMockInitialValues({
      LocalUserDataRepository.kUserDataKey: json.encode(
        const UserData(
          userId: 'u1',
          email: 'u@example.test',
          name: 'User',
          habitStreak: 0,
          taskCompleted: 2,
          totalFocus: 3,
          missed: 0,
          completed: 0,
          streakLeft: 1,
        ).toJson(),
      ),
    });
    final preferences = await SharedPreferences.getInstance();
    final profile = LocalUserDataRepository(sharedPreferences: preferences);
    final occurrence = HabitOccurrence(
      id: '27:1',
      dayNumber: 1,
      scheduledAt: DateTime.utc(2025, 1, 6, 10),
    );
    final habit = HabitModel(
      habitId: 27,
      iconImg: '',
      title: 'Read',
      goals: '',
      timeOfDay: DateTime.utc(2025, 1, 6, 10),
      durationDays: 1,
      missed: 0,
      streak: 0,
      streakLeft: 1,
      dayList: const [1],
      checkedDays: [false],
      openDays: [false],
      occurrences: [occurrence.toJson()],
      scheduleVersion: 1,
    );
    final api = _MemoryHabitsApi([habit]);
    final repository = HabitsRepository(habitsApi: api);
    var now = DateTime.utc(2025, 1, 6, 9, 55);
    final early = HabitDetailBloc(
      habitsRepository: repository,
      localUserDataRepository: profile,
      habitModel: habit,
      clock: () => now,
    )..add(const HabitCompletionToggled(dayIndex: 0, isCompleted: true));
    await early.close();
    expect(api.items.single.checkedDays.single, isFalse);

    now = DateTime.utc(2025, 1, 6, 10);
    final available = HabitDetailBloc(
      habitsRepository: repository,
      localUserDataRepository: profile,
      habitModel: api.items.single,
      clock: () => now,
    )..add(const HabitCompletionToggled(dayIndex: 0, isCompleted: true));
    await available.stream.firstWhere((state) => state.checkedDays.single);
    await available.close();
    expect(api.items.single.checkedDays.single, isTrue);
    expect(
      HabitOccurrence.fromJson(api.items.single.occurrences.single).completedAt,
      DateTime.utc(2025, 1, 6, 10),
    );
    expect(profile.getUserDataDirect().completed, 1);
    expect(profile.getUserDataDirect().taskCompleted, 2);
    expect(profile.getUserDataDirect().totalFocus, 3);
  });

  test('editing preserves elapsed occurrence history and changes future time',
      () async {
    SharedPreferences.setMockInitialValues({
      LocalUserDataRepository.kUserDataKey: json.encode(
        const UserData(
          userId: 'u1',
          email: 'u@example.test',
          name: 'User',
          habitStreak: 1,
          taskCompleted: 0,
          totalFocus: 0,
          missed: 0,
          completed: 1,
          streakLeft: 1,
        ).toJson(),
      ),
    });
    final preferences = await SharedPreferences.getInstance();
    final profile = LocalUserDataRepository(sharedPreferences: preferences);
    final first = HabitOccurrence(
      id: '31:1',
      dayNumber: 1,
      scheduledAt: DateTime.utc(2025, 1, 6, 10),
      completedAt: DateTime.utc(2025, 1, 6, 10, 3),
    );
    final second = HabitOccurrence(
      id: '31:2',
      dayNumber: 2,
      scheduledAt: DateTime.utc(2025, 1, 8, 10),
    );
    final habit = HabitModel(
      habitId: 31,
      iconImg: '',
      title: 'Read',
      goals: '',
      timeOfDay: DateTime(2025, 1, 6, 10),
      durationDays: 2,
      missed: 0,
      streak: 1,
      streakLeft: 1,
      dayList: const [1, 3],
      checkedDays: const [true, false],
      openDays: const [true, false],
      occurrences: [first.toJson(), second.toJson()],
      scheduleVersion: 1,
    );
    final api = _MemoryHabitsApi([habit]);
    final repository = HabitsRepository(habitsApi: api);
    final edit = EditHabitCubit(
      habitsRepository: repository,
      localUserDataRepository: profile,
      habitModel: habit,
      scheduleEngine: HabitScheduleEngine(
        clock: () => DateTime.utc(2025, 1, 6, 11),
      ),
    )
      ..timeChanged(DateTime(2025, 1, 6, 12))
      ..durationChanged(3);

    await edit.saveHabit();
    final saved = api.items.single;
    final preserved = HabitOccurrence.fromJson(saved.occurrences.first);
    expect(preserved.id, first.id);
    expect(preserved.scheduledAt, first.scheduledAt);
    expect(preserved.completedAt, first.completedAt);
    expect(saved.checkedDays.first, isTrue);
    expect(saved.occurrences, hasLength(3));
    expect(
      HabitOccurrence.fromJson(saved.occurrences[1]).scheduledAt,
      DateTime.utc(2025, 1, 6, 12),
    );
    expect(profile.getUserDataDirect().totalFocus, 0);
    await edit.close();
  });

  test('deletion and undo restore occurrence history and profile totals',
      () async {
    SharedPreferences.setMockInitialValues({
      LocalUserDataRepository.kUserDataKey: json.encode(
        const UserData(
          userId: 'u1',
          email: 'u@example.test',
          name: 'User',
          habitStreak: 1,
          taskCompleted: 6,
          totalFocus: 7.5,
          missed: 1,
          completed: 1,
          streakLeft: 1,
        ).toJson(),
      ),
    });
    final preferences = await SharedPreferences.getInstance();
    final profile = LocalUserDataRepository(sharedPreferences: preferences);
    final occurrence = HabitOccurrence(
      id: '55:1',
      dayNumber: 1,
      scheduledAt: DateTime.utc(2025, 1, 6, 10),
      completedAt: DateTime.utc(2025, 1, 6, 10),
    );
    final habit = HabitModel(
      habitId: 55,
      iconImg: '',
      title: 'Walk',
      goals: '',
      timeOfDay: DateTime(2025, 1, 6, 10),
      durationDays: 2,
      missed: 1,
      streak: 1,
      streakLeft: 1,
      dayList: const [1],
      checkedDays: const [true, false],
      openDays: const [true, true],
      occurrences: [occurrence.toJson()],
      scheduleVersion: 1,
      legacyMissed: 1,
    );
    final api = _MemoryHabitsApi([habit]);
    final repository = HabitsRepository(habitsApi: api);
    final bloc = HabitsOverviewBloc(
      habitsRepository: repository,
      localUserDataRepository: profile,
    )..add(HabitsOverviewHabitDeleted(habit));
    await profile
        .getUserData()
        .firstWhere((user) => user.completed == 0 && user.missed == 0);
    expect(api.items, isEmpty);
    expect(profile.getUserDataDirect().completed, 0);
    expect(profile.getUserDataDirect().missed, 0);
    expect(profile.getUserDataDirect().taskCompleted, 6);
    expect(profile.getUserDataDirect().totalFocus, 7.5);

    bloc.add(const HabitsOverviewUndoDeletionRequested());
    await profile
        .getUserData()
        .firstWhere((user) => user.completed == 1 && user.missed == 1);
    await bloc.close();
    expect(api.items.single.occurrences, [occurrence.toJson()]);
    expect(profile.getUserDataDirect().completed, 1);
    expect(profile.getUserDataDirect().missed, 1);
    expect(profile.getUserDataDirect().taskCompleted, 6);
    expect(profile.getUserDataDirect().totalFocus, 7.5);
  });
}
