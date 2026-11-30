import '../data/models/habit_model.dart';
import 'habit_occurrence.dart';

class HabitReminder {
  const HabitReminder({
    required this.habit,
    required this.occurrence,
  });

  final HabitModel habit;
  final HabitOccurrence occurrence;

  DateTime get reminderAt => occurrence.reminderAt();
  bool isImmediateAt(DateTime now) =>
      !reminderAt.isAfter(now) && occurrence.scheduledAt.isAfter(now);
}

class HabitReminderPlanner {
  const HabitReminderPlanner();

  List<HabitReminder> plan({
    required Iterable<HabitModel> habits,
    required DateTime now,
    required int capacity,
  }) {
    if (capacity <= 0) return const [];
    final reminders = <HabitReminder>[];
    for (final habit in habits) {
      for (final record in habit.occurrences) {
        final occurrence = HabitOccurrence.fromJson(record);
        if (occurrence.scheduledAt.isAfter(now)) {
          reminders.add(HabitReminder(habit: habit, occurrence: occurrence));
        }
      }
    }
    reminders.sort((a, b) => a.reminderAt.compareTo(b.reminderAt));
    return List.unmodifiable(reminders.take(capacity));
  }
}

/// Allocates monotonically within a reserved range and checks pending IDs plus
/// persisted allocations before returning an ID.
class HabitNotificationIdAllocator {
  const HabitNotificationIdAllocator({
    this.first = 2100000000,
    this.last = 2147483647,
  });

  final int first;
  final int last;

  int allocate({
    required String key,
    required Map<String, int> allocations,
    required Set<int> occupied,
  }) {
    final existing = allocations[key];
    if (existing != null && !occupied.contains(existing)) return existing;
    var candidate = first;
    for (final used in allocations.values) {
      if (used >= candidate && used < last) candidate = used + 1;
    }
    var attempts = 0;
    while (occupied.contains(candidate) ||
        allocations.values.contains(candidate)) {
      candidate++;
      if (candidate >= last) candidate = first;
      attempts++;
      if (attempts > last - first) {
        throw StateError('Habit notification identifier range exhausted.');
      }
    }
    return candidate;
  }
}
