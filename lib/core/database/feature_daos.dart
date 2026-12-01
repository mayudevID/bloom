import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../features/habit/data/models/habit_model.dart';
import '../../features/habit/domain/habit_occurrence.dart';
import '../../features/pomodoro/data/models/pomodoro_model.dart';
import '../../features/todolist/data/models/task_model.dart';
import 'app_database.dart';
import 'database_exceptions.dart';
import 'model_mappers.dart';

abstract class AccountDao {
  AccountDao(this.database);
  final AppDatabase database;
  void check(String userId) => validateAccountId(userId);
  Future<DatabaseExecutor> get executor async => await database.database;
}

class TasksDao extends AccountDao {
  TasksDao(AppDatabase database) : super(database);
  Future<void> insert(
    String userId,
    TaskModel task, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    if (inExecutor == null) {
      await database.transaction((tx) => insert(userId, task, inExecutor: tx));
      return;
    }
    final ex = inExecutor;
    final history = await ex.query(
      'task_history',
      columns: ['task_id'],
      where: 'user_id = ? AND task_id = ?',
      whereArgs: [userId, task.taskId],
      limit: 1,
    );
    if (history.isNotEmpty) {
      throw DatabaseConflictException(
        'Task identifier already exists in history.',
      );
    }
    await ex.insert('tasks', taskToRow(userId, task));
  }

  Future<void> upsert(
    String userId,
    TaskModel task, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    if (inExecutor == null) {
      await database.transaction((tx) => upsert(userId, task, inExecutor: tx));
      return;
    }
    final ex = inExecutor;
    final archived = await ex.query(
      'task_history',
      where: 'user_id = ? AND task_id = ?',
      whereArgs: [userId, task.taskId],
      limit: 1,
    );
    if (archived.isNotEmpty) {
      throw DatabaseConflictException(
        'Task identifier already exists in history.',
      );
    }
    final updated = await ex.update(
      'tasks',
      taskToRow(userId, task),
      where: 'user_id = ? AND task_id = ?',
      whereArgs: [userId, task.taskId],
    );
    if (updated == 0) await ex.insert('tasks', taskToRow(userId, task));
  }

  Future<TaskModel?> get(
    String userId,
    int id, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    final rows = await (inExecutor ?? await executor).query(
      'tasks',
      where: 'user_id = ? AND task_id = ?',
      whereArgs: [userId, id],
      limit: 1,
    );
    return rows.isEmpty ? null : taskFromRow(rows.first);
  }

  Future<List<TaskModel>> getAll(
    String userId, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    final rows = await (inExecutor ?? await executor).query(
      'tasks',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'date_time_ms, task_id',
    );
    return rows.map(taskFromRow).toList(growable: false);
  }

  Future<int> count(String userId) async {
    check(userId);
    return Sqflite.firstIntValue(
          await (await executor).rawQuery(
            'SELECT COUNT(*) FROM tasks WHERE user_id = ?',
            [userId],
          ),
        ) ??
        0;
  }

  Future<void> update(String userId, TaskModel task) async {
    check(userId);
    await database.transaction((tx) async {
      final h = await tx.query(
        'task_history',
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, task.taskId],
      );
      if (h.isNotEmpty) {
        throw DatabaseConflictException(
          'Task identifier already exists in history.',
        );
      }
      final n = await tx.update(
        'tasks',
        taskToRow(userId, task),
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, task.taskId],
      );
      if (n == 0) {
        throw DatabaseConflictException(
          'Task does not exist for this account.',
        );
      }
    });
  }

  Future<int> delete(String userId, int id) async {
    check(userId);
    return (await executor).delete(
      'tasks',
      where: 'user_id = ? AND task_id = ?',
      whereArgs: [userId, id],
    );
  }

  Future<int> clear(String userId, {DatabaseExecutor? inExecutor}) async {
    check(userId);
    return (inExecutor ?? await executor)
        .delete('tasks', where: 'user_id = ?', whereArgs: [userId]);
  }

  Future<void> replace(
    String userId,
    List<TaskModel> tasks, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    if (inExecutor == null) {
      await database
          .transaction((tx) => replace(userId, tasks, inExecutor: tx));
      return;
    }
    final ex = inExecutor;
    final ids = tasks.map((e) => e.taskId).toSet();
    if (ids.length != tasks.length) {
      throw DatabaseConflictException('Duplicate task identifiers.');
    }
    for (final task in tasks) {
      final hist = await ex.query(
        'task_history',
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, task.taskId],
      );
      if (hist.isNotEmpty) {
        throw DatabaseConflictException(
          'Task identifier conflicts with task history.',
        );
      }
    }
    await clear(userId, inExecutor: ex);
    for (final item in tasks) {
      await insert(userId, item, inExecutor: ex);
    }
  }
}

