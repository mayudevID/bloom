import 'dart:convert';

import '../../features/habit/data/models/habit_model.dart';
import '../../features/habit/domain/habit_occurrence.dart';
import '../../features/pomodoro/data/models/pomodoro_model.dart';
import '../../features/todolist/data/models/task_model.dart';

Map<String, Object?> taskToRow(String userId, TaskModel task) => {
      'user_id': userId,
      'task_id': task.taskId,
      'title': task.title,
      'description': task.description,
      'date_time_ms': task.dateTime.toUtc().millisecondsSinceEpoch,
      'date_time_iso': task.dateTime.toIso8601String(),
      'tags': task.tags,
      'is_repeat': task.isRepeat ? 1 : 0,
      'is_time': task.isTime ? 1 : 0,
      'is_checked': task.isChecked ? 1 : 0,
    };

TaskModel taskFromRow(Map<String, Object?> row) => TaskModel(
      taskId: row['task_id']! as int,
      title: row['title']! as String,
      description: row['description']! as String,
      dateTime: DateTime.parse(row['date_time_iso']! as String),
      tags: row['tags']! as String,
      isRepeat: row['is_repeat'] == 1,
      isTime: row['is_time'] == 1,
      isChecked: row['is_checked'] == 1,
    );

Map<String, Object?> pomodoroToRow(String userId, PomodoroModel value) => {
      'user_id': userId,
      'pomodoro_id': value.pomodoroId,
      'title': value.title,
      'session_count': value.session,
      'duration_minutes': value.durationMinutes,
    };

PomodoroModel pomodoroFromRow(Map<String, Object?> row) => PomodoroModel(
      pomodoroId: row['pomodoro_id']! as int,
      title: row['title']! as String,
      session: row['session_count']! as int,
      durationMinutes: row['duration_minutes']! as int,
    );

