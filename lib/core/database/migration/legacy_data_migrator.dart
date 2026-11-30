import 'dart:convert';

import '../../../features/habit/data/models/habit_model.dart';
import '../../../features/pomodoro/data/models/pomodoro_model.dart';
import '../../../features/todolist/data/models/task_model.dart';
import '../app_database.dart';
import '../database_exceptions.dart';
import '../feature_daos.dart';
import 'legacy_data_reader.dart';
import 'legacy_ownership_resolver.dart';
import 'migration_metadata_dao.dart';
import 'migration_result.dart';

/// Explicitly invoked only; no production startup code calls this in Phase 2.
class LegacyDataMigrator {
  LegacyDataMigrator({
    required this.database,
    required this.reader,
    required this.ownershipResolver,
    this.beforeCommit,
  }) : _metadata = MigrationMetadataDao(database);
  final AppDatabase database;
  final LegacyDataReader reader;
  final LegacyOwnershipResolver ownershipResolver;
  final Future<void> Function()? beforeCommit;
  final MigrationMetadataDao _metadata;
  static const _state = 'legacy_feature_migration_state';
  static const _owner = 'legacy_feature_migration_owner_uid';
  static const _fingerprintKey = 'legacy_feature_migration_fingerprint';
  static const _version = 'legacy_feature_migration_version';
  static const _diagnostic = 'legacy_feature_migration_last_diagnostic';

  Future<LegacyMigrationPreview> preview() async {
    final snapshot = await reader.readSnapshot();
    return LegacyMigrationPreview(
      hasData: _snapshotHasRecords(snapshot),
      fingerprint: _fingerprint(snapshot),
    );
  }

  Future<LegacyMigrationResult> migrate({
    String? explicitlyAuthorizedUid,
    String? authorizedFingerprint,
    bool Function()? isStillAuthorized,
  }) =>
      _migrate(
        explicitlyAuthorizedUid: explicitlyAuthorizedUid,
        authorizedFingerprint: authorizedFingerprint,
        isStillAuthorized: isStillAuthorized,
        retry: 0,
      );

