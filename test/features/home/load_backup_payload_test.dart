import 'dart:convert';

import 'package:bloom/features/habit/data/models/habit_model.dart';
import 'package:bloom/features/home/data/load_backup_payload.dart';
import 'package:bloom/features/pomodoro/data/models/pomodoro_model.dart';
import 'package:bloom/features/todolist/data/models/task_model.dart';
import 'package:flutter_test/flutter_test.dart';

TaskModel _task(int id) => TaskModel(
      taskId: id,
      title: 'Task',
      dateTime: DateTime.utc(2026, 1, 2),
      description: 'description',
      tags: 'Important',
      isRepeat: true,
      isTime: true,
      isChecked: false,
    );

HabitModel _habit() => HabitModel(
      habitId: 7,
      iconImg: 'icon',
      title: 'Read',
      goals: 'Book',
      timeOfDay: DateTime(2000, 1, 1, 7),
      durationDays: 1,
      missed: 0,
      streak: 0,
      streakLeft: 1,
      dayList: const [1],
      checkedDays: const [false],
      openDays: const [true],
      occurrences: const [
        {
          'id': '7:1',
          'dayNumber': 1,
          'scheduledAt': '2026-01-02T07:00:00.000Z',
          'timeZoneName': 'Asia/Jakarta',
        },
      ],
      scheduleVersion: 1,
    );

PomodoroModel _pomodoro() => PomodoroModel(
      pomodoroId: 3,
      title: 'Focus',
      session: 2,
      durationMinutes: 25,
    );

void main() {
  test('keeps the existing Firestore JSON string contract', () {
    final payload = LoadBackupPayload.fromFirestore({
      'todosData': jsonEncode([_task(1).toJson()]),
      'habitsData': jsonEncode([_habit().toJson()]),
      'pomodorosData': jsonEncode([_pomodoro().toJson()]),
      'updatedAt': '2026-01-02T08:00:00.000Z',
    });

    expect(payload.todos!.single.toJson(), _task(1).toJson());
    expect(payload.habits!.single.toJson(), _habit().toJson());
    expect(payload.pomodoros!.single.toJson(), _pomodoro().toJson());
  });

  test('missing historical collections are left unspecified for preservation',
      () {
    final payload = LoadBackupPayload.fromFirestore({'todosData': '[]'});
    expect(payload.todos, isEmpty);
    expect(payload.habits, isNull);
    expect(payload.pomodoros, isNull);
  });

  test('malformed fields and duplicate identifiers reject the full payload',
      () {
    expect(
      () => LoadBackupPayload.fromFirestore({'todosData': '{broken'}),
      throwsFormatException,
    );
    expect(
      () => LoadBackupPayload.fromFirestore({
        'todosData': jsonEncode([_task(1).toJson(), _task(1).toJson()]),
      }),
      throwsFormatException,
    );
    final invalidHabit = _habit().toJson()
      ..['occurrences'] = [
        {'id': '7:1', 'dayNumber': 1, 'scheduledAt': 'not-a-date'},
      ];
    expect(
      () => LoadBackupPayload.fromFirestore({
        'habitsData': jsonEncode([invalidHabit]),
      }),
      throwsFormatException,
    );
  });
}
