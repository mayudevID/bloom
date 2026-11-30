import 'package:timezone/timezone.dart' as tz;

import 'habit_occurrence.dart';

/// Pure finite weekly scheduler. A nonexistent DST wall time is normalized by
/// timezone's TZDateTime constructor to the first valid local time after the
/// gap; an ambiguous wall time uses the earlier, pre-transition offset.
class HabitScheduleEngine {
  const HabitScheduleEngine({DateTime Function()? clock}) : _clock = clock;

  final DateTime Function()? _clock;

  DateTime get now => (_clock ?? (() => DateTime.now()))();

  List<HabitOccurrence> generate({
    required int habitId,
    required DateTime startReference,
    required int duration,
    required Iterable<int> weekdays,
    required int hour,
    required int minute,
    required tz.Location location,
  }) {
    if (duration < 1 || duration > 100) {
      throw ArgumentError.value(
        duration,
        'duration',
        'Must be between 1 and 100.',
      );
    }
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
      throw ArgumentError('Invalid local time.');
    }
    final selected = weekdays.toSet().toList()..sort();
    if (selected.isEmpty || selected.any((day) => day < 1 || day > 7)) {
      throw ArgumentError.value(
        weekdays,
        'weekdays',
        'Select weekdays 1 through 7.',
      );
    }

    final start = tz.TZDateTime.from(startReference, location);
    final occurrences = <HabitOccurrence>[];
    var candidateDate =
        tz.TZDateTime(location, start.year, start.month, start.day);
    while (occurrences.length < duration) {
      if (selected.contains(candidateDate.weekday)) {
        final scheduled = tz.TZDateTime(
          location,
          candidateDate.year,
          candidateDate.month,
          candidateDate.day,
          hour,
          minute,
        );
        if (!scheduled.isBefore(start)) {
          final dayNumber = occurrences.length + 1;
          occurrences.add(
            HabitOccurrence(
              id: '$habitId:$dayNumber',
              dayNumber: dayNumber,
              scheduledAt: scheduled,
            ),
          );
        }
      }
      candidateDate = tz.TZDateTime(
        location,
        candidateDate.year,
        candidateDate.month,
        candidateDate.day + 1,
      );
    }
    return List.unmodifiable(occurrences);
  }

  HabitOccurrence? nextUpcoming(
    Iterable<HabitOccurrence> occurrences,
    DateTime now,
  ) {
    for (final occurrence in occurrences) {
      if (occurrence.scheduledAt.isAfter(now)) return occurrence;
    }
    return null;
  }

  bool isEnded(Iterable<HabitOccurrence> occurrences, DateTime now) =>
      occurrences.isNotEmpty && !occurrences.last.scheduledAt.isAfter(now);
}
