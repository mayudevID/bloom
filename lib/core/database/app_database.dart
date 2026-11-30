import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'database_schema.dart';
import 'database_exceptions.dart';

typedef DatabaseOpener = Future<Database> Function(
  String path, {
  required int version,
  required OnDatabaseConfigureFn onConfigure,
  required OnDatabaseCreateFn onCreate,
  required Future<void> Function(Database db, int oldVersion, int newVersion)
      onUpgrade,
});

/// Owns a single SQLite connection. It is deliberately not installed in app startup yet.
class AppDatabase {
  AppDatabase({
    String? databasePath,
    DatabaseOpener? opener,
    DatabaseFactory? factory,
    this.singleInstance = true,
  })  : _databasePath = databasePath,
        _opener = opener,
        _factory = factory ?? databaseFactory;

  static const filename = 'bloom.db';
  final String? _databasePath;
  final DatabaseOpener? _opener;
  final DatabaseFactory _factory;
  final bool singleInstance;
  Future<Database>? _opening;
  Future<void>? _closing;

  Future<Database> get database async {
    final closing = _closing;
    if (closing != null) await closing;
    return _opening ??= _open().catchError(
      (Object error, StackTrace stackTrace) {
        _opening = null;
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
  }

  Future<Database> _open() async {
    final path =
        _databasePath ?? p.join(await _factory.getDatabasesPath(), filename);
    Future<void> configure(Database db) async {
      await db.execute('PRAGMA foreign_keys = ON');
    }

    Future<void> create(Database db, int _) async {
      for (final sql in DatabaseSchema.statements) {
        await db.execute(sql);
      }
    }

    final opener = _opener;
    if (opener != null) {
      return opener(
        path,
        version: DatabaseSchema.version,
        onConfigure: configure,
        onCreate: create,
        onUpgrade: _upgrade,
      );
    }
    return _factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: DatabaseSchema.version,
        singleInstance: singleInstance,
        onConfigure: configure,
        onCreate: create,
        onUpgrade: _upgrade,
      ),
    );
  }

  Future<void> _upgrade(Database db, int oldVersion, int newVersion) async {
    // Future schema changes must use ordered, additive migrations. Never delete a user database.
    for (var version = oldVersion + 1; version <= newVersion; version++) {
      if (version != 1) {
        throw StateError(
          'No database migration registered for schema $version.',
        );
      }
      for (final sql in DatabaseSchema.statements) {
        await db.execute(sql);
      }
    }
  }

  Future<T> transaction<T>(Future<T> Function(Transaction tx) action) async =>
      (await database).transaction(action);

  Future<void> close() async {
    final currentClose = _closing;
    if (currentClose != null) return currentClose;
    final opening = _opening;
    if (opening == null) return;
    late final Future<void> closing;
    closing = opening.then((db) => db.close()).whenComplete(() {
      if (identical(_closing, closing)) {
        _opening = null;
        _closing = null;
      }
    });
    _closing = closing;
    return closing;
  }

  Future<void> deleteForTests() async {
    final db = await database;
    final path = db.path;
    await close();
    await _factory.deleteDatabase(path);
  }
}

/// Provides transaction-bound methods so callers cannot accidentally split atomic work.
class DatabaseTransaction {
  DatabaseTransaction(this.transaction);
  final Transaction transaction;

  Future<int> deleteAccountRows(String table, String userId) {
    validateAccountId(userId);
    return transaction.delete(table, where: 'user_id = ?', whereArgs: [userId]);
  }
}
