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
    let serverModifiedAt: Date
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

    /// Rejects cross-family or cross-record comparisons. Only a timestamp supplied
    /// by CloudKit's server metadata may be passed here; device-authored dates
    /// are not trustworthy ordering signals because device clocks can drift.
    /// Equal server timestamps from distinct mutations require reconciliation.
    static func compare(existing: FamilySyncVersion, incoming: FamilySyncVersion) -> Decision {
        guard existing.recordType == incoming.recordType,
              existing.recordName == incoming.recordName,
              existing.familyScope == incoming.familyScope,
              let familyID = UUID(uuidString: existing.familyScope),
              existing.familyScope == familyID.uuidString.lowercased(),
              existing.serverModifiedAt.timeIntervalSince1970.isFinite,
              incoming.serverModifiedAt.timeIntervalSince1970.isFinite else {
            return .identityMismatch
        }

        if existing.mutationID == incoming.mutationID {
            // A mutation identifier is an idempotency key, not permission to
            // reinterpret a delete as an upsert (or vice versa). Reusing the
            // same key for a different operation is an identity violation.
            return existing.operation == incoming.operation ? .alreadyApplied : .identityMismatch
        }

        if incoming.serverModifiedAt > existing.serverModifiedAt {
            return .acceptIncoming
        }
        if incoming.serverModifiedAt < existing.serverModifiedAt {
            return .keepExisting
        }

        return .concurrentConflict
    }
}
