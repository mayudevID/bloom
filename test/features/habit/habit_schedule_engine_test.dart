import 'package:bloom/features/habit/domain/habit_occurrence.dart';
import 'package:bloom/features/habit/domain/habit_schedule_engine.dart';
import 'package:bloom/features/habit/domain/habit_reminder_planner.dart';
import 'package:bloom/features/habit/data/models/habit_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

void expectSameInstant(DateTime actual, DateTime expected) {
  expect(actual.millisecondsSinceEpoch, expected.millisecondsSinceEpoch);
}

void main() {
  late HabitScheduleEngine engine;
  late tz.Location utc;

  setUpAll(() {
    tz_data.initializeTimeZones();
    utc = tz.UTC;
  });

  setUp(() {
    engine = HabitScheduleEngine(clock: () => DateTime.utc(2025, 1, 6, 9));
  });

  List<HabitOccurrence> generate({
    int duration = 1,
    DateTime? start,
    List<int> weekdays = const [1],
    int hour = 10,
    int minute = 0,
    tz.Location? location,
  }) =>
      engine.generate(
        habitId: 42,
        startReference: start ?? DateTime.utc(2025, 1, 6, 9),
        duration: duration,
        weekdays: weekdays,
        hour: hour,
        minute: minute,
        location: location ?? utc,
      );

  test('generates exactly 1, 30, and 100 occurrences', () {
    expect(generate().length, 1);
    expect(generate(duration: 30, weekdays: [1, 3, 5]).length, 30);
    expect(
      generate(duration: 100, weekdays: List.generate(7, (i) => i + 1)).length,
      100,
    );
  });

  test('normalizes duplicate weekdays and honors Monday Wednesday Friday', () {
    final occurrences = generate(duration: 30, weekdays: [5, 1, 3, 3]);
    expect(
      occurrences.map((e) => e.scheduledAt.weekday).toList().take(6),
      [1, 3, 5, 1, 3, 5],
    );
    expect(
      occurrences.map((e) => e.dayNumber).toList(),
      List.generate(30, (i) => i + 1),
    );
  });

  test('IDs are stable, unique, and chronological', () {
    final occurrences =
        generate(duration: 100, weekdays: [1, 2, 3, 4, 5, 6, 7]);
    expect(occurrences.map((e) => e.id).toSet().length, 100);
    expect(occurrences.first.id, '42:1');
    for (var i = 1; i < occurrences.length; i++) {
      expect(
        occurrences[i].scheduledAt.isAfter(occurrences[i - 1].scheduledAt),
        isTrue,
      );
    }
  });

  test('rejects invalid duration and weekday selections', () {
    expect(() => generate(duration: 0), throwsArgumentError);
    expect(() => generate(duration: 101), throwsArgumentError);
    expect(() => generate(weekdays: []), throwsArgumentError);
    expect(() => generate(weekdays: [0]), throwsArgumentError);
    expect(() => generate(weekdays: [8]), throwsArgumentError);
  });

  test('creation before, exactly at, and after configured local time', () {
    expectSameInstant(
      generate(start: DateTime.utc(2025, 1, 6, 9)).first.scheduledAt,
      DateTime.utc(2025, 1, 6, 10),
    );
    expectSameInstant(
      generate(start: DateTime.utc(2025, 1, 6, 10)).first.scheduledAt,
      DateTime.utc(2025, 1, 6, 10),
    );
    expectSameInstant(
      generate(start: DateTime.utc(2025, 1, 6, 10, 1)).first.scheduledAt,
      DateTime.utc(2025, 1, 13, 10),
    );
  });

  test('calendar arithmetic crosses month, year, leap day, and midnight', () {
    expectSameInstant(
      generate(start: DateTime.utc(2025, 1, 31, 12), weekdays: [5])
          .first
          .scheduledAt,
      DateTime.utc(2025, 2, 7, 10),
    );
    expectSameInstant(
      generate(start: DateTime.utc(2025, 12, 31, 12), weekdays: [3])
          .first
          .scheduledAt,
      DateTime.utc(2026, 1, 7, 10),
    );
    expectSameInstant(
      generate(start: DateTime.utc(2024, 2, 28, 12), weekdays: [4])
          .first
          .scheduledAt,
      DateTime.utc(2024, 2, 29, 10),
    );
    final midnight = generate(
      start: DateTime.utc(2025, 1, 6),
      weekdays: [1],
      hour: 0,
      minute: 2,
    ).first;
    expectSameInstant(midnight.scheduledAt, DateTime.utc(2025, 1, 6, 0, 2));
    expectSameInstant(midnight.reminderAt(), DateTime.utc(2025, 1, 5, 23, 57));
  });

  test('uses timezone local wall time and deterministic DST rules', () {
    final newYork = tz.getLocation('America/New_York');
    final spring = generate(
      start: DateTime.utc(2024, 3, 10, 6),
      weekdays: [7],
      hour: 2,
      minute: 30,
      location: newYork,
    ).first.scheduledAt;
    final springLocal = tz.TZDateTime.from(spring, newYork);
    expect([springLocal.hour, springLocal.minute], [3, 30]);

    final fall = generate(
      start: DateTime.utc(2024, 11, 3, 4),
      weekdays: [7],
      hour: 1,
      minute: 30,
      location: newYork,
    ).first.scheduledAt;
    expectSameInstant(fall, DateTime.utc(2024, 11, 3, 5, 30));
  });

  test('determines next occurrence and finite schedule end', () {
    final occurrences = generate(duration: 2, weekdays: [1]);
    expect(
      engine.nextUpcoming(occurrences, DateTime.utc(2025, 1, 6, 9)),
      occurrences.first,
    );
    expect(engine.isEnded(occurrences, DateTime.utc(2025, 1, 6, 10)), isFalse);
    expect(engine.isEnded(occurrences, DateTime.utc(2025, 1, 13, 10)), isTrue);
    expect(engine.nextUpcoming(occurrences, DateTime.utc(2025, 1, 14)), isNull);
  });

  test(
      'occurrence eligibility ignores its reminder time and misses after local day',
      () {
    final occurrence = generate().first;
    expect(
      occurrence.statusAt(DateTime.utc(2025, 1, 6, 9, 55), utc),
      HabitOccurrenceStatus.locked,
    );
    expect(
      occurrence.statusAt(DateTime.utc(2025, 1, 6, 9, 59), utc),
      HabitOccurrenceStatus.locked,
    );
    expect(
      occurrence.statusAt(DateTime.utc(2025, 1, 6, 10), utc),
      HabitOccurrenceStatus.available,
    );
    expect(
      occurrence.statusAt(DateTime.utc(2025, 1, 7), utc),
      HabitOccurrenceStatus.missed,
    );
    expect(
      occurrence
          .copyWith(completedAt: DateTime.utc(2025, 1, 7))
          .statusAt(DateTime.utc(2025, 1, 8), utc),
      HabitOccurrenceStatus.completed,
    );
  });
  test(
      'reminder plan is five minutes early, finite, ordered, and capacity bounded',
      () {
    final schedule = generate(duration: 3, weekdays: [1, 3, 5]);
    final habit = HabitModel(
      habitId: 42,
      iconImg: '',
      title: 'Read',
      goals: '',
      timeOfDay: DateTime.utc(2025, 1, 6, 10),
      durationDays: 3,
      missed: 0,
      streak: 0,
      streakLeft: 3,
      dayList: const [1, 3, 5],
      checkedDays: List.filled(3, false),
      openDays: List.filled(3, false),
      occurrences: schedule.map((item) => item.toJson()).toList(),
      scheduleVersion: 1,
    );
    const planner = HabitReminderPlanner();
    final reminders = planner.plan(
      habits: [habit],
      now: DateTime.utc(2025, 1, 6, 9, 54),
      capacity: 2,
    );
    expect(reminders.length, 2);
    expectSameInstant(
      reminders.first.reminderAt,
      DateTime.utc(2025, 1, 6, 9, 55),
    );
    expect(
      reminders.first.isImmediateAt(DateTime.utc(2025, 1, 6, 9, 54)),
      isFalse,
    );
    expect(
      reminders.first.isImmediateAt(DateTime.utc(2025, 1, 6, 9, 56)),
      isTrue,
    );
    expect(
      planner.plan(
        habits: [habit],
        now: DateTime.utc(2025, 1, 6, 10),
        capacity: 10,
      ).length,
      2,
    );
    expect(
      planner
          .plan(habits: [habit], now: DateTime.utc(2025, 1, 20), capacity: 10),
      isEmpty,
    );
  });

  test('notification identifier allocation is stable and avoids collisions',
      () {
    const allocator = HabitNotificationIdAllocator();
    final allocations = <String, int>{};
    final first = allocator.allocate(
      key: '1:1',
      allocations: allocations,
      occupied: {2100000000},
    );
    allocations['1:1'] = first;
    expect(first, 2100000001);
    expect(
      allocator.allocate(key: '1:1', allocations: allocations, occupied: {}),
      first,
    );
    final second = allocator.allocate(
      key: '2:1',
      allocations: allocations,
      occupied: {first},
    );
    expect(second, isNot(first));
  });

  test('legacy JSON migration normalizes malformed counters and arrays', () {
    final habit = HabitModel.fromJson({
      'habitId': 8,
      'iconImg': 'icon',
      'title': 'Legacy',
      'goals': '',
      'timeOfDay': '2025-01-06T10:00:00.000',
      'durationDays': 4,
      'missed': -1,
      'streak': 90,
      'streakLeft': 99,
      'dayList': [1, 1, 8, 0],
      'checkedDays': [true, false],
      'openDays': [true],
    });
    expect(habit.dayList, [1]);
    expect(habit.checkedDays, [true, false, false, false]);
    expect(habit.openDays, [true, false, false, false]);
    expect(habit.missed, 0);
    expect(habit.streak, 4);
    expect(habit.streakLeft, 4);
    expect(habit.scheduleVersion, 0);
  });
}
