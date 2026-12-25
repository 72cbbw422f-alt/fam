import Foundation

/// Converts explicitly approved, family-scoped domain values into outbox entries.
/// This mapper is deliberately allow-list based: health records, health reminders,
/// invitations, account links, access grants and private favorites have no mapping.
enum FamilySyncRecordMapper {
    enum MappingError: Error, Equatable {
        case familyScopeMismatch
        case healthRelatedCalendarItemNotShareable
        case recurrenceRequiresExceptionMapping
        case emptyMessageConversation
        case privateMessageNotShareable
    }

    private static func makeEntry<T: Encodable>(
        _ value: T,
        recordType: String,
        id: UUID,
        familyID: UUID,
        encoder: JSONEncoder = JSONEncoder()
    ) throws -> FamilySyncJournalEntry {
        let payload = try encoder.encode(value)
        let identity = CloudKitRecordIdentity.identity(type: recordType, id: id, familyID: familyID)
        return FamilySyncJournalEntry(
            recordType: identity.recordType,
            recordName: identity.recordName,
            familyScope: identity.familyScope,
            operation: .upsert,
            payload: payload
        )
    }

    static func family(_ value: Family) throws -> FamilySyncJournalEntry {
        try makeEntry(value, recordType: CloudKitRecordIdentity.RecordType.family,
                      id: value.id, familyID: value.id)
    }

    static func member(_ value: FamilyMember, familyID: UUID) throws -> FamilySyncJournalEntry {
        guard value.familyID == familyID else { throw MappingError.familyScopeMismatch }
        return try makeEntry(value, recordType: CloudKitRecordIdentity.RecordType.member,
                             id: value.id, familyID: familyID)
    }

    static func calendarItem(_ value: FamilyItem, familyID: UUID) throws -> FamilySyncJournalEntry {
        guard value.familyID == familyID else { throw MappingError.familyScopeMismatch }
        guard ![FamilyItemKind.healthVisit, .dentist, .medication].contains(value.kind) else {
            throw MappingError.healthRelatedCalendarItemNotShareable
        }
        guard value.recurrenceFrequency == .none, !value.isRecurringYearly else {
            throw MappingError.recurrenceRequiresExceptionMapping
        }
        return try makeEntry(value, recordType: CloudKitRecordIdentity.RecordType.calendarItem,
                             id: value.id, familyID: familyID)
    }

    static func shoppingItem(_ value: ShoppingItem, familyID: UUID) throws -> FamilySyncJournalEntry {
        guard value.listID == familyID else { throw MappingError.familyScopeMismatch }
        return try makeEntry(value, recordType: CloudKitRecordIdentity.RecordType.shoppingItem,
                             id: value.id, familyID: familyID)
    }

    static func giftIdea(_ value: GiftIdea, familyID: UUID) throws -> FamilySyncJournalEntry {
        try makeEntry(value, recordType: CloudKitRecordIdentity.RecordType.giftIdea,
                      id: value.id, familyID: familyID)
    }

    static func christmasGift(_ value: ChristmasGift, familyID: UUID) throws -> FamilySyncJournalEntry {
        try makeEntry(value, recordType: CloudKitRecordIdentity.RecordType.christmasGift,
                      id: value.id, familyID: familyID)
    }

    static func message(_ value: FamilyMessage, familyID: UUID) throws -> FamilySyncJournalEntry {
        guard value.kind == .family else { throw MappingError.privateMessageNotShareable }
        guard !value.conversationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MappingError.emptyMessageConversation
        }
        return try makeEntry(value, recordType: CloudKitRecordIdentity.RecordType.message,
                             id: value.id, familyID: familyID)
    }

    static func deletion(recordType: String, id: UUID, familyID: UUID) -> FamilySyncJournalEntry {
        let identity = CloudKitRecordIdentity.identity(type: recordType, id: id, familyID: familyID)
        return FamilySyncJournalEntry(
            recordType: identity.recordType,
            recordName: identity.recordName,
            familyScope: identity.familyScope,
            operation: .delete
        )
    }
}