class TaskHistoryDao extends AccountDao {
  TaskHistoryDao(AppDatabase database) : super(database);
  Future<void> insert(
    String userId,
    TaskModel task, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    if (inExecutor == null) {
      await database.transaction((tx) => insert(userId, task, inExecutor: tx));
      return;
    }
    final ex = inExecutor;
    final active = await ex.query(
      'tasks',
      where: 'user_id = ? AND task_id = ?',
      whereArgs: [userId, task.taskId],
    );
    if (active.isNotEmpty) {
      throw DatabaseConflictException(
        'Task identifier already exists among active tasks.',
      );
    }
    await ex.insert('task_history', taskToRow(userId, task));
  }

  Future<void> upsert(String userId, TaskModel task) async {
    check(userId);
    await database.transaction((tx) async {
      final active = await tx.query(
        'tasks',
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, task.taskId],
      );
      if (active.isNotEmpty) {
        throw DatabaseConflictException(
          'Task identifier already exists among active tasks.',
        );
      }
      final changed = await tx.update(
        'task_history',
        taskToRow(userId, task),
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, task.taskId],
      );
      if (changed == 0) {
        await tx.insert('task_history', taskToRow(userId, task));
      }
    });
  }

  Future<List<TaskModel>> getAll(
    String userId, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    final rows = await (inExecutor ?? await executor).query(
      'task_history',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'date_time_ms, task_id',
    );
    return rows.map(taskFromRow).toList(growable: false);
  }

  Future<TaskModel?> get(String userId, int id) async {
    check(userId);
    final rows = await (await executor).query(
      'task_history',
      where: 'user_id = ? AND task_id = ?',
      whereArgs: [userId, id],
      limit: 1,
    );
    return rows.isEmpty ? null : taskFromRow(rows.first);
  }

  Future<int> update(String userId, TaskModel task) async {
    check(userId);
    return database.transaction((tx) async {
      final active = await tx.query(
        'tasks',
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, task.taskId],
      );
      if (active.isNotEmpty) {
        throw DatabaseConflictException(
          'Task identifier already exists among active tasks.',
        );
      }
      return tx.update(
        'task_history',
        taskToRow(userId, task),
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, task.taskId],
      );
    });
  }

  Future<int> delete(String userId, int id) async {
    check(userId);
    return (await executor).delete(
      'task_history',
      where: 'user_id = ? AND task_id = ?',
      whereArgs: [userId, id],
    );
  }

  Future<int> clear(String userId, {DatabaseExecutor? inExecutor}) async {
    check(userId);
    return (inExecutor ?? await executor)
        .delete('task_history', where: 'user_id = ?', whereArgs: [userId]);
  }

  Future<TaskModel> moveToHistory(
    String userId,
    int id, {
    Future<void> Function()? beforeDelete,
  }) async {
    check(userId);
    return database.transaction((tx) async {
      final rows = await tx.query(
        'tasks',
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, id],
        limit: 1,
      );
      if (rows.isEmpty) {
        final history = await tx.query(
          'task_history',
          where: 'user_id = ? AND task_id = ?',
          whereArgs: [userId, id],
        );
        if (history.isNotEmpty) return taskFromRow(history.single);
        throw DatabaseConflictException(
          'Task does not exist for this account.',
        );
      }
      final existing = await tx.query(
        'task_history',
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, id],
      );
      if (existing.isNotEmpty) {
        throw DatabaseConflictException('Task history conflict.');
      }
      await tx.insert('task_history', Map<String, Object?>.from(rows.single));
      await beforeDelete?.call();
      await tx.delete(
        'tasks',
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, id],
      );
      return taskFromRow(rows.single);
    });
  }

  Future<TaskModel> moveToActive(String userId, int id) async {
    check(userId);
    return database.transaction((tx) async {
      final history = await tx.query(
        'task_history',
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, id],
        limit: 1,
      );
      final active = await tx.query(
        'tasks',
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, id],
        limit: 1,
      );
      if (history.isEmpty) {
        if (active.isNotEmpty) return taskFromRow(active.single);
        throw DatabaseConflictException(
          'Task history does not exist for this account.',
        );
      }
      if (active.isNotEmpty) {
        throw DatabaseConflictException('Task history conflict.');
      }
      final row = Map<String, Object?>.from(history.single);
      await tx.delete(
        'task_history',
        where: 'user_id = ? AND task_id = ?',
        whereArgs: [userId, id],
      );
      await tx.insert('tasks', row);
      return taskFromRow(row);
    });
  }
}

