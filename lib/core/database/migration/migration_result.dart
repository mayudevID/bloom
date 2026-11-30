enum LegacyMigrationStatus {
  noLegacyData,
  ownershipRequired,
  conflictingOwnershipEvidence,
  alreadyCompleted,
  claimedByAnotherAccount,
  blockedByCorruption,
  blockedByExistingRecords,
  completed,
  failedRetryable,
}

class LegacyMigrationResult {
  const LegacyMigrationResult(
    this.status, {
    this.collection,
    this.recordIndex,
    this.fingerprint,
  });
  final LegacyMigrationStatus status;
  final String? collection;
  final int? recordIndex;
  final String? fingerprint;
}

class LegacyMigrationPreview {
  const LegacyMigrationPreview({
    required this.hasData,
    required this.fingerprint,
  });

  final bool hasData;
  final String fingerprint;
}
