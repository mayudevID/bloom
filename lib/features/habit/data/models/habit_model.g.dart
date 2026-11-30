// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'habit_model.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

HabitModel _$HabitModelFromJson(Map<String, dynamic> json) => HabitModel(
      habitId: (json['habitId'] as num).toInt(),
      iconImg: json['iconImg'] as String,
      title: json['title'] as String,
      goals: json['goals'] as String,
      timeOfDay: DateTime.parse(json['timeOfDay'] as String),
      durationDays: (json['durationDays'] as num).toInt(),
      missed: (json['missed'] as num).toInt(),
      streak: (json['streak'] as num).toInt(),
      streakLeft: (json['streakLeft'] as num).toInt(),
      dayList: (json['dayList'] as List<dynamic>)
          .map((e) => (e as num).toInt())
          .toList(),
      checkedDays:
          (json['checkedDays'] as List<dynamic>).map((e) => e as bool).toList(),
      openDays:
          (json['openDays'] as List<dynamic>).map((e) => e as bool).toList(),
      occurrences: (json['occurrences'] as List<dynamic>?)
              ?.map((e) => e as Map<String, dynamic>)
              .toList() ??
          const [],
      scheduleVersion: (json['scheduleVersion'] as num?)?.toInt() ?? 0,
      legacyMissed: (json['legacyMissed'] as num?)?.toInt() ?? 0,
    );

Map<String, dynamic> _$HabitModelToJson(HabitModel instance) =>
    <String, dynamic>{
      'habitId': instance.habitId,
      'iconImg': instance.iconImg,
      'title': instance.title,
      'goals': instance.goals,
      'timeOfDay': instance.timeOfDay.toIso8601String(),
      'durationDays': instance.durationDays,
      'missed': instance.missed,
      'streak': instance.streak,
      'streakLeft': instance.streakLeft,
      'dayList': instance.dayList,
      'checkedDays': instance.checkedDays,
      'openDays': instance.openDays,
      'occurrences': instance.occurrences,
      'scheduleVersion': instance.scheduleVersion,
      'legacyMissed': instance.legacyMissed,
    };