class HabitsDao extends AccountDao {
  HabitsDao(AppDatabase database) : super(database);
  Future<void> put(
    String userId,
    HabitModel habit, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    if (inExecutor == null) {
      await database.transaction((tx) => put(userId, habit, inExecutor: tx));
      return;
    }
    final ex = inExecutor;
    final existingRows = await ex.query(
      'habits',
      where: 'user_id = ? AND habit_id = ?',
      whereArgs: [userId, habit.habitId],
      limit: 1,
    );
    final existingOccurrences = existingRows.isEmpty
        ? <Map<String, Object?>>[]
        : await ex.query(
            'habit_occurrences',
            where: 'user_id = ? AND habit_id = ?',
            whereArgs: [userId, habit.habitId],
          );
    final existingById = <String, Map<String, Object?>>{
      for (final row in existingOccurrences)
        row['occurrence_id']! as String: Map<String, Object?>.from(row),
    };
    final priorFlags = <String, List<bool?>>{};
    final prior = existingRows.isEmpty
        ? null
        : habitFromRow(existingRows.single, existingOccurrences);
    final mergedOccurrences = <Map<String, dynamic>>[];
    final seen = <String>{};
    final daySeen = <int>{};
    for (final item in habit.occurrences) {
      final id = item['id'];
      final day = item['dayNumber'];
      if (id is! String ||
          id.isEmpty ||
          day is! num ||
          day != day.toInt() ||
          !seen.add(id) ||
          !daySeen.add(day.toInt())) {
        throw DatabaseConflictException(
          'Invalid or duplicate habit occurrence.',
        );
      }
      final previousRow = existingById.remove(id);
      if (previousRow == null) {
        mergedOccurrences.add(Map<String, dynamic>.from(item));
      } else {
        priorFlags[id] = [
          _nullableFlag(previousRow['legacy_checked']),
          _nullableFlag(previousRow['legacy_open']),
        ];
        // Keep unknown payload fields, while the relational progress columns
        // remain authoritative if this is an older configuration snapshot.
        final payload = Map<String, dynamic>.from(
          jsonDecode(previousRow['payload_json']! as String) as Map,
        )..addAll(item);
        _overlayOccurrenceFields(payload, previousRow);
        mergedOccurrences.add(payload);
      }
    }
    // A configuration snapshot may be stale. Missing rows are retained until
    // an explicit future-schedule replacement removes them transactionally.
    final retainedRows = existingById.values.toList()
      ..sort(
        (a, b) => (a['day_number']! as int).compareTo(b['day_number']! as int),
      );
    for (final row in retainedRows) {
      final id = row['occurrence_id']! as String;
      final day = row['day_number']! as int;
      if (!seen.add(id) || !daySeen.add(day)) {
        throw DatabaseConflictException(
          'Habit occurrence conflicts with the saved schedule.',
        );
      }
      priorFlags[id] = [
        _nullableFlag(row['legacy_checked']),
        _nullableFlag(row['legacy_open']),
      ];
      mergedOccurrences.add(_occurrencePayload(row));
    }
    final duration = habit.durationDays;
    final checkedDays = prior?.checkedDays ?? habit.checkedDays;
    final openDays = prior?.openDays ?? habit.openDays;
    final completedCount = checkedDays.where((checked) => checked).length;
    final stored = habit.copyWith(
      checkedDays: checkedDays,
      openDays: openDays,
      streak: completedCount,
      streakLeft: (duration - completedCount).clamp(0, duration),
      occurrences: mergedOccurrences,
    );
    final updated = await ex.update(
      'habits',
      habitToRow(userId, stored),
      where: 'user_id = ? AND habit_id = ?',
      whereArgs: [userId, habit.habitId],
    );
    if (updated == 0) await ex.insert('habits', habitToRow(userId, stored));
    await ex.delete(
      'habit_occurrences',
      where: 'user_id = ? AND habit_id = ?',
      whereArgs: [userId, habit.habitId],
    );
    for (final item in mergedOccurrences) {
      final day = item['dayNumber'] as int;
      final index = day - 1;
      final isLegacy =
          habit.scheduleVersion < 1 || item['scheduledAt'] is! String;
      final oldFlags = priorFlags[item['id'] as String];
      await ex.insert(
        'habit_occurrences',
        occurrenceToRow(
          userId,
          habit.habitId,
          item,
          legacyChecked: oldFlags != null
              ? oldFlags[0]
              : isLegacy && index >= 0 && index < checkedDays.length
                  ? checkedDays[index]
                  : null,
          legacyOpen: oldFlags != null
              ? oldFlags[1]
              : isLegacy && index >= 0 && index < openDays.length
                  ? openDays[index]
                  : null,
        ),
      );
    }
  }

