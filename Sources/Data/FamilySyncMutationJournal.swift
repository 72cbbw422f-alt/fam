import Foundation

/// A durable, CloudKit-neutral outbox entry. Payloads are opaque encoded
/// domain records; health collections must never be added to this journal.
struct FamilySyncJournalEntry: Codable, Equatable, Identifiable {
    enum Operation: String, Codable, Equatable {
        case upsert
        case delete
    }

    let mutationID: UUID
    let recordType: String
    let recordName: String
    let familyScope: String
    let operation: Operation
    let payload: Data?
    let enqueuedAt: Date
    var attemptCount: Int
    var lastError: String?

    var id: UUID { mutationID }

    init(
        mutationID: UUID = UUID(),
        recordType: String,
        recordName: String,
        familyScope: String,
        operation: Operation,
        payload: Data? = nil,
        enqueuedAt: Date = .now,
        attemptCount: Int = 0,
        lastError: String? = nil
    ) {
        self.mutationID = mutationID
        self.recordType = recordType
        self.recordName = recordName
        self.familyScope = familyScope
        self.operation = operation
        self.payload = payload
        self.enqueuedAt = enqueuedAt
        self.attemptCount = max(0, attemptCount)
        self.lastError = lastError
    }

    var hasValidIdentity: Bool {
        !recordType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !recordName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !familyScope.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (operation == .delete ? payload == nil : payload != nil)
    }

    var hasValidMetadata: Bool {
        attemptCount >= 0
            && (lastError.map { !$0.isEmpty && $0.count <= 500 } ?? true)
    }
}

/// Ordered local outbox value. It is intentionally not connected to network
/// transport yet: enqueue/acknowledgement must be persisted atomically with
/// the local family snapshot before any CloudKit worker can consume it.
struct FamilySyncMutationJournal: Codable, Equatable {
    private(set) var entries: [FamilySyncJournalEntry] = []

    var pendingCount: Int { entries.count }

    /// Validate persisted outbox invariants before a snapshot is trusted or replayed.
    func validate(for familyID: UUID?) throws {
        guard !entries.isEmpty || familyID != nil else { return }
        guard let familyID else { throw JournalError.familyUnavailable }
        let expectedScope = CloudKitRecordIdentity.familyScope(familyID)
        var mutationIDs = Set<UUID>()
        var recordIdentities = Set<RecordIdentity>()
        for entry in entries {
            let identity = RecordIdentity(recordType: entry.recordType, recordName: entry.recordName)
            guard entry.hasValidIdentity, entry.hasValidMetadata,
                  entry.familyScope == expectedScope else {
                throw JournalError.invalidEntry
            }
            guard Self.hasShareableRecordIdentity(entry) else {
                throw JournalError.nonShareableRecordType
            }
            guard mutationIDs.insert(entry.mutationID).inserted else {
                throw JournalError.duplicateMutationID
            }
            guard recordIdentities.insert(identity).inserted else {
                throw JournalError.duplicateRecordIdentity
            }
        }
    }

    /// Enforce the same allow-list at enqueue time and when decoding persisted
    /// journals. Health, notification, invitation and account records are not
    /// approved for the family outbox, even if a malformed archive inserts them.
    private static func hasShareableRecordIdentity(_ entry: FamilySyncJournalEntry) -> Bool {
        guard let familyID = UUID(uuidString: entry.familyScope),
              entry.familyScope == familyID.uuidString.lowercased() else { return false }

        let uuidRecordTypes: Set<String> = [
            CloudKitRecordIdentity.RecordType.member,
            CloudKitRecordIdentity.RecordType.calendarItem,
            CloudKitRecordIdentity.RecordType.shoppingItem,
            CloudKitRecordIdentity.RecordType.giftIdea,
            CloudKitRecordIdentity.RecordType.christmasGift,
            CloudKitRecordIdentity.RecordType.message
        ]

        if entry.recordType == CloudKitRecordIdentity.RecordType.family {
            return entry.recordName == CloudKitRecordIdentity.recordName(
                type: CloudKitRecordIdentity.RecordType.family, id: familyID
            )
        }

        if uuidRecordTypes.contains(entry.recordType) {
            let prefix = entry.recordType + "-"
            guard entry.recordName.hasPrefix(prefix) else { return false }
            let suffix = String(entry.recordName.dropFirst(prefix.count))
            guard let id = UUID(uuidString: suffix) else { return false }
            return suffix == id.uuidString.lowercased()
        }

        let occurrenceTypes: Set<String> = [
            CloudKitRecordIdentity.RecordType.occurrenceException,
            CloudKitRecordIdentity.RecordType.occurrenceOverride
        ]
        guard occurrenceTypes.contains(entry.recordType) else { return false }
        let prefix = entry.recordType + "-"
        guard entry.recordName.hasPrefix(prefix) else { return false }
        let suffix = String(entry.recordName.dropFirst(prefix.count))
        guard suffix.count == 45 else { return false }
        let seriesID = String(suffix.prefix(36))
        let dateKey = String(suffix.suffix(8))
        guard let parsedID = UUID(uuidString: seriesID),
              seriesID == parsedID.uuidString.lowercased() else { return false }
        return dateKey.utf8.count == 8 && dateKey.utf8.allSatisfy { (48...57).contains($0) }
    }

    private struct RecordIdentity: Hashable {
        let recordType: String
        let recordName: String
    }

    mutating func enqueue(_ entry: FamilySyncJournalEntry) throws {
        guard entry.hasValidIdentity, entry.hasValidMetadata else {
            throw JournalError.invalidEntry
        }
        guard Self.hasShareableRecordIdentity(entry) else {
            throw JournalError.nonShareableRecordType
        }

        // Mutation IDs are acknowledgement keys and must identify exactly one
        // journal entry. Reusing one could acknowledge unrelated pending records.
        guard !entries.contains(where: { $0.mutationID == entry.mutationID }) else {
            throw JournalError.duplicateMutationID
        }

        // Coalesce unsent changes for one record. A delete supersedes an
        // upsert and a later upsert supersedes an unsent delete.
        if let index = entries.firstIndex(where: {
            $0.recordType == entry.recordType && $0.recordName == entry.recordName
        }) {
            guard entries[index].familyScope == entry.familyScope else {
                throw JournalError.recordIdentityScopeConflict
            }
            // The replacement represents a newer local mutation. Move it to
            // the tail so coalescing cannot reorder it ahead of intervening records.
            entries.remove(at: index)
            entries.append(entry)
        } else {
            entries.append(entry)
        }
    }

    mutating func acknowledge(mutationID: UUID) {
        entries.removeAll { $0.mutationID == mutationID }
    }

    mutating func recordFailure(mutationID: UUID, message: String) {
        guard let index = entries.firstIndex(where: { $0.mutationID == mutationID }) else { return }
        // A persisted or manually constructed retry count may already be Int.max.
        // Saturate instead of trapping on integer overflow during error handling.
        if entries[index].attemptCount < Int.max {
            entries[index].attemptCount += 1
        }
        let cleanMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        entries[index].lastError = cleanMessage.isEmpty ? nil : String(cleanMessage.prefix(500))
    }

    enum JournalError: Error, Equatable {
        case invalidEntry
        case familyUnavailable
        case familyScopeMismatch
        case recordIdentityScopeConflict
        case duplicateMutationID
        case duplicateRecordIdentity
        case nonShareableRecordType
    }
}
