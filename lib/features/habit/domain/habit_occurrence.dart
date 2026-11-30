import 'package:timezone/timezone.dart' as tz;

enum HabitOccurrenceStatus { locked, available, completed, missed }

class HabitOccurrence {
  factory HabitOccurrence.fromJson(Map<String, dynamic> json) =>
      HabitOccurrence(
        id: json['id'] as String,
        dayNumber: json['dayNumber'] as int,
        scheduledAt: DateTime.parse(json['scheduledAt'] as String),
        timeZoneName: json['timeZoneName'] as String?,
        completedAt: json['completedAt'] == null
            ? null
            : DateTime.parse(json['completedAt'] as String),
      );
  const HabitOccurrence({
    required this.id,
    required this.dayNumber,
    required this.scheduledAt,
    this.completedAt,
    this.timeZoneName,
  });

  final String id;
  final int dayNumber;
  final DateTime scheduledAt;
  final DateTime? completedAt;
  final String? timeZoneName;

  DateTime reminderAt() => scheduledAt.subtract(const Duration(minutes: 5));

  DateTime endOfScheduledDay(tz.Location location) {
    final scheduleLocation = _scheduleLocation(location);
    final local = tz.TZDateTime.from(scheduledAt, scheduleLocation);
    return tz.TZDateTime(
      scheduleLocation,
      local.year,
      local.month,
      local.day + 1,
    );
  }

  HabitOccurrenceStatus statusAt(DateTime now, tz.Location location) {
    if (completedAt != null) return HabitOccurrenceStatus.completed;
    if (now.isBefore(scheduledAt)) return HabitOccurrenceStatus.locked;
    if (!now.isBefore(endOfScheduledDay(location))) {
      return HabitOccurrenceStatus.missed;
    }
    return HabitOccurrenceStatus.available;
  }

  tz.Location _scheduleLocation(tz.Location fallback) {
    final name = timeZoneName;
    if (name == null || name.isEmpty) return fallback;
    try {
      return tz.getLocation(name);
    } on Object {
      return fallback;
    }
  }

  HabitOccurrence copyWith({
    DateTime? completedAt,
    bool clearCompletion = false,
  }) =>
      HabitOccurrence(
        id: id,
        dayNumber: dayNumber,
        scheduledAt: scheduledAt,
        completedAt: clearCompletion ? null : (completedAt ?? this.completedAt),
        timeZoneName: timeZoneName,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'dayNumber': dayNumber,
        'scheduledAt': scheduledAt.toUtc().toIso8601String(),
        if (timeZoneName == null && scheduledAt is tz.TZDateTime)
          'timeZoneName': (scheduledAt as tz.TZDateTime).location.name,
        if (timeZoneName != null) 'timeZoneName': timeZoneName,
        if (completedAt != null)
          'completedAt': completedAt!.toUtc().toIso8601String(),
      };
}
