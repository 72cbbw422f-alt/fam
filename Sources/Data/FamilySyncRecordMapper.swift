import Foundation

/// Converts explicitly approved, family-scoped domain values into outbox entries.
/// This mapper is deliberately allow-list based: health records, health reminders,
/// invitations, account links, access grants and private favorites have no mapping.
enum FamilySyncRecordMapper {
    enum MappingError: Error, Equatable {
        case familyScopeMismatch
        case healthRelatedCalendarItemNotShareable
        case recurrenceRequiresExceptionMapping
        case invalidOccurrenceException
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
        if value.recurrenceFrequency != .none || value.isRecurringYearly {
            guard let identifier = value.recurrenceTimeZoneIdentifier,
                  TimeZone(identifier: identifier) != nil else {
                throw MappingError.invalidOccurrenceException
            }
        }
        return try makeEntry(value, recordType: CloudKitRecordIdentity.RecordType.calendarItem,
                             id: value.id, familyID: familyID)
    }


    private static func makeOccurrenceEntry<T: Encodable>(
        _ value: T,
        recordType: String,
        seriesID: UUID,
        occurrenceDate: Date,
        timeZoneIdentifier: String,
        familyID: UUID
    ) throws -> FamilySyncJournalEntry {
        guard occurrenceDate.timeIntervalSince1970.isFinite,
              TimeZone(identifier: timeZoneIdentifier) != nil else {
            throw MappingError.invalidOccurrenceException
        }
        let payload = try JSONEncoder().encode(value)
        let recordName = CloudKitRecordIdentity.occurrenceRecordName(
            seriesID: seriesID, occurrenceDate: occurrenceDate,
            timeZoneIdentifier: timeZoneIdentifier, recordType: recordType
        )
        return FamilySyncJournalEntry(
            recordType: recordType,
            recordName: recordName,
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .upsert,
            payload: payload
        )
    }

    private static func validateOccurrenceDate(
        _ date: Date,
        series: FamilyItem,
        timeZoneIdentifier: String
    ) -> Bool {
        guard date.timeIntervalSince1970.isFinite,
              let timeZone = TimeZone(identifier: timeZoneIdentifier) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.startOfDay(for: date)
        guard let projected = DashboardViewModel.project([series], from: day).first else {
            return false
        }
        return calendar.isDate(projected.startsAt, inSameDayAs: date)
    }

    static func occurrenceException(
        _ value: FamilyOccurrenceException,
        series: FamilyItem,
        familyID: UUID
    ) throws -> FamilySyncJournalEntry {
        guard series.familyID == familyID,
              value.seriesID == series.id,
              series.recurrenceFrequency != .none || series.isRecurringYearly,
              let timeZone = series.recurrenceTimeZoneIdentifier,
              validateOccurrenceDate(value.occurrenceDate, series: series, timeZoneIdentifier: timeZone) else {
            throw MappingError.invalidOccurrenceException
        }
        return try makeOccurrenceEntry(
            value,
            recordType: CloudKitRecordIdentity.RecordType.occurrenceException,
            seriesID: value.seriesID,
            occurrenceDate: value.occurrenceDate,
            timeZoneIdentifier: timeZone,
            familyID: familyID
        )
    }

    static func occurrenceOverride(
        _ value: FamilyOccurrenceOverride,
        series: FamilyItem,
        familyID: UUID
    ) throws -> FamilySyncJournalEntry {
        guard series.familyID == familyID,
              series.recurrenceFrequency != .none || series.isRecurringYearly,
              value.seriesID == series.id,
              value.item.id == series.id,
              value.item.familyID == familyID,
              value.item.recurrenceFrequency == .none,
              !value.item.isRecurringYearly,
              ![FamilyItemKind.healthVisit, .dentist, .medication].contains(value.item.kind),
              let timeZone = series.recurrenceTimeZoneIdentifier,
              validateOccurrenceDate(value.occurrenceDate, series: series, timeZoneIdentifier: timeZone),
              value.item.startsAt.timeIntervalSince1970.isFinite,
              value.item.endsAt?.timeIntervalSince1970.isFinite ?? true else {
            throw MappingError.invalidOccurrenceException
        }
        return try makeOccurrenceEntry(
            value,
            recordType: CloudKitRecordIdentity.RecordType.occurrenceOverride,
            seriesID: value.seriesID,
            occurrenceDate: value.occurrenceDate,
            timeZoneIdentifier: timeZone,
            familyID: familyID
        )
    }

    static func occurrenceDeletion(
        seriesID: UUID,
        occurrenceDate: Date,
        timeZoneIdentifier: String,
        recordType: String,
        familyID: UUID
    ) throws -> FamilySyncJournalEntry {
        guard [CloudKitRecordIdentity.RecordType.occurrenceException,
               CloudKitRecordIdentity.RecordType.occurrenceOverride].contains(recordType),
              occurrenceDate.timeIntervalSince1970.isFinite,
              TimeZone(identifier: timeZoneIdentifier) != nil else {
            throw MappingError.invalidOccurrenceException
        }
        let recordName = CloudKitRecordIdentity.occurrenceRecordName(
            seriesID: seriesID, occurrenceDate: occurrenceDate,
            timeZoneIdentifier: timeZoneIdentifier, recordType: recordType
        )
        return FamilySyncJournalEntry(
            recordType: recordType,
            recordName: recordName,
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .delete
        )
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
