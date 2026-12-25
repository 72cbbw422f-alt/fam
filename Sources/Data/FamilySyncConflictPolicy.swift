import Foundation

/// CloudKit-neutral metadata used to compare two versions of one logical record.
/// This is a decision policy only; it does not persist or upload mutations.
struct FamilySyncVersion: Equatable {
    enum Operation: String, Codable {
        case upsert
        case delete
    }

    let recordType: String
    let recordName: String
    let familyScope: String
    let modifiedAt: Date
    let mutationID: UUID
    let operation: Operation
}

enum FamilySyncConflictPolicy {
    enum Decision: Equatable {
        case acceptIncoming
        case keepExisting
        case alreadyApplied
        case concurrentConflict
        case identityMismatch
    }

    /// Rejects cross-family or cross-record comparisons. Strict timestamp
    /// ordering is safe to apply automatically; equal timestamps from distinct
    /// mutations require explicit reconciliation instead of last-write-wins.
    static func compare(existing: FamilySyncVersion, incoming: FamilySyncVersion) -> Decision {
        guard existing.recordType == incoming.recordType,
              existing.recordName == incoming.recordName,
              existing.familyScope == incoming.familyScope,
              !existing.familyScope.isEmpty else {
            return .identityMismatch
        }

        if existing.mutationID == incoming.mutationID {
            return .alreadyApplied
        }

        if incoming.modifiedAt > existing.modifiedAt {
            return .acceptIncoming
        }
        if incoming.modifiedAt < existing.modifiedAt {
            return .keepExisting
        }

        return .concurrentConflict
    }
}
