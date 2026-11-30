import 'package:sqflite/sqflite.dart';

import 'app_database.dart';
import 'database_exceptions.dart';
import 'database_schema.dart';

enum IntegrityCheckLevel { quick, full }

enum IntegrityStatus { healthy, failed, incomplete }

class _SchemaGaps {
  const _SchemaGaps(this.tables, this.columns);
  final List<String> tables;
  final Map<String, List<String>> columns;
}

/// Content-free integrity result suitable for diagnostics and recovery UI.
class DatabaseIntegrityResult {
  const DatabaseIntegrityResult({
    required this.status,
    required this.level,
    required this.schemaVersion,
    required this.foreignKeysEnabled,
    required this.structuralMessages,
    required this.foreignKeyViolationCount,
    required this.missingTables,
    required this.missingColumns,
    this.failure,
  });

  final IntegrityStatus status;
  final IntegrityCheckLevel level;
  final int? schemaVersion;
  final bool? foreignKeysEnabled;
  final List<String> structuralMessages;
  final int? foreignKeyViolationCount;
  final List<String> missingTables;
  final Map<String, List<String>> missingColumns;
  final DatabaseFailure? failure;

  bool get isHealthy => status == IntegrityStatus.healthy;
}

/// Run explicitly during initialization diagnostics, migrations, or support
/// workflows. Quick checks are suitable for opt-in initialization; full checks
/// scan the complete database and should not run on every CRUD operation.
/// Foreign-key checks and schema checks are always included at either level.
class DatabaseIntegrityVerifier {
  DatabaseIntegrityVerifier(this.database);
  final AppDatabase database;

  Future<DatabaseIntegrityResult> verify({
    IntegrityCheckLevel level = IntegrityCheckLevel.quick,
  }) async {
    try {
      final db = await database.database;
      final versionRows = await db.rawQuery('PRAGMA user_version');
      final version = _singleInt(versionRows, 'user_version');
      final fkRows = await db.rawQuery('PRAGMA foreign_keys');
      final foreignKeysEnabled = _singleInt(fkRows, 'foreign_keys') == 1;
      final structure = await db.rawQuery(
        level == IntegrityCheckLevel.full
            ? 'PRAGMA integrity_check'
            : 'PRAGMA quick_check',
      );
      final messages = structure
          .map((row) => row.values.first.toString())
          .toList(growable: false);
      final foreignRows = await db.rawQuery('PRAGMA foreign_key_check');
      final missing = await _missingSchema(db);
      final structurallyValid =
          messages.length == 1 && messages.single.toLowerCase() == 'ok';
      final compatible = version == DatabaseSchema.version &&
          missing.tables.isEmpty &&
          missing.columns.values.every((columns) => columns.isEmpty);
      final healthy = structurallyValid &&
          foreignKeysEnabled &&
          foreignRows.isEmpty &&
          compatible;
      return DatabaseIntegrityResult(
        status: healthy ? IntegrityStatus.healthy : IntegrityStatus.failed,
        level: level,
        schemaVersion: version,
        foreignKeysEnabled: foreignKeysEnabled,
        structuralMessages: List.unmodifiable(messages),
        foreignKeyViolationCount: foreignRows.length,
        missingTables: List.unmodifiable(missing.tables),
        missingColumns: Map.unmodifiable({
          for (final entry in missing.columns.entries)
            entry.key: List<String>.unmodifiable(entry.value),
        }),
      );
    } on Object catch (error) {
      return DatabaseIntegrityResult(
        status: IntegrityStatus.incomplete,
        level: level,
        schemaVersion: null,
        foreignKeysEnabled: null,
        structuralMessages: const [],
        foreignKeyViolationCount: null,
        missingTables: const [],
        missingColumns: const {},
        failure: classifyDatabaseFailure(error),
      );
    }
  }

  int _singleInt(List<Map<String, Object?>> rows, String name) {
    if (rows.length != 1 || rows.single[name] is! int) {
      throw StateError('SQLite did not return a valid $name value.');
    }
    return rows.single[name]! as int;
  }

  Future<_SchemaGaps> _missingSchema(DatabaseExecutor db) async {
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    final present = tables.map((row) => row['name'] as String).toSet();
    final missingTables = <String>[];
    final missingColumns = <String, List<String>>{};
    for (final entry in DatabaseSchema.requiredColumns.entries) {
      if (!present.contains(entry.key)) {
        missingTables.add(entry.key);
        continue;
      }
      final rows = await db.rawQuery('PRAGMA table_info(${entry.key})');
      final columns = rows.map((row) => row['name'] as String).toSet();
      missingColumns[entry.key] =
          entry.value.where((column) => !columns.contains(column)).toList();
    }
    return _SchemaGaps(missingTables, missingColumns);
  }
}
