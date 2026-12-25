import Foundation

/// Deterministic CloudKit record names shared by every device in one family.
/// Keep this mapping independent of CloudKit so identity rules can be tested
/// before the app target receives its iCloud entitlement.
enum CloudKitRecordIdentity {
    enum RecordType {
        static let family = "Family"
        static let member = "FamilyMember"
        static let calendarItem = "CalendarItem"
        static let occurrenceException = "OccurrenceException"
        static let occurrenceOverride = "OccurrenceOverride"
        static let shoppingItem = "ShoppingItem"
        static let giftIdea = "GiftIdea"
        static let christmasGift = "ChristmasGift"
        static let message = "FamilyMessage"
        static let notification = "FamilyNotification"
        static let healthRecord = "HealthRecord"
        static let healthPrescription = "HealthPrescription"
        static let medicationPickup = "MedicationPickup"
        static let healthReminder = "HealthReminder"
    }

    /// UUID-backed records use a stable, type-prefixed name. The same logical
    /// record therefore resolves to the same CloudKit ID on both iPhones.
    static func recordName(type: String, id: UUID) -> String {
        "\(type)-\(id.uuidString.lowercased())"
    }

    /// Occurrence exceptions are identified by their series and original
    /// scheduled date, not by the replacement date after a move.
    static func occurrenceRecordName(seriesID: UUID, occurrenceDate: Date,
                                     timeZoneIdentifier: String,
                                     recordType: String = "OccurrenceException") -> String {
        guard let timeZone = TimeZone(identifier: timeZoneIdentifier) else {
            preconditionFailure("A valid persisted IANA time zone is required for occurrence identity.")
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: occurrenceDate)
        let dayKey = String(
            format: "%04d%02d%02d",
            components.year ?? 0, components.month ?? 0, components.day ?? 0
        )
        return "\(recordType)-\(seriesID.uuidString.lowercased())-\(dayKey)"
    }

    static func occurrenceOverrideRecordName(seriesID: UUID, occurrenceDate: Date,
                                             timeZoneIdentifier: String) -> String {
        occurrenceRecordName(
            seriesID: seriesID, occurrenceDate: occurrenceDate,
            timeZoneIdentifier: timeZoneIdentifier, recordType: "OccurrenceOverride"
        )
    }

    /// Produces the stable identity tuple used when mapping a domain object
    /// into a CloudKit record. Family scope is explicit and must be checked
    /// before accepting data returned from a shared database.
    static func identity(type: String, id: UUID, familyID: UUID) -> CloudKitRecordKey {
        CloudKitRecordKey(
            recordType: type,
            recordName: recordName(type: type, id: id),
            familyScope: familyScope(familyID)
        )
    }

    /// A shared record must always carry the family scope separately from its
    /// stable record name; callers use this value for authorization checks.
    static func familyScope(_ familyID: UUID) -> String {
        familyID.uuidString.lowercased()
    }
}

/// CloudKit-neutral value object. Keeping the key independent of CKRecord
/// makes identity and family-boundary rules testable without iCloud entitlements.
struct CloudKitRecordKey: Equatable {
    let recordType: String
    let recordName: String
    let familyScope: String
}
