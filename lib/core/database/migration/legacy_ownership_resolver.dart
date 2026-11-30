enum LegacyOwnershipStatus {
  authorized,
  noLegacyData,
  unresolved,
  conflictingEvidence,
  alreadyMigrated,
  claimedByAnotherAccount,
}

class LegacyOwnershipDecision {
  const LegacyOwnershipDecision({required this.status, this.ownerUid});
  const LegacyOwnershipDecision.authorized(String uid)
      : status = LegacyOwnershipStatus.authorized,
        ownerUid = uid;
  final LegacyOwnershipStatus status;
  final String? ownerUid;
}

/// Phase 2 accepts only an explicit authorization, never the current Firebase user implicitly.
abstract class LegacyOwnershipResolver {
  Future<LegacyOwnershipDecision> resolve({
    required bool hasData,
    required String? requestedUid,
  });
}

class ExplicitLegacyOwnershipResolver implements LegacyOwnershipResolver {
  const ExplicitLegacyOwnershipResolver({this.conflictingEvidence = false});
  final bool conflictingEvidence;
  @override
  Future<LegacyOwnershipDecision> resolve({
    required bool hasData,
    required String? requestedUid,
  }) async {
    if (!hasData) {
      return const LegacyOwnershipDecision(
        status: LegacyOwnershipStatus.noLegacyData,
      );
    }
    if (conflictingEvidence) {
      return const LegacyOwnershipDecision(
        status: LegacyOwnershipStatus.conflictingEvidence,
      );
    }
    if (requestedUid == null || requestedUid.trim().isEmpty) {
      return const LegacyOwnershipDecision(
        status: LegacyOwnershipStatus.unresolved,
      );
    }
    return LegacyOwnershipDecision.authorized(requestedUid);
  }
}
