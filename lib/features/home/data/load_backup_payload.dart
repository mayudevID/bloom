import 'dart:convert';

import '../../habit/data/models/habit_model.dart';
import '../../pomodoro/data/models/pomodoro_model.dart';
import '../../todolist/data/models/task_model.dart';

/// The existing Firestore backup payload has three optional JSON string fields.
/// A missing field is preserved during restore; an invalid field blocks the
/// entire restore before any local collection is changed.
class LoadBackupPayload {
  const LoadBackupPayload({
    this.todos,
    this.habits,
    this.pomodoros,
  });

  factory LoadBackupPayload.fromFirestore(Map<String, dynamic> data) {
    final todos = _decodeCollection<TaskModel>(
      data['todosData'],
      'todosData',
      _task,
    );
    final habits = _decodeCollection<HabitModel>(
      data['habitsData'],
      'habitsData',
      _habit,
    );
    final pomodoros = _decodeCollection<PomodoroModel>(
      data['pomodorosData'],
      'pomodorosData',
      _pomodoro,
    );
    _requireUnique<TaskModel>(todos, (item) => item.taskId, 'todosData');
    _requireUnique<HabitModel>(habits, (item) => item.habitId, 'habitsData');
    _requireUnique<PomodoroModel>(
      pomodoros,
      (item) => item.pomodoroId,
      'pomodorosData',
    );
    return LoadBackupPayload(
      todos: todos,
      habits: habits,
      pomodoros: pomodoros,
    );
  }

  final List<TaskModel>? todos;
  final List<HabitModel>? habits;
  final List<PomodoroModel>? pomodoros;

  bool get hasRestorableCollections =>
      todos != null || habits != null || pomodoros != null;

  static List<T>? _decodeCollection<T>(
    Object? value,
    String field,
    T Function(Map<String, dynamic>) decode,
  ) {
    if (value == null) return null;
    if (value is! String) throw FormatException('Invalid backup field: $field');
    final Object? parsed;
    try {
      parsed = jsonDecode(value);
    } on FormatException {
      throw FormatException('Invalid backup JSON: $field');
    }
    if (parsed is! List) throw FormatException('Invalid backup list: $field');
    try {
      return parsed.map((item) {
        if (item is! Map) throw FormatException('Invalid record: $field');
        return decode(Map<String, dynamic>.from(item));
      }).toList(growable: false);
    } on Object catch (error) {
      if (error is FormatException) rethrow;
      throw FormatException('Invalid backup record: $field');
    }
  }

  static TaskModel _task(Map<String, dynamic> json) {
    if (json['taskId'] is! int ||
        (json['taskId'] as int) < 0 ||
        json['title'] is! String ||
        json['dateTime'] is! String ||
        json['description'] is! String ||
        json['tags'] is! String ||
        json['isRepeat'] is! bool ||
        json['isTime'] is! bool ||
        json['isChecked'] is! bool) {
      throw const FormatException('Invalid task record.');
    }
    DateTime.parse(json['dateTime'] as String);
    return TaskModel.fromJson(json);
  }

  static HabitModel _habit(Map<String, dynamic> json) {
    if (json['habitId'] is! int ||
        (json['habitId'] as int) < 0 ||
        json['durationDays'] is! int ||
        json['timeOfDay'] is! String ||
        json['iconImg'] is! String ||
        json['title'] is! String ||
        json['goals'] is! String ||
        json['dayList'] is! List ||
        json['checkedDays'] is! List ||
        json['openDays'] is! List) {
      throw const FormatException('Invalid habit record.');
    }
    final duration = json['durationDays'] as int;
    final checked = json['checkedDays'] as List;
    final opened = json['openDays'] as List;
    if (duration < 1 ||
        duration > 100 ||
        checked.length != duration ||
        opened.length != duration ||
        checked.any((item) => item is! bool) ||
        opened.any((item) => item is! bool)) {
      throw const FormatException('Invalid habit progress.');
    }
    DateTime.parse(json['timeOfDay'] as String);
    final weekdays = <int>{};
    for (final day in json['dayList'] as List) {
      if (day is! int || day < 1 || day > 7 || !weekdays.add(day)) {
        throw const FormatException('Invalid habit schedule.');
      }
    }
    for (final field in const ['missed', 'streak', 'streakLeft']) {
      if (json[field] is! int) {
        throw const FormatException('Invalid habit progress.');
      }
    }
    for (final field in const ['scheduleVersion', 'legacyMissed']) {
      if (json[field] != null && json[field] is! int) {
        throw const FormatException('Invalid habit schedule version.');
      }
    }
    final rawOccurrences = json['occurrences'];
    if (rawOccurrences != null) {
      if (rawOccurrences is! List) {
        throw const FormatException('Invalid habit occurrences.');
      }
      final ids = <String>{};
      final days = <int>{};
      for (final item in rawOccurrences) {
        if (item is! Map ||
            item['id'] is! String ||
            item['dayNumber'] is! num) {
          throw const FormatException('Invalid habit occurrence.');
        }
        final id = item['id'] as String;
        final rawDay = item['dayNumber'] as num;
        if (id.isEmpty ||
            rawDay != rawDay.toInt() ||
            rawDay < 1 ||
            rawDay > duration ||
            !ids.add(id) ||
            !days.add(rawDay.toInt())) {
          throw const FormatException('Conflicting habit occurrence.');
        }
        for (final field in const ['scheduledAt', 'completedAt']) {
          final timestamp = item[field];
          if (timestamp != null) {
            if (timestamp is! String) {
              throw const FormatException('Invalid habit occurrence time.');
            }
            DateTime.parse(timestamp);
          }
        }
        if (item['timeZoneName'] != null && item['timeZoneName'] is! String) {
          throw const FormatException('Invalid habit time zone.');
        }
      }
    }
    return HabitModel.fromJson(json);
  }

  static PomodoroModel _pomodoro(Map<String, dynamic> json) {
    if (json['pomodoroId'] is! int ||
        json['title'] is! String ||
        json['session'] is! int ||
        json['durationMinutes'] is! int) {
      throw const FormatException('Invalid Pomodoro profile.');
    }
    final profile = PomodoroModel.fromJson(json);
    profile.validate();
    return profile;
  }

  static void _requireUnique<T>(
    List<T>? records,
    Object? Function(T) idOf,
    String field,
  ) {
    if (records == null) return;
    final ids = records.map(idOf).toSet();
    if (ids.length != records.length) {
      throw FormatException('Duplicate identifiers in $field.');
    }
  }
}