String _timeOfDay(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

Map<String, Object?> habitToRow(String userId, HabitModel value) => {
      'user_id': userId,
      'habit_id': value.habitId,
      'icon_img': value.iconImg,
      'title': value.title,
      'goals': value.goals,
      'time_of_day_local': _timeOfDay(value.timeOfDay),
      'legacy_time_of_day_iso': value.timeOfDay.toIso8601String(),
      'duration_occurrences': value.durationDays,
      'day_list_json': jsonEncode(value.dayList),
      'checked_days_json': jsonEncode(value.checkedDays),
      'open_days_json': jsonEncode(value.openDays),
      'missed': value.missed,
      'streak': value.streak,
      'streak_left': value.streakLeft,
      'schedule_version': value.scheduleVersion,
      'legacy_missed': value.legacyMissed,
      'occurrences_order_json':
          jsonEncode(value.occurrences.map((e) => e['id']).toList()),
    };

Map<String, Object?> occurrenceToRow(
  String userId,
  int habitId,
  Map<String, dynamic> occurrence, {
  bool? legacyChecked,
  bool? legacyOpen,
}) {
  final scheduled = occurrence['scheduledAt'] is String
      ? DateTime.parse(occurrence['scheduledAt'] as String)
      : null;
  final completed = occurrence['completedAt'] is String
      ? DateTime.parse(occurrence['completedAt'] as String)
      : null;
  return {
    'user_id': userId,
    'occurrence_id': occurrence['id'] as String,
    'habit_id': habitId,
    'day_number': (occurrence['dayNumber'] as num).toInt(),
    'scheduled_at_ms': scheduled?.toUtc().millisecondsSinceEpoch,
    'scheduled_at_iso': scheduled?.toIso8601String(),
    'time_zone_name': occurrence['timeZoneName'] as String?,
    'completed_at_ms': completed?.toUtc().millisecondsSinceEpoch,
    'completed_at_iso': completed?.toIso8601String(),
    'legacy_checked': legacyChecked == null ? null : (legacyChecked ? 1 : 0),
    'legacy_open': legacyOpen == null ? null : (legacyOpen ? 1 : 0),
    'payload_json': jsonEncode(occurrence),
  };
}

HabitModel habitFromRow(
  Map<String, Object?> row,
  List<Map<String, Object?>> occurrenceRows,
) {
  final ordered = occurrenceRows.toList();
  final occurrenceOrder =
      (jsonDecode(row['occurrences_order_json']! as String) as List)
          .cast<String>();
  final rank = <String, int>{
    for (var i = 0; i < occurrenceOrder.length; i++) occurrenceOrder[i]: i,
  };
  ordered.sort(
    (a, b) => (rank[a['occurrence_id']] ?? 1 << 30)
        .compareTo(rank[b['occurrence_id']] ?? 1 << 30),
  );
  final duration = row['duration_occurrences']! as int;
  final checkedDays = (jsonDecode(row['checked_days_json']! as String) as List)
      .cast<bool>()
      .toList();
  final openDays = (jsonDecode(row['open_days_json']! as String) as List)
      .cast<bool>()
      .toList();
  while (checkedDays.length < duration) {
    checkedDays.add(false);
  }
  while (openDays.length < duration) {
    openDays.add(false);
  }
  for (final item in ordered) {
    final dayNumber = item['day_number']! as int;
    final index = dayNumber - 1;
    if (index < 0 || index >= duration) continue;
    final completedAt = item['completed_at_iso'];
    final legacyChecked = item['legacy_checked'];
    if (completedAt is String) {
      checkedDays[index] = true;
    } else if (legacyChecked is int) {
      checkedDays[index] = legacyChecked == 1;
    } else if ((row['schedule_version']! as int) > 0) {
      // For normalized schedules, absence of relational completion is authoritative.
      checkedDays[index] = false;
    }
    final legacyOpen = item['legacy_open'];
    if (legacyOpen is int) openDays[index] = legacyOpen == 1;
  }
  return HabitModel(
    habitId: row['habit_id']! as int,
    iconImg: row['icon_img']! as String,
    title: row['title']! as String,
    goals: row['goals']! as String,
    timeOfDay: DateTime.parse(row['legacy_time_of_day_iso']! as String),
    durationDays: duration,
    missed: row['missed']! as int,
    streak: row['streak']! as int,
    streakLeft: row['streak_left']! as int,
    dayList: (jsonDecode(row['day_list_json']! as String) as List).cast<int>(),
    checkedDays: checkedDays.take(duration).toList(growable: false),
    openDays: openDays.take(duration).toList(growable: false),
    occurrences: [
      for (final item in ordered) _occurrenceFromRow(item),
    ],
    scheduleVersion: row['schedule_version']! as int,
    legacyMissed: row['legacy_missed']! as int,
  );
}

Map<String, dynamic> _occurrenceFromRow(Map<String, Object?> row) {
  final occurrence = Map<String, dynamic>.from(
    jsonDecode(row['payload_json']! as String) as Map,
  );
  occurrence['id'] = row['occurrence_id'];
  occurrence['dayNumber'] = row['day_number'];
  final scheduledAt = row['scheduled_at_iso'];
  if (scheduledAt is String) {
    occurrence['scheduledAt'] = scheduledAt;
  } else {
    occurrence.remove('scheduledAt');
  }
  final completedAt = row['completed_at_iso'];
  if (completedAt is String) {
    occurrence['completedAt'] = completedAt;
  } else {
    occurrence.remove('completedAt');
  }
  final zone = row['time_zone_name'];
  if (zone is String) {
    occurrence['timeZoneName'] = zone;
  } else {
    occurrence.remove('timeZoneName');
  }
  return occurrence;
}

HabitOccurrence occurrenceFromRow(Map<String, Object?> row) =>
    HabitOccurrence.fromJson(
      Map<String, dynamic>.from(
        jsonDecode(row['payload_json']! as String) as Map,
      ),
    );