  Future<HabitModel> setOccurrenceCompletion(
    String userId, {
    required int habitId,
    required int dayNumber,
    required bool isCompleted,
    required DateTime changedAt,
  }) async {
    check(userId);
    return database.transaction((tx) async {
      final current = await _get(userId, habitId, tx);
      if (current == null ||
          dayNumber < 1 ||
          dayNumber > current.durationDays) {
        throw DatabaseConflictException('Habit occurrence does not exist.');
      }
      final index = dayNumber - 1;
      final currentCompleted = current.checkedDays[index];
      final matching = current.occurrences.where(
        (item) => item['dayNumber'] == dayNumber,
      );
      final occurrence = matching.isEmpty ? null : matching.single;
      if (currentCompleted == isCompleted ||
          (isCompleted && occurrence == null && !current.openDays[index])) {
        return current;
      }
      if (isCompleted && occurrence?['scheduledAt'] is String) {
        final status =
            HabitOccurrence.fromJson(occurrence!).statusAt(changedAt, tz.local);
        if (status == HabitOccurrenceStatus.locked) return current;
      }
      if (occurrence != null) {
        final id = occurrence['id'] as String;
        final rows = await tx.query(
          'habit_occurrences',
          columns: ['scheduled_at_ms'],
          where: 'user_id = ? AND occurrence_id = ?',
          whereArgs: [userId, id],
          limit: 1,
        );
        if (rows.isEmpty) {
          throw DatabaseConflictException('Habit occurrence disappeared.');
        }
        final isScheduled = rows.single['scheduled_at_ms'] != null;
        if (isScheduled) {
          if (currentCompleted != isCompleted) {
            await HabitOccurrencesDao(database).markCompleted(
              userId,
              id,
              isCompleted ? changedAt : null,
              inExecutor: tx,
            );
          }
        } else if (currentCompleted != isCompleted) {
          await tx.update(
            'habit_occurrences',
            {'legacy_checked': isCompleted ? 1 : 0},
            where: 'user_id = ? AND occurrence_id = ?',
            whereArgs: [userId, id],
          );
        }
      } else if (currentCompleted != isCompleted) {
        final checked = current.checkedDays.toList()..[index] = isCompleted;
        await tx.update(
          'habits',
          {'checked_days_json': jsonEncode(checked)},
          where: 'user_id = ? AND habit_id = ?',
          whereArgs: [userId, habitId],
        );
      }
      final updated = (await _get(userId, habitId, tx))!;
      final completedCount = updated.checkedDays.where((value) => value).length;
      var missed = updated.legacyMissed;
      for (final record in updated.occurrences) {
        if (record['scheduledAt'] is! String) continue;
        if (HabitOccurrence.fromJson(record).statusAt(changedAt, tz.local) ==
            HabitOccurrenceStatus.missed) {
          missed++;
        }
      }
      await tx.update(
        'habits',
        {
          'checked_days_json': jsonEncode(updated.checkedDays),
          'missed': missed,
          'streak': completedCount,
          'streak_left': (updated.durationDays - completedCount)
              .clamp(0, updated.durationDays),
        },
        where: 'user_id = ? AND habit_id = ?',
        whereArgs: [userId, habitId],
      );
      return (await _get(userId, habitId, tx))!;
    });
  }

