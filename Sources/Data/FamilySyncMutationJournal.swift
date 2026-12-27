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
            && enqueuedAt.timeIntervalSince1970.isFinite
            && (lastError.map {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 500
            } ?? true)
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
            guard Self.payloadMatchesRecordIdentity(entry) else {
                throw JournalError.payloadIdentityMismatch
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
        return Self.isValidOccurrenceDateKey(dateKey)
    }

    /// Date keys are used for both upserts and tombstones. Validate a real
    /// Gregorian date here so malformed delete identities cannot enter the outbox.
    private static func isValidOccurrenceDateKey(_ dateKey: String) -> Bool {
        guard dateKey.utf8.count == 8,
              dateKey.utf8.allSatisfy({ (48...57).contains($0) }),
              let year = Int(dateKey.prefix(4)),
              let month = Int(dateKey.dropFirst(4).prefix(2)),
              let day = Int(dateKey.suffix(2)),
              year >= 1,
              let timeZone = TimeZone(secondsFromGMT: 0) else {
            return false
        }

        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let parsedDate = gregorian.date(from: components) else { return false }
        return gregorian.component(.year, from: parsedDate) == year
            && gregorian.component(.month, from: parsedDate) == month
            && gregorian.component(.day, from: parsedDate) == day
    }

    /// The record key stores the occurrence's local calendar day, while the
    /// payload stores an absolute instant. Without the series timezone in this
    /// payload, validate only the full legal UTC-offset envelope (-14h...+12h).
    /// This catches unrelated/tampered dates without rejecting legitimate zones.
    private static func occurrenceTimestamp(_ timestamp: Double, isPlausibleFor dateKey: String) -> Bool {
        guard timestamp.isFinite,
              let year = Int(dateKey.prefix(4)),
              let month = Int(dateKey.dropFirst(4).prefix(2)),
              let day = Int(dateKey.suffix(2)),
              let utc = TimeZone(secondsFromGMT: 0) else { return false }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let dayStart = calendar.date(from: components),
              let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
            return false
        }
        let instant = Date(timeIntervalSinceReferenceDate: timestamp)
        return instant >= dayStart.addingTimeInterval(-14 * 60 * 60)
            && instant < nextDay.addingTimeInterval(12 * 60 * 60)
    }

    /// Validate that an upsert payload describes the exact record key it
    /// claims to represent. This catches stale or tampered payloads before
    /// a restored journal can ever be handed to a future sync transport.
    private static func payloadMatchesRecordIdentity(_ entry: FamilySyncJournalEntry) -> Bool {
        guard entry.operation == .upsert else { return entry.payload == nil }
        guard let payload = entry.payload,
              let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            return false
        }

        guard let familyID = UUID(uuidString: entry.familyScope) else { return false }

        if entry.recordType == CloudKitRecordIdentity.RecordType.occurrenceException
            || entry.recordType == CloudKitRecordIdentity.RecordType.occurrenceOverride {
            let prefix = entry.recordType + "-"
            guard entry.recordName.hasPrefix(prefix) else { return false }
            let suffix = String(entry.recordName.dropFirst(prefix.count))
            guard suffix.count == 45,
                  let seriesID = UUID(uuidString: String(suffix.prefix(36))),
                  let payloadSeries = object["seriesID"] as? String,
                  UUID(uuidString: payloadSeries) == seriesID,
                  let occurrenceDate = object["occurrenceDate"] as? NSNumber,
                  occurrenceDate.doubleValue.isFinite else {
                return false
            }

            let dateKey = String(suffix.suffix(8))
            guard Self.isValidOccurrenceDateKey(dateKey),
                  Self.occurrenceTimestamp(occurrenceDate.doubleValue, isPlausibleFor: dateKey) else {
                return false
            }

            if entry.recordType == CloudKitRecordIdentity.RecordType.occurrenceOverride {
                guard let item = object["item"] as? [String: Any],
                      let itemID = item["id"] as? String,
                      UUID(uuidString: itemID) == seriesID,
                      let itemFamilyID = item["family_id"] as? String,
                      UUID(uuidString: itemFamilyID) == familyID,
                      let itemKind = item["kind"] as? String,
                      !["health_visit", "dentist", "medication"].contains(itemKind) else {
                    return false
                }
            }
            return true
        }

        guard let rawID = object["id"] as? String,
              let payloadID = UUID(uuidString: rawID) else { return false }
        let expectedID: UUID
        if entry.recordType == CloudKitRecordIdentity.RecordType.family {
            expectedID = familyID
        } else {
            let prefix = entry.recordType + "-"
            guard entry.recordName.hasPrefix(prefix),
                  let parsed = UUID(uuidString: String(entry.recordName.dropFirst(prefix.count))) else {
                return false
            }
            expectedID = parsed
        }
        guard payloadID == expectedID else { return false }

        switch entry.recordType {
        case CloudKitRecordIdentity.RecordType.member,
             CloudKitRecordIdentity.RecordType.calendarItem:
            guard let rawFamilyID = object["family_id"] as? String,
                  UUID(uuidString: rawFamilyID) == familyID else { return false }

        case CloudKitRecordIdentity.RecordType.shoppingItem:
            guard let rawListID = object["list_id"] as? String,
                  UUID(uuidString: rawListID) == familyID else { return false }

        case CloudKitRecordIdentity.RecordType.message:
            guard object["kind"] as? String == "family",
                  let conversationID = object["conversation_id"] as? String,
                  !conversationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let senderID = object["sender_id"] as? String,
                  UUID(uuidString: senderID) != nil else { return false }

        default:
            break
        }
        return true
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

        // Build and validate a candidate first so a rejected payload never
        // mutates the caller's journal, even when enqueue is used directly.
        var candidate = self
        // Coalesce unsent changes for one record. A delete supersedes an
        // upsert and a later upsert supersedes an unsent delete.
        if let index = candidate.entries.firstIndex(where: {
            $0.recordType == entry.recordType && $0.recordName == entry.recordName
        }) {
            guard candidate.entries[index].familyScope == entry.familyScope else {
                throw JournalError.recordIdentityScopeConflict
            }
            // The replacement represents a newer local mutation. Move it to
            // the tail so coalescing cannot reorder it ahead of intervening records.
            candidate.entries.remove(at: index)
            candidate.entries.append(entry)
        } else {
            candidate.entries.append(entry)
        }

        guard let familyID = UUID(uuidString: entry.familyScope) else {
            throw JournalError.familyUnavailable
        }
        try candidate.validate(for: familyID)
        self = candidate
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
        case payloadIdentityMismatch
    }
}
