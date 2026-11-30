import 'package:json_annotation/json_annotation.dart';
part 'habit_model.g.dart';

@JsonSerializable()
class HabitModel {
  HabitModel({
    required this.habitId,
    required this.iconImg,
    required this.title,
    required this.goals,
    required this.timeOfDay,
    required this.durationDays,
    required this.missed,
    required this.streak,
    required this.streakLeft,
    required List<int> dayList,
    required List<bool> checkedDays,
    required List<bool> openDays,
    List<Map<String, dynamic>> occurrences = const [],
    this.scheduleVersion = 0,
    this.legacyMissed = 0,
  })  : dayList = List.unmodifiable(dayList),
        checkedDays = List.unmodifiable(checkedDays),
        openDays = List.unmodifiable(openDays),
        occurrences = List.unmodifiable(
          occurrences
              .map((record) => Map<String, dynamic>.unmodifiable(record)),
        );

  factory HabitModel.fromJson(Map<String, dynamic> json) =>
      _$HabitModelFromJson(_normalizeLegacyJson(json));
  final int habitId;
  final String iconImg;
  final String title;
  final String goals;
  final DateTime timeOfDay;
  final int durationDays;
  final int missed;
  final int streak;
  final int streakLeft;
  final List<int> dayList;
  final List<bool> checkedDays;
  final List<bool> openDays;
  final List<Map<String, dynamic>> occurrences;
  final int scheduleVersion;
  final int legacyMissed;

  HabitModel copyWith({
    int? habitId,
    String? iconImg,
    String? title,
    String? goals,
    DateTime? timeOfDay,
    int? durationDays,
    int? missed,
    int? streak,
    int? streakLeft,
    List<int>? dayList,
    List<bool>? checkedDays,
    List<bool>? openDays,
    List<Map<String, dynamic>>? occurrences,
    int? scheduleVersion,
    int? legacyMissed,
  }) {
    return HabitModel(
      habitId: habitId ?? this.habitId,
      iconImg: iconImg ?? this.iconImg,
      title: title ?? this.title,
      goals: goals ?? this.goals,
      timeOfDay: timeOfDay ?? this.timeOfDay,
      durationDays: durationDays ?? this.durationDays,
      missed: missed ?? this.missed,
      streak: streak ?? this.streak,
      streakLeft: streakLeft ?? this.streakLeft,
      dayList: dayList ?? this.dayList,
      checkedDays: checkedDays ?? this.checkedDays,
      openDays: openDays ?? this.openDays,
      occurrences: occurrences ?? this.occurrences,
      scheduleVersion: scheduleVersion ?? this.scheduleVersion,
      legacyMissed: legacyMissed ?? this.legacyMissed,
    );
  }

  Map<String, dynamic> toJson() => _$HabitModelToJson(this);
}

Map<String, dynamic> _normalizeLegacyJson(Map<String, dynamic> source) {
  int integer(String key, {int fallback = 0}) {
    final value = source[key];
    return value is num ? value.toInt() : fallback;
  }

  List<bool> bools(String key, int length) {
    final raw = source[key];
    final values =
        raw is List ? raw.map((value) => value == true).toList() : <bool>[];
    return [
      ...values.take(length),
      ...List<bool>.filled(
        length > values.length ? length - values.length : 0,
        false,
      ),
    ];
  }

  final duration = integer('durationDays', fallback: 1).clamp(1, 100).toInt();
  final rawTime = source['timeOfDay'];
  DateTime time;
  try {
    time = DateTime.parse(rawTime as String);
  } on Object {
    // Missing legacy schedule timestamps stay unknown; this is only a safe
    // wall-clock default for future occurrences generated after migration.
    time = DateTime(2000);
  }
  final rawWeekdays = source['dayList'];
  final weekdays = rawWeekdays is List
      ? (rawWeekdays
          .whereType<num>()
          .map((value) => value.toInt())
          .where((value) => value >= 1 && value <= 7)
          .toSet()
          .toList()
        ..sort())
      : <int>[];
  final rawOccurrences = source['occurrences'];
  final occurrences = rawOccurrences is List
      ? rawOccurrences
          .whereType<Map>()
          .map((value) => Map<String, dynamic>.from(value))
          .where((record) {
          try {
            return record['id'] is String &&
                record['dayNumber'] is num &&
                DateTime.parse(record['scheduledAt'] as String).year > 1 &&
                (record['completedAt'] == null ||
                    record['completedAt'] is String);
          } on Object {
            return false;
          }
        }).toList()
      : <Map<String, dynamic>>[];

  return <String, dynamic>{
    ...source,
    'habitId': integer('habitId'),
    'iconImg': source['iconImg'] is String ? source['iconImg'] : '',
    'title': source['title'] is String ? source['title'] : '',
    'goals': source['goals'] is String ? source['goals'] : '',
    'timeOfDay': time.toIso8601String(),
    'durationDays': duration,
    'missed': integer('missed').clamp(0, 1 << 31).toInt(),
    'streak': integer('streak').clamp(0, duration).toInt(),
    'streakLeft':
        integer('streakLeft', fallback: duration).clamp(0, duration).toInt(),
    'dayList': weekdays,
    'checkedDays': bools('checkedDays', duration),
    'openDays': bools('openDays', duration),
    'occurrences': occurrences,
    'scheduleVersion': integer('scheduleVersion').clamp(0, 1).toInt(),
    'legacyMissed': integer('legacyMissed').clamp(0, 1 << 31).toInt(),
  };
}