  Future<LegacyMigrationResult> _migrate({
    required String? explicitlyAuthorizedUid,
    required String? authorizedFingerprint,
    required bool Function()? isStillAuthorized,
    required int retry,
  }) async {
    final snapshot = await reader.readSnapshot();
    final fingerprint = _fingerprint(snapshot);
    final hasData = _snapshotHasRecords(snapshot);
    final state = await _metadata.read(_state);
    final owner = await _metadata.read(_owner);
    if (!await _metadata.hasValidCompletion() ||
        (owner != null && state != 'complete') ||
        (state == 'complete' && owner == null) ||
        (state != null && state != 'complete')) {
      await _metadata.recordDiagnostic(
        _diagnostic,
        jsonEncode({'status': 'inconsistent_migration_metadata'}),
      );
      return LegacyMigrationResult(
        LegacyMigrationStatus.blockedByCorruption,
        fingerprint: fingerprint,
      );
    }
    if (state == 'complete') {
      if (owner == explicitlyAuthorizedUid) {
        return LegacyMigrationResult(
          LegacyMigrationStatus.alreadyCompleted,
          fingerprint: fingerprint,
        );
      }
      return LegacyMigrationResult(
        LegacyMigrationStatus.claimedByAnotherAccount,
        fingerprint: fingerprint,
      );
    }

    if (!hasData) {
      return const LegacyMigrationResult(LegacyMigrationStatus.noLegacyData);
    }
    if (authorizedFingerprint != null && authorizedFingerprint != fingerprint) {
      return LegacyMigrationResult(
        LegacyMigrationStatus.ownershipRequired,
        fingerprint: fingerprint,
      );
    }
    if (isStillAuthorized != null && !isStillAuthorized()) {
      return LegacyMigrationResult(
        LegacyMigrationStatus.failedRetryable,
        fingerprint: fingerprint,
      );
    }

    final decision = await ownershipResolver.resolve(
      hasData: true,
      requestedUid: explicitlyAuthorizedUid,
    );
    if (decision.status == LegacyOwnershipStatus.conflictingEvidence) {
      return const LegacyMigrationResult(
        LegacyMigrationStatus.conflictingOwnershipEvidence,
      );
    }
    if (decision.status != LegacyOwnershipStatus.authorized ||
        decision.ownerUid == null) {
      return const LegacyMigrationResult(
        LegacyMigrationStatus.ownershipRequired,
      );
    }
    try {
      validateAccountId(decision.ownerUid!);
    } on InvalidAccountIdException {
      return const LegacyMigrationResult(
        LegacyMigrationStatus.ownershipRequired,
      );
    }

    late final List<TaskModel> tasks;
    late final List<TaskModel> history;
    late final List<HabitModel> habits;
    late final List<PomodoroModel> pomodoros;
    late final PomodoroModel? recent;
    try {
      tasks = _list(
        snapshot['__todos_collection_key__'],
        '__todos_collection_key__',
        (json) {
          _validateTaskRaw(json);
          return TaskModel.fromJson(json);
        },
      );
      history = _list(
        snapshot['__todos_history_collection_key__'],
        '__todos_history_collection_key__',
        (json) {
          _validateTaskRaw(json);
          return TaskModel.fromJson(json);
        },
      );
      habits = _list(
          snapshot['__habits_collection_key__'], '__habits_collection_key__',
          (json) {
        _validateHabitRaw(json);
        return _habitFromLegacyRaw(json);
      });
      pomodoros = _list(
        snapshot['__pomodoros_collection_key__'],
        '__pomodoros_collection_key__',
        (json) {
          _validatePomodoroRaw(json);
          return PomodoroModel.fromJson(json);
        },
      );
      final rawRecent = snapshot['__pomodoroRl_collection_key__'];
      if (rawRecent == null || rawRecent.isEmpty) {
        recent = null;
      } else {
        final value = jsonDecode(rawRecent);
        if (value is! Map) {
          throw const _LegacyDataError('__pomodoroRl_collection_key__', 0);
        }
        final raw = Map<String, dynamic>.from(value);
        _validatePomodoroRaw(raw);
        final decoded = PomodoroModel.fromJson(raw);
        recent = _isEmptyPomodoro(decoded) ? null : decoded;
      }
      _unique(tasks.map((e) => e.taskId), '__todos_collection_key__');
      _unique(history.map((e) => e.taskId), '__todos_history_collection_key__');
      if (tasks
          .map((e) => e.taskId)
          .toSet()
          .intersection(history.map((e) => e.taskId).toSet())
          .isNotEmpty) {
        throw const _LegacyDataError('__todos_history_collection_key__', 0);
      }
      _unique(habits.map((e) => e.habitId), '__habits_collection_key__');
      _unique(
        pomodoros.map((e) => e.pomodoroId),
        '__pomodoros_collection_key__',
      );
      for (final item in [...pomodoros, if (recent != null) recent]) {
        if (!item.isValid) {
          throw const _LegacyDataError('__pomodoros_collection_key__', 0);
        }
      }
    } on _LegacyDataError catch (error) {
      await _metadata.recordDiagnostic(
        _diagnostic,
        jsonEncode({
          'status': 'corrupt',
          'collection': error.collection,
          'recordIndex': error.index,
        }),
      );
      return LegacyMigrationResult(
        LegacyMigrationStatus.blockedByCorruption,
        collection: error.collection,
        recordIndex: error.index,
        fingerprint: fingerprint,
      );
    } on Object {
      await _metadata.recordDiagnostic(
        _diagnostic,
        jsonEncode({'status': 'corrupt', 'collection': 'unknown'}),
      );
      return LegacyMigrationResult(
        LegacyMigrationStatus.blockedByCorruption,
        fingerprint: fingerprint,
      );
    }

    if (_fingerprint(await reader.readSnapshot()) != fingerprint) {
      await _metadata.recordDiagnostic(
        _diagnostic,
        jsonEncode({'status': 'source_changed_during_validation'}),
      );
      return LegacyMigrationResult(
        LegacyMigrationStatus.failedRetryable,
        fingerprint: fingerprint,
      );
    }

    try {
      await database.transaction((tx) async {
        if (isStillAuthorized != null && !isStillAuthorized()) {
          throw _AuthorizationRevoked();
        }
        if (!await _metadata.hasValidCompletion(inExecutor: tx)) {
          throw _InvalidMetadata();
        }
        final currentState = await _metadata.read(_state, inExecutor: tx);
        final currentOwner = await _metadata.read(_owner, inExecutor: tx);
        if (currentState == 'complete') {
          if (currentOwner == decision.ownerUid) return;
          throw _AlreadyClaimed();
        }
        final count = (await tx.rawQuery(
          'SELECT (SELECT COUNT(*) FROM tasks WHERE user_id = ?) + (SELECT COUNT(*) FROM task_history WHERE user_id = ?) + (SELECT COUNT(*) FROM habits WHERE user_id = ?) + (SELECT COUNT(*) FROM pomodoro_profiles WHERE user_id = ?) + (SELECT COUNT(*) FROM pomodoro_recent WHERE user_id = ?)',
          List.filled(5, decision.ownerUid),
        ))
            .single
            .values
            .first as int;
        if (count != 0) throw _ExistingRecords();
        // Detect another in-flight/finished claim globally; SQLite serializes this transaction.
        final existingOwner = await _metadata.read(_owner, inExecutor: tx);
        if (existingOwner != null && existingOwner != decision.ownerUid) {
          throw _AlreadyClaimed();
        }
        final tasksDao = TasksDao(database);
        final historyDao = TaskHistoryDao(database);
        final habitsDao = HabitsDao(database);
        final pomodoroDao = PomodoroProfilesDao(database);
        for (final value in tasks) {
          await tasksDao.insert(decision.ownerUid!, value, inExecutor: tx);
        }
        for (final value in history) {
          await historyDao.insert(decision.ownerUid!, value, inExecutor: tx);
        }
        for (final value in habits) {
          await habitsDao.put(decision.ownerUid!, value, inExecutor: tx);
        }
        for (final value in pomodoros) {
          await pomodoroDao.insert(decision.ownerUid!, value, inExecutor: tx);
        }
        if (recent != null) {
          await tx.insert('pomodoro_recent', {
            'user_id': decision.ownerUid,
            'pomodoro_id': recent.pomodoroId,
            'title': recent.title,
            'session_count': recent.session,
            'duration_minutes': recent.durationMinutes,
          });
        }
        await beforeCommit?.call();
        if (isStillAuthorized != null && !isStillAuthorized()) {
          throw _AuthorizationRevoked();
        }
        await _metadata.write(_owner, decision.ownerUid!, inExecutor: tx);
        await _metadata.write(_fingerprintKey, fingerprint, inExecutor: tx);
        await _metadata.write(_version, '1', inExecutor: tx);
        await _metadata.write(_state, 'complete', inExecutor: tx);
        await _metadata.write(
          'legacy_feature_migration_counts',
          jsonEncode({
            'tasks': tasks.length,
            'history': history.length,
            'habits': habits.length,
            'pomodoros': pomodoros.length,
            'recent': recent == null ? 0 : 1,
          }),
          inExecutor: tx,
        );
      });
      return LegacyMigrationResult(
        LegacyMigrationStatus.completed,
        fingerprint: fingerprint,
      );
    } on _AuthorizationRevoked {
      return LegacyMigrationResult(
        LegacyMigrationStatus.failedRetryable,
        fingerprint: fingerprint,
      );
    } on _AlreadyClaimed {
      return LegacyMigrationResult(
        LegacyMigrationStatus.claimedByAnotherAccount,
        fingerprint: fingerprint,
      );
    } on _ExistingRecords {
      return LegacyMigrationResult(
        LegacyMigrationStatus.blockedByExistingRecords,
        fingerprint: fingerprint,
      );
    } on _InvalidMetadata {
      await _metadata.recordDiagnostic(
        _diagnostic,
        jsonEncode({'status': 'inconsistent_migration_metadata'}),
      );
      return LegacyMigrationResult(
        LegacyMigrationStatus.blockedByCorruption,
        fingerprint: fingerprint,
      );
    } on Object catch (error) {
      if (classifyDatabaseFailure(error).kind == DatabaseFailureKind.busy) {
        // A second connection can briefly observe SQLITE_BUSY while the winning
        // ownership transaction commits. Retry the state check; never write a
        // diagnostic through the same lock and obscure the original outcome.
        if (retry < 3) {
          await Future<void>.delayed(Duration(milliseconds: 10 * (retry + 1)));
          return _migrate(
            explicitlyAuthorizedUid: explicitlyAuthorizedUid,
            authorizedFingerprint: authorizedFingerprint,
            isStillAuthorized: isStillAuthorized,
            retry: retry + 1,
          );
        }
        return LegacyMigrationResult(
          LegacyMigrationStatus.failedRetryable,
          fingerprint: fingerprint,
        );
      }
      await _metadata.recordDiagnostic(
        _diagnostic,
        jsonEncode({'status': 'retryable_failure'}),
      );
      return LegacyMigrationResult(
        LegacyMigrationStatus.failedRetryable,
        fingerprint: fingerprint,
      );
    }
  }

