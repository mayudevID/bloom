import 'dart:io';

import 'package:bloom/core/database/app_database.dart';
import 'package:bloom/core/database/database_exceptions.dart';
import 'package:bloom/core/database/database_integrity.dart';
import 'package:bloom/core/database/database_schema.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _DatabaseError extends DatabaseException {
  _DatabaseError() : super('constraint failed');
  @override
  int? getResultCode() => 19;
  @override
  Object? get result => null;
  @override
  String toString() => 'DatabaseException(constraint failed)';
}

class _BusyDatabaseError extends DatabaseException {
  _BusyDatabaseError(int resultCode)
      : _resultCode = resultCode,
        super('busy');

  final int _resultCode;

  @override
  int? getResultCode() => _resultCode;
  @override
  Object? get result => null;
  @override
  String toString() => 'DatabaseException(busy)';
}

void main() {
  late Directory directory;
  late AppDatabase appDatabase;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('bloom-integrity-');
    appDatabase = AppDatabase(
      databasePath: '${directory.path}/bloom.db',
      factory: databaseFactoryFfi,
    );
  });

  tearDown(() async {
    await appDatabase.close();
    await directory.delete(recursive: true);
  });

  test('quick and full checks verify structure, version, and foreign keys',
      () async {
    final verifier = DatabaseIntegrityVerifier(appDatabase);
    final quick = await verifier.verify();
    final full = await verifier.verify(level: IntegrityCheckLevel.full);

    expect(quick.status, IntegrityStatus.healthy);
    expect(quick.schemaVersion, DatabaseSchema.version);
    expect(quick.foreignKeysEnabled, isTrue);
    expect(quick.structuralMessages, ['ok']);
    expect(quick.foreignKeyViolationCount, 0);
    expect(full.status, IntegrityStatus.healthy);
    expect(full.level, IntegrityCheckLevel.full);
  });

  test('schema keeps account keys, occurrence foreign keys, and query indexes',
      () async {
    final db = await appDatabase.database;
    final taskColumns = await db.rawQuery("PRAGMA table_info('tasks')");
    final primaryKeyPositions = {
      for (final row in taskColumns)
        if (row['pk'] != 0) row['name']: row['pk'],
    };
    expect(primaryKeyPositions, {'user_id': 1, 'task_id': 2});

    final occurrenceForeignKeys =
        await db.rawQuery("PRAGMA foreign_key_list('habit_occurrences')");
    expect(
      occurrenceForeignKeys.map((row) => [row['from'], row['to']]),
      containsAll([
        ['user_id', 'user_id'],
        ['habit_id', 'habit_id'],
      ]),
    );
    final occurrenceIndexes =
        await db.rawQuery("PRAGMA index_list('habit_occurrences')");
    expect(
      occurrenceIndexes.map((row) => row['name']),
      containsAll([
        'idx_habit_occurrences_schedule',
        'idx_habit_occurrences_progress',
      ]),
    );

    final taskPlan = await db.rawQuery(
      '''EXPLAIN QUERY PLAN SELECT task_id FROM tasks
         WHERE user_id = ? AND is_time = 1 AND is_checked = 0 AND date_time_ms >= ?''',
      ['uid-A', 1000],
    );
    final occurrencePlan = await db.rawQuery(
      '''EXPLAIN QUERY PLAN SELECT occurrence_id FROM habit_occurrences
         WHERE user_id = ? AND habit_id = ? AND scheduled_at_ms >= ?
         AND completed_at_ms IS NULL''',
      ['uid-A', 9, 1000],
    );
    expect(
      taskPlan.map((row) => row['detail'].toString()).join(' '),
      contains('idx_tasks_reminders'),
    );
    expect(
      occurrencePlan.map((row) => row['detail'].toString()).join(' '),
      contains('idx_habit_occurrences_schedule'),
    );
  });

  test('incompatible required schema is reported without modifying it',
      () async {
    final raw = await databaseFactoryFfi.openDatabase(
      '${directory.path}/bloom.db',
      options: OpenDatabaseOptions(
        version: DatabaseSchema.version,
        onCreate: (db, _) => db.execute('CREATE TABLE unrelated (id INTEGER)'),
      ),
    );
    await raw.close();

    final result = await DatabaseIntegrityVerifier(appDatabase).verify();

    expect(result.status, IntegrityStatus.failed);
    expect(result.missingTables, contains('tasks'));
    expect(result.schemaVersion, DatabaseSchema.version);
    expect(File('${directory.path}/bloom.db').existsSync(), isTrue);
  });

  test('foreign key violations are reported after enforcement is reenabled',
      () async {
    final db = await appDatabase.database;
    await db.execute('PRAGMA foreign_keys = OFF');
    await db.insert('habit_occurrences', {
      'user_id': 'uid-A',
      'occurrence_id': 'orphan',
      'habit_id': 900,
      'day_number': 1,
      'payload_json': '{}',
    });
    await db.execute('PRAGMA foreign_keys = ON');

    final result = await DatabaseIntegrityVerifier(appDatabase).verify();

    expect(result.status, IntegrityStatus.failed);
    expect(result.foreignKeyViolationCount, 1);
  });

  test('invalid database format is classified without deleting source file',
      () async {
    final file = File('${directory.path}/bloom.db');
    const contents = 'preserve-this-invalid-database';
    await file.writeAsString(contents);

    final result = await DatabaseIntegrityVerifier(appDatabase).verify();

    expect(result.status, IntegrityStatus.incomplete);
    expect(result.failure, isNotNull);
    expect(file.readAsStringSync(), contents);
    expect(
      result.failure!.kind,
      anyOf(
        DatabaseFailureKind.invalidFormat,
        DatabaseFailureKind.openFailure,
        DatabaseFailureKind.unknown,
      ),
    );
    expect(result.failure!.recoveryAction, isNot(RecoveryAction.retry));
  });

  test('ordinary constraints are not labeled as corruption', () {
    final failure = classifyDatabaseFailure(
      _DatabaseError(),
    );
    expect(failure.kind, DatabaseFailureKind.constraintViolation);
    expect(failure.recoveryAction, RecoveryAction.diagnose);
  });

  test('SQLite busy and locked errors remain retryable', () {
    for (final code in [5, 6]) {
      final failure = classifyDatabaseFailure(_BusyDatabaseError(code));
      expect(failure.kind, DatabaseFailureKind.busy);
      expect(failure.recoveryAction, RecoveryAction.retry);
    }
  });
}