  Future<HabitModel?> _get(
    String userId,
    int id,
    DatabaseExecutor executor,
  ) async {
    final rows = await executor.query(
      'habits',
      where: 'user_id = ? AND habit_id = ?',
      whereArgs: [userId, id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return habitFromRow(
      rows.single,
      await executor.query(
        'habit_occurrences',
        where: 'user_id = ? AND habit_id = ?',
        whereArgs: [userId, id],
      ),
    );
  }

  Future<HabitModel?> get(String userId, int id) async {
    check(userId);
    final db = await executor;
    final rows = await db.query(
      'habits',
      where: 'user_id = ? AND habit_id = ?',
      whereArgs: [userId, id],
    );
    if (rows.isEmpty) return null;
    return habitFromRow(
      rows.single,
      await db.query(
        'habit_occurrences',
        where: 'user_id = ? AND habit_id = ?',
        whereArgs: [userId, id],
      ),
    );
  }

  Future<List<HabitModel>> getAll(
    String userId, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    if (inExecutor == null) {
      return database.transaction(
        (tx) => getAll(userId, inExecutor: tx),
      );
    }
    final db = inExecutor;
    final rows = await db.query(
      'habits',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'habit_id',
    );
    final occurrences = await db.query(
      'habit_occurrences',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'habit_id, day_number',
    );
    final byHabit = <int, List<Map<String, Object?>>>{};
    for (final occurrence in occurrences) {
      final habitId = occurrence['habit_id']! as int;
      (byHabit[habitId] ??= <Map<String, Object?>>[]).add(occurrence);
    }
    return [
      for (final row in rows)
        habitFromRow(
          row,
          byHabit[row['habit_id']! as int] ?? const [],
        ),
    ];
  }

  Future<int> delete(String userId, int id) async {
    check(userId);
    return (await executor).delete(
      'habits',
      where: 'user_id = ? AND habit_id = ?',
      whereArgs: [userId, id],
    );
  }

  Future<int> clear(String userId, {DatabaseExecutor? inExecutor}) async {
    check(userId);
    return (inExecutor ?? await executor)
        .delete('habits', where: 'user_id = ?', whereArgs: [userId]);
  }

  Future<void> replace(
    String userId,
    List<HabitModel> habits, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    if (inExecutor == null) {
      await database
          .transaction((tx) => replace(userId, habits, inExecutor: tx));
      return;
    }
    if (habits.map((e) => e.habitId).toSet().length != habits.length) {
      throw DatabaseConflictException('Duplicate habit identifiers.');
    }
    final ex = inExecutor;
    await clear(userId, inExecutor: ex);
    for (final habit in habits) {
      await put(userId, habit, inExecutor: ex);
    }
  }

  Future<void> replaceFutureOccurrences(
    String userId,
    int habitId,
    DateTime from,
    List<Map<String, dynamic>> replacement, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    Future<void> replace(DatabaseExecutor tx) async {
      final parentRows = await tx.query(
        'habits',
        where: 'user_id = ? AND habit_id = ?',
        whereArgs: [userId, habitId],
      );
      if (parentRows.isEmpty) {
        throw DatabaseConflictException(
          'Habit does not exist for this account.',
        );
      }
      await tx.delete(
        'habit_occurrences',
        where:
            'user_id = ? AND habit_id = ? AND scheduled_at_ms >= ? AND completed_at_ms IS NULL',
        whereArgs: [userId, habitId, from.toUtc().millisecondsSinceEpoch],
      );
      final retained = await tx.query(
        'habit_occurrences',
        where: 'user_id = ? AND habit_id = ?',
        whereArgs: [userId, habitId],
      );
      final retainedIds =
          retained.map((row) => row['occurrence_id'] as String).toSet();
      final retainedDays =
          retained.map((row) => row['day_number'] as int).toSet();
      for (final item in replacement) {
        final id = item['id'];
        final day = item['dayNumber'];
        if (id is! String ||
            id.isEmpty ||
            day is! int ||
            retainedIds.contains(id) ||
            retainedDays.contains(day)) {
          throw DatabaseConflictException(
            'Replacement conflicts with preserved habit progress.',
          );
        }
        await tx.insert(
          'habit_occurrences',
          occurrenceToRow(userId, habitId, item),
        );
      }
      final parentRecord = Map<String, Object?>.from(parentRows.single);
      final allRows = await tx.query(
        'habit_occurrences',
        where: 'user_id = ? AND habit_id = ?',
        whereArgs: [userId, habitId],
      );
      final order = allRows
          .map((row) => row['occurrence_id'] as String)
          .toList(growable: false);
      parentRecord['occurrences_order_json'] = jsonEncode(order);
      await tx.update(
        'habits',
        parentRecord,
        where: 'user_id = ? AND habit_id = ?',
        whereArgs: [userId, habitId],
      );
    }

    if (inExecutor != null) {
      await replace(inExecutor);
    } else {
      await database.transaction(replace);
    }
  }

  Future<void> saveSchedule(
    String userId,
    HabitModel habit,
    DateTime from,
  ) async {
    check(userId);
    await database.transaction((tx) async {
      await tx.delete(
        'habit_occurrences',
        where:
            'user_id = ? AND habit_id = ? AND scheduled_at_ms >= ? AND completed_at_ms IS NULL',
        whereArgs: [
          userId,
          habit.habitId,
          from.toUtc().millisecondsSinceEpoch,
        ],
      );
      await put(userId, habit, inExecutor: tx);
    });
  }
}

class HabitOccurrencesDao extends AccountDao {
  HabitOccurrencesDao(AppDatabase database) : super(database);
  Future<void> insert(
    String userId,
    int habitId,
    Map<String, dynamic> occurrence,
  ) async {
    check(userId);
    await (await executor).insert(
      'habit_occurrences',
      occurrenceToRow(userId, habitId, occurrence),
    );
  }

  Future<int> delete(String userId, String occurrenceId) async {
    check(userId);
    return (await executor).delete(
      'habit_occurrences',
      where: 'user_id = ? AND occurrence_id = ?',
      whereArgs: [userId, occurrenceId],
    );
  }

  Future<int> clearForHabit(
    String userId,
    int habitId, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    return (inExecutor ?? await executor).delete(
      'habit_occurrences',
      where: 'user_id = ? AND habit_id = ?',
      whereArgs: [userId, habitId],
    );
  }

  Future<List<HabitOccurrence>> getForHabit(String userId, int habitId) async {
    check(userId);
    final rows = await (await executor).query(
      'habit_occurrences',
      where: 'user_id = ? AND habit_id = ?',
      whereArgs: [userId, habitId],
      orderBy: 'day_number',
    );
    return rows.map(occurrenceFromRow).toList(growable: false);
  }

  Future<void> markCompleted(
    String userId,
    String id,
    DateTime? completedAt, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    final db = inExecutor ?? await executor;
    final rows = await db.query(
      'habit_occurrences',
      where: 'user_id = ? AND occurrence_id = ?',
      whereArgs: [userId, id],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw DatabaseConflictException(
        'Occurrence does not exist for this account.',
      );
    }
    final payload = Map<String, dynamic>.from(
      jsonDecode(rows.single['payload_json']! as String) as Map,
    );
    payload.remove('completedAt');
    if (completedAt != null) {
      payload['completedAt'] = completedAt.toUtc().toIso8601String();
    }
    await db.update(
      'habit_occurrences',
      {
        'completed_at_ms': completedAt?.toUtc().millisecondsSinceEpoch,
        'completed_at_iso': completedAt?.toIso8601String(),
        'legacy_checked': null,
        'payload_json': jsonEncode(payload),
      },
      where: 'user_id = ? AND occurrence_id = ?',
      whereArgs: [userId, id],
    );
  }
}

Map<String, dynamic> _occurrencePayload(Map<String, Object?> row) {
  final payload = Map<String, dynamic>.from(
    jsonDecode(row['payload_json']! as String) as Map,
  );
  payload['id'] = row['occurrence_id'];
  payload['dayNumber'] = row['day_number'];
  final scheduled = row['scheduled_at_iso'];
  if (scheduled is String) {
    payload['scheduledAt'] = scheduled;
  } else {
    payload.remove('scheduledAt');
  }
  final completed = row['completed_at_iso'];
  if (completed is String) {
    payload['completedAt'] = completed;
  } else {
    payload.remove('completedAt');
  }
  final zone = row['time_zone_name'];
  if (zone is String) {
    payload['timeZoneName'] = zone;
  } else {
    payload.remove('timeZoneName');
  }
  return payload;
}

void _overlayOccurrenceFields(
  Map<String, dynamic> payload,
  Map<String, Object?> row,
) {
  payload['id'] = row['occurrence_id'];
  payload['dayNumber'] = row['day_number'];
  final scheduled = row['scheduled_at_iso'];
  if (scheduled is String) {
    payload['scheduledAt'] = scheduled;
  } else {
    payload.remove('scheduledAt');
  }
  final completed = row['completed_at_iso'];
  if (completed is String) {
    payload['completedAt'] = completed;
  } else {
    payload.remove('completedAt');
  }
  final zone = row['time_zone_name'];
  if (zone is String) {
    payload['timeZoneName'] = zone;
  } else {
    payload.remove('timeZoneName');
  }
}

bool? _nullableFlag(Object? value) => value is int ? value == 1 : null;

class PomodoroProfilesDao extends AccountDao {
  PomodoroProfilesDao(AppDatabase database) : super(database);
  Future<void> insert(
    String userId,
    PomodoroModel value, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    value.validate();
    await (inExecutor ?? await executor)
        .insert('pomodoro_profiles', pomodoroToRow(userId, value));
  }

  Future<void> upsert(
    String userId,
    PomodoroModel value, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    value.validate();
    if (inExecutor == null) {
      await database.transaction((tx) => upsert(userId, value, inExecutor: tx));
      return;
    }
    final ex = inExecutor;
    final updated = await ex.update(
      'pomodoro_profiles',
      pomodoroToRow(userId, value),
      where: 'user_id = ? AND pomodoro_id = ?',
      whereArgs: [userId, value.pomodoroId],
    );
    if (updated == 0) {
      await ex.insert('pomodoro_profiles', pomodoroToRow(userId, value));
    }
  }

  Future<PomodoroModel?> get(String userId, int id) async {
    check(userId);
    final rows = await (await executor).query(
      'pomodoro_profiles',
      where: 'user_id = ? AND pomodoro_id = ?',
      whereArgs: [userId, id],
    );
    return rows.isEmpty ? null : pomodoroFromRow(rows.single);
  }

  Future<List<PomodoroModel>> getAll(
    String userId, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    final rows = await (inExecutor ?? await executor).query(
      'pomodoro_profiles',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'pomodoro_id',
    );
    return rows.map(pomodoroFromRow).toList(growable: false);
  }

  Future<int> delete(String userId, int id) async {
    check(userId);
    return (await executor).delete(
      'pomodoro_profiles',
      where: 'user_id = ? AND pomodoro_id = ?',
      whereArgs: [userId, id],
    );
  }

  Future<int> clear(String userId, {DatabaseExecutor? inExecutor}) async {
    check(userId);
    return (inExecutor ?? await executor)
        .delete('pomodoro_profiles', where: 'user_id = ?', whereArgs: [userId]);
  }

  Future<void> replace(
    String userId,
    List<PomodoroModel> values, {
    DatabaseExecutor? inExecutor,
  }) async {
    check(userId);
    if (inExecutor == null) {
      await database
          .transaction((tx) => replace(userId, values, inExecutor: tx));
      return;
    }
    if (values.map((e) => e.pomodoroId).toSet().length != values.length) {
      throw DatabaseConflictException('Duplicate Pomodoro identifiers.');
    }
    final ex = inExecutor;
    for (final v in values) {
      v.validate();
    }
    await clear(userId, inExecutor: ex);
    for (final v in values) {
      await insert(userId, v, inExecutor: ex);
    }
  }

  Future<void> clearProfileAndRecent(String userId) async {
    check(userId);
    await database.transaction((tx) async {
      await clear(userId, inExecutor: tx);
      await tx
          .delete('pomodoro_recent', where: 'user_id = ?', whereArgs: [userId]);
    });
  }
}

class PomodoroRecentDao extends AccountDao {
  PomodoroRecentDao(AppDatabase database) : super(database);
  Future<void> save(String userId, PomodoroModel value) async {
    check(userId);
    if (value.pomodoroId == 0 &&
        value.title.isEmpty &&
        value.session == 0 &&
        value.durationMinutes == 0) {
      await clear(userId);
      return;
    }
    value.validate();
    await database.transaction((tx) async {
      final updated = await tx.update(
        'pomodoro_recent',
        pomodoroToRow(userId, value),
        where: 'user_id = ?',
        whereArgs: [userId],
      );
      if (updated == 0) {
        await tx.insert('pomodoro_recent', pomodoroToRow(userId, value));
      }
    });
  }

  Future<PomodoroModel?> get(String userId) async {
    check(userId);
    final rows = await (await executor)
        .query('pomodoro_recent', where: 'user_id = ?', whereArgs: [userId]);
    return rows.isEmpty ? null : pomodoroFromRow(rows.single);
  }

  Future<int> clear(String userId, {DatabaseExecutor? inExecutor}) async {
    check(userId);
    return (inExecutor ?? await executor)
        .delete('pomodoro_recent', where: 'user_id = ?', whereArgs: [userId]);
  }
}

/// One local transaction for the three collections represented by Firebase backup.
class AccountDataTransactions {
  AccountDataTransactions(this.database);
  final AppDatabase database;

  Future<AccountBackupSnapshot> readBackupSnapshot(String userId) async {
    validateAccountId(userId);
    return database.transaction(
      (tx) async => AccountBackupSnapshot(
        tasks: await TasksDao(database).getAll(userId, inExecutor: tx),
        habits: await HabitsDao(database).getAll(userId, inExecutor: tx),
        pomodoros:
            await PomodoroProfilesDao(database).getAll(userId, inExecutor: tx),
      ),
    );
  }

  Future<void> replaceBackup(
    String userId, {
    required List<TaskModel> tasks,
    required List<HabitModel> habits,
    required List<PomodoroModel> pomodoros,
    Future<void> Function()? beforeCommit,
  }) async {
    validateAccountId(userId);
    // Validate duplicate IDs and Pomodoro business constraints before deleting existing rows.
    if (tasks.map((e) => e.taskId).toSet().length != tasks.length ||
        habits.map((e) => e.habitId).toSet().length != habits.length ||
        pomodoros.map((e) => e.pomodoroId).toSet().length != pomodoros.length) {
      throw DatabaseConflictException(
        'Restore contains duplicate identifiers.',
      );
    }
    for (final item in pomodoros) {
      item.validate();
    }
    await database.transaction((tx) async {
      await TasksDao(database).replace(userId, tasks, inExecutor: tx);
      await HabitsDao(database).replace(userId, habits, inExecutor: tx);
      await PomodoroProfilesDao(database)
          .replace(userId, pomodoros, inExecutor: tx);
      await beforeCommit?.call();
    });
  }

  /// Atomically replaces only the collections present in a historical backup.
  /// Omitted collections are read inside the same transaction and preserved.
  Future<void> restoreBackup(
    String userId, {
    List<TaskModel>? tasks,
    List<HabitModel>? habits,
    List<PomodoroModel>? pomodoros,
  }) async {
    validateAccountId(userId);
    if (tasks != null &&
        tasks.map((item) => item.taskId).toSet().length != tasks.length) {
      throw DatabaseConflictException('Restore contains duplicate task IDs.');
    }
    if (habits != null &&
        habits.map((item) => item.habitId).toSet().length != habits.length) {
      throw DatabaseConflictException('Restore contains duplicate habit IDs.');
    }
    if (pomodoros != null &&
        pomodoros.map((item) => item.pomodoroId).toSet().length !=
            pomodoros.length) {
      throw DatabaseConflictException(
        'Restore contains duplicate Pomodoro IDs.',
      );
    }
    for (final item in pomodoros ?? const <PomodoroModel>[]) {
      item.validate();
    }
    await database.transaction((tx) async {
      final taskRows =
          tasks ?? await TasksDao(database).getAll(userId, inExecutor: tx);
      final habitRows =
          habits ?? await HabitsDao(database).getAll(userId, inExecutor: tx);
      final pomodoroRows = pomodoros ??
          await PomodoroProfilesDao(database).getAll(userId, inExecutor: tx);
      await TasksDao(database).replace(userId, taskRows, inExecutor: tx);
      await HabitsDao(database).replace(userId, habitRows, inExecutor: tx);
      await PomodoroProfilesDao(database)
          .replace(userId, pomodoroRows, inExecutor: tx);
    });
  }
}

class AccountBackupSnapshot {
  const AccountBackupSnapshot({
    required this.tasks,
    required this.habits,
    required this.pomodoros,
  });

  final List<TaskModel> tasks;
  final List<HabitModel> habits;
  final List<PomodoroModel> pomodoros;
}