  List<T> _list<T>(
    String? raw,
    String key,
    T Function(Map<String, dynamic>) decode,
  ) {
    if (raw == null || raw.isEmpty) return <T>[];
    late final Object? value;
    try {
      value = jsonDecode(raw);
    } on Object {
      throw _LegacyDataError(key, 0);
    }
    if (value is! List) throw _LegacyDataError(key, 0);
    final result = <T>[];
    for (var i = 0; i < value.length; i++) {
      try {
        final item = value[i];
        if (item is! Map) throw const FormatException();
        result.add(decode(Map<String, dynamic>.from(item)));
      } on Object {
        throw _LegacyDataError(key, i);
      }
    }
    return result;
  }

  void _validateTaskRaw(Map<String, dynamic> value) {
    if (value['taskId'] is! int ||
        (value['taskId'] as int) < 0 ||
        value['title'] is! String ||
        value['dateTime'] is! String ||
        value['description'] is! String ||
        value['tags'] is! String ||
        value['isRepeat'] is! bool ||
        value['isTime'] is! bool ||
        value['isChecked'] is! bool) {
      throw const FormatException();
    }
    DateTime.parse(value['dateTime'] as String);
  }

  void _validatePomodoroRaw(Map<String, dynamic> value) {
    if (value['pomodoroId'] is! int ||
        value['title'] is! String ||
        value['session'] is! int ||
        value['durationMinutes'] is! int) {
      throw const FormatException();
    }
  }

