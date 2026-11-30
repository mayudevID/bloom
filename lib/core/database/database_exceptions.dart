import 'package:sqflite/sqflite.dart';

class InvalidAccountIdException implements Exception {
  InvalidAccountIdException() : super();
  @override
  String toString() => 'A non-empty account identifier is required.';
}

class DatabaseConflictException implements Exception {
  DatabaseConflictException(this.message);
  final String message;
  @override
  String toString() => message;
}

enum DatabaseFailureKind {
  corruption,
  invalidFormat,
  schemaIncompatibility,
  foreignKeyViolation,
  busy,
  ioFailure,
  constraintViolation,
  openFailure,
  unknown,
}

enum RecoveryAction { retry, diagnose, explicitIntervention }

/// Safe information for callers to select a recovery flow. Never includes SQL
/// arguments or user data.
class DatabaseFailure {
  const DatabaseFailure(this.kind, this.recoveryAction);
  final DatabaseFailureKind kind;
  final RecoveryAction recoveryAction;
}

DatabaseFailure classifyDatabaseFailure(Object error) {
  if (error is! DatabaseException) {
    return const DatabaseFailure(
      DatabaseFailureKind.openFailure,
      RecoveryAction.retry,
    );
  }
  final code = error.getResultCode();
  final primaryCode = code == null ? null : code & 0xff;
  if (code == 787) {
    return const DatabaseFailure(
      DatabaseFailureKind.foreignKeyViolation,
      RecoveryAction.diagnose,
    );
  }
  switch (primaryCode) {
    case 11: // SQLITE_CORRUPT
      return const DatabaseFailure(
        DatabaseFailureKind.corruption,
        RecoveryAction.explicitIntervention,
      );
    case 26: // SQLITE_NOTADB
      return const DatabaseFailure(
        DatabaseFailureKind.invalidFormat,
        RecoveryAction.explicitIntervention,
      );
    case 5: // SQLITE_BUSY
    case 6: // SQLITE_LOCKED
      return const DatabaseFailure(
        DatabaseFailureKind.busy,
        RecoveryAction.retry,
      );
    case 10: // SQLITE_IOERR
    case 13: // SQLITE_FULL
      return const DatabaseFailure(
        DatabaseFailureKind.ioFailure,
        RecoveryAction.explicitIntervention,
      );
    case 19: // SQLITE_CONSTRAINT
      return const DatabaseFailure(
        DatabaseFailureKind.constraintViolation,
        RecoveryAction.diagnose,
      );
    case 17: // SQLITE_SCHEMA
      return const DatabaseFailure(
        DatabaseFailureKind.schemaIncompatibility,
        RecoveryAction.explicitIntervention,
      );
  }
  final message = error.toString().toLowerCase();
  if (message.contains('foreign key')) {
    return const DatabaseFailure(
      DatabaseFailureKind.foreignKeyViolation,
      RecoveryAction.diagnose,
    );
  }
  return const DatabaseFailure(
    DatabaseFailureKind.unknown,
    RecoveryAction.diagnose,
  );
}

void validateAccountId(String userId) {
  if (userId.trim().isEmpty) throw InvalidAccountIdException();
}
