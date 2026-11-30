import 'package:firebase_auth/firebase_auth.dart';

import 'account_context.dart';
import 'app_database.dart';
import 'database_integrity.dart';
import 'migration/legacy_data_migrator.dart';
import 'migration/migration_result.dart';
import 'sqlite_feature_apis.dart';

enum AccountStorageStatus {
  active,
  ownershipRequired,
  blocked,
  cancelled,
}

class AccountStorageResult {
  const AccountStorageResult({
    required this.status,
    this.preview,
    this.migrationStatus,
    this.integrity,
    this.retryAllowed = false,
  });

  final AccountStorageStatus status;
  final LegacyMigrationPreview? preview;
  final LegacyMigrationStatus? migrationStatus;
  final DatabaseIntegrityResult? integrity;
  final bool retryAllowed;
}

/// Performs the only production transition from legacy preferences to active
/// account-scoped feature repositories.
class AccountStorageLifecycle {
  AccountStorageLifecycle({
    required this.database,
    required this.session,
    required this.repositories,
    required this.migrator,
    required FirebaseAuth firebaseAuth,
  }) : _firebaseAuth = firebaseAuth;

  final AppDatabase database;
  final AccountContextSession session;
  final AccountFeatureRepositories repositories;
  final LegacyDataMigrator migrator;
  final FirebaseAuth _firebaseAuth;
  int _attempt = 0;

  Future<AccountStorageResult> activate(
    String uid, {
    String? authorizedFingerprint,
  }) async {
    final attempt = ++_attempt;
    session.invalidate();
    if (!_isCurrent(attempt, uid)) {
      return const AccountStorageResult(status: AccountStorageStatus.cancelled);
    }

    final integrity = await DatabaseIntegrityVerifier(database).verify();
    if (!_isCurrent(attempt, uid)) {
      return const AccountStorageResult(status: AccountStorageStatus.cancelled);
    }
    if (!integrity.isHealthy) {
      return AccountStorageResult(
        status: AccountStorageStatus.blocked,
        integrity: integrity,
        retryAllowed: integrity.failure?.recoveryAction.name == 'retry',
      );
    }

    final preview = await migrator.preview();
    if (!_isCurrent(attempt, uid)) {
      return const AccountStorageResult(status: AccountStorageStatus.cancelled);
    }
    if (preview.hasData && authorizedFingerprint == null) {
      return AccountStorageResult(
        status: AccountStorageStatus.ownershipRequired,
        preview: preview,
      );
    }
    final migration = await migrator.migrate(
      explicitlyAuthorizedUid: uid,
      authorizedFingerprint: authorizedFingerprint,
      isStillAuthorized: () => _isCurrent(attempt, uid),
    );
    if (!_isCurrent(attempt, uid)) {
      return const AccountStorageResult(status: AccountStorageStatus.cancelled);
    }

    switch (migration.status) {
      case LegacyMigrationStatus.noLegacyData:
      case LegacyMigrationStatus.alreadyCompleted:
      case LegacyMigrationStatus.claimedByAnotherAccount:
      case LegacyMigrationStatus.completed:
        break;
      case LegacyMigrationStatus.ownershipRequired:
        return AccountStorageResult(
          status: AccountStorageStatus.ownershipRequired,
          preview: await migrator.preview(),
          migrationStatus: migration.status,
        );
      case LegacyMigrationStatus.failedRetryable:
        return AccountStorageResult(
          status: AccountStorageStatus.blocked,
          migrationStatus: migration.status,
          retryAllowed: true,
        );
      case LegacyMigrationStatus.conflictingOwnershipEvidence:
      case LegacyMigrationStatus.blockedByCorruption:
      case LegacyMigrationStatus.blockedByExistingRecords:
        return AccountStorageResult(
          status: AccountStorageStatus.blocked,
          migrationStatus: migration.status,
        );
    }

    if (!_isCurrent(attempt, uid)) {
      return const AccountStorageResult(status: AccountStorageStatus.cancelled);
    }
    final context = session.activate(uid);
    try {
      await Future.wait([
        repositories.tasks.refreshFor(context),
        repositories.taskHistory.refreshFor(context),
        repositories.habits.refreshFor(context),
        repositories.pomodoros.refreshFor(context),
      ]);
    } on Object {
      if (_isCurrent(attempt, uid)) session.invalidate();
      return const AccountStorageResult(
        status: AccountStorageStatus.blocked,
        retryAllowed: true,
      );
    }
    if (!_isCurrent(attempt, uid) || !session.isCurrent(context)) {
      return const AccountStorageResult(status: AccountStorageStatus.cancelled);
    }
    return AccountStorageResult(
      status: AccountStorageStatus.active,
      migrationStatus: migration.status,
    );
  }

  void invalidate() {
    ++_attempt;
    session.invalidate();
  }

  bool _isCurrent(int attempt, String uid) =>
      attempt == _attempt && _firebaseAuth.currentUser?.uid == uid;
}
