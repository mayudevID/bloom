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
}