  void _validateHabitRaw(Map<String, dynamic> value) {
    // HabitModel's backwards-compatible decoder repairs malformed arrays. Migration is stricter.
    if (value['habitId'] is! int ||
        (value['habitId'] as int) < 0 ||
        value['durationDays'] is! int ||
        value['timeOfDay'] is! String ||
        value['iconImg'] is! String ||
        value['title'] is! String ||
        value['goals'] is! String ||
        value['dayList'] is! List ||
        value['checkedDays'] is! List ||
        value['openDays'] is! List) {
      throw const FormatException();
    }
    final duration = value['durationDays'] as int;
    final checkedDays = value['checkedDays'] as List;
    final openDays = value['openDays'] as List;
    if (duration < 1 ||
        duration > 100 ||
        checkedDays.length != duration ||
        openDays.length != duration ||
        checkedDays.any((item) => item is! bool) ||
        openDays.any((item) => item is! bool)) {
      throw const FormatException();
    }
    DateTime.parse(value['timeOfDay'] as String);
    final weekdays = <int>{};
    for (final day in value['dayList'] as List) {
      if (day is! int || day < 1 || day > 7 || !weekdays.add(day)) {
        throw const FormatException();
      }
    }
    for (final field in ['missed', 'streak', 'streakLeft']) {
      if (value[field] is! int) throw const FormatException();
    }
    for (final field in ['scheduleVersion', 'legacyMissed']) {
      if (value[field] != null && value[field] is! int) {
        throw const FormatException();
      }
    }
    final occurrences = value['occurrences'];
    if (occurrences != null) {
      if (occurrences is! List) throw const FormatException();
      final occurrenceIds = <String>{};
      final occurrenceDays = <int>{};
      for (final item in occurrences) {
        if (item is! Map ||
            item['id'] is! String ||
            item['dayNumber'] is! num) {
          throw const FormatException();
        }
        if ((item['dayNumber'] as num) != (item['dayNumber'] as num).toInt()) {
          throw const FormatException();
        }
        final occurrenceId = item['id'] as String;
        final dayNumber = (item['dayNumber'] as num).toInt();
        if (occurrenceId.isEmpty ||
            dayNumber < 1 ||
            dayNumber > duration ||
            !occurrenceIds.add(occurrenceId) ||
            !occurrenceDays.add(dayNumber)) {
          throw const FormatException();
        }
        if (item['scheduledAt'] != null) {
          DateTime.parse(item['scheduledAt'] as String);
        }
        if (item['completedAt'] != null) {
          DateTime.parse(item['completedAt'] as String);
        }
      }
    }
  }

