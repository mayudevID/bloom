import 'package:sqflite/sqflite.dart';
import 'dart:convert';

import '../app_database.dart';

class MigrationMetadataDao {
  MigrationMetadataDao(this.database);
  final AppDatabase database;

  Future<String?> read(String key, {DatabaseExecutor? inExecutor}) async =>
      (await (inExecutor ?? await database.database).query(
        'migration_metadata',
        columns: ['metadata_value'],
        where: 'metadata_key = ?',
        whereArgs: [key],
        limit: 1,
      ))
          .firstOrNull?['metadata_value'] as String?;

  Future<void> write(
    String key,
    String value, {
    DatabaseExecutor? inExecutor,
  }) async {
    final ex = inExecutor ?? await database.database;
    await ex.insert(
      'migration_metadata',
      {
        'metadata_key': key,
        'metadata_value': value,
        'updated_at_ms': DateTime.now().toUtc().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> recordDiagnostic(String key, String sanitizedJson) async {
    // A separate committed write means diagnostics survive an import transaction rollback.
    await write(key, sanitizedJson);
  }

  Future<bool> hasValidCompletion({DatabaseExecutor? inExecutor}) async {
    final rows = await (inExecutor ?? await database.database)
        .query('migration_metadata');
    final values = <String, String>{};
    for (final row in rows) {
      final key = row['metadata_key'];
      final value = row['metadata_value'];
      if (key is! String || value is! String) return false;
      values[key] = value;
    }
    const state = 'legacy_feature_migration_state';
    const owner = 'legacy_feature_migration_owner_uid';
    const fingerprint = 'legacy_feature_migration_fingerprint';
    const version = 'legacy_feature_migration_version';
    const counts = 'legacy_feature_migration_counts';
    const diagnostic = 'legacy_feature_migration_last_diagnostic';
    final migrationKeys = values.keys
        .where((key) => key.startsWith('legacy_feature_migration_'))
        .toSet();
    final expected = {state, owner, fingerprint, version, counts, diagnostic};
    if (migrationKeys.any((key) => !expected.contains(key))) return false;
    final core = {state, owner, fingerprint, version, counts};
    final presentCore = core.where(values.containsKey).toSet();
    if (presentCore.isEmpty) return true;
    if (presentCore.length != core.length || values[state] != 'complete') {
      return false;
    }
    if (values[owner]!.trim().isEmpty ||
        values[version] != '1' ||
        !RegExp(r'^-?[0-9a-f]{1,16}$').hasMatch(values[fingerprint]!)) {
      return false;
    }
    try {
      final decoded = jsonDecode(values[counts]!);
      if (decoded is! Map ||
          decoded.keys.toSet().difference(
            {'tasks', 'history', 'habits', 'pomodoros', 'recent'},
          ).isNotEmpty ||
          decoded.length != 5 ||
          decoded.values.any((value) => value is! int || value < 0)) {
        return false;
      }
      return decoded.values.any((value) => value > 0);
    } on Object {
      return false;
    }
  }
}

extension<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