  HabitModel _habitFromLegacyRaw(Map<String, dynamic> value) {
    final rawOccurrences = value['occurrences'];
    final occurrences = rawOccurrences is List
        ? rawOccurrences
            .map((record) => Map<String, dynamic>.from(record as Map))
            .toList(growable: false)
        : const <Map<String, dynamic>>[];
    return HabitModel(
      habitId: value['habitId'] as int,
      iconImg: value['iconImg'] as String,
      title: value['title'] as String,
      goals: value['goals'] as String,
      timeOfDay: DateTime.parse(value['timeOfDay'] as String),
      durationDays: value['durationDays'] as int,
      missed: value['missed'] as int,
      streak: value['streak'] as int,
      streakLeft: value['streakLeft'] as int,
      dayList: (value['dayList'] as List).cast<int>(),
      checkedDays: (value['checkedDays'] as List).cast<bool>(),
      openDays: (value['openDays'] as List).cast<bool>(),
      occurrences: occurrences,
      scheduleVersion: value['scheduleVersion'] as int? ?? 0,
      legacyMissed: value['legacyMissed'] as int? ?? 0,
    );
  }

  void _unique(Iterable<int> ids, String collection) {
    if (ids.toSet().length != ids.length) throw _LegacyDataError(collection, 0);
  }

  bool _isEmptyPomodoro(PomodoroModel value) =>
      value.pomodoroId == 0 &&
      value.title.isEmpty &&
      value.session == 0 &&
      value.durationMinutes == 0;

  String _fingerprint(Map<String, String?> data) {
    // Stable FNV-1a fingerprint for change detection, not authentication or integrity proof.
    var hash = 0xcbf29ce484222325;
    for (final key in data.keys.toList()..sort()) {
      for (final byte
          in utf8.encode('$key\u0000${data[key] ?? '<missing>'}\u0000')) {
        hash = ((hash ^ byte) * 0x100000001b3) & 0xffffffffffffffff;
      }
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  bool _snapshotHasRecords(Map<String, String?> data) {
    const collectionKeys = [
      '__todos_collection_key__',
      '__todos_history_collection_key__',
      '__habits_collection_key__',
      '__pomodoros_collection_key__',
    ];
    for (final key in collectionKeys) {
      final raw = data[key];
      if (raw == null || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! List || decoded.isNotEmpty) return true;
      } on Object {
        return true;
      }
    }
    final recent = data['__pomodoroRl_collection_key__'];
    if (recent == null || recent.isEmpty) return false;
    try {
      final decoded = jsonDecode(recent);
      if (decoded is! Map) return true;
      final value = Map<String, dynamic>.from(decoded);
      return value['pomodoroId'] != 0 ||
          value['title'] != '' ||
          value['session'] != 0 ||
          value['durationMinutes'] != 0;
    } on Object {
      return true;
    }
  }
}

class _LegacyDataError implements Exception {
  const _LegacyDataError(this.collection, this.index);
  final String collection;
  final int index;
}

class _AlreadyClaimed implements Exception {}

class _ExistingRecords implements Exception {}

class _InvalidMetadata implements Exception {}

class _AuthorizationRevoked implements Exception {}
