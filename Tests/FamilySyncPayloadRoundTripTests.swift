import XCTest
@testable import Familjen

final class FamilySyncPayloadRoundTripTests: XCTestCase {
    func testMappedFamilyMemberPassesPersistedJournalValidation() throws {
        let familyID = UUID()
        let member = FamilyMember(
            id: UUID(), familyID: familyID, displayName: "Alex",
            role: .member, linkedUserID: nil
        )
        let entry = try FamilySyncRecordMapper.member(member, familyID: familyID)
        var journal = FamilySyncMutationJournal()

        try journal.enqueue(entry)
        XCTAssertNoThrow(try journal.validate(for: familyID))
    }

    func testMappedCalendarItemPassesPersistedJournalValidation() throws {
        let familyID = UUID()
        let item = FamilyItem(
            id: UUID(), familyID: familyID, title: "School meeting", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000), endsAt: nil,
            kind: .event, memberID: nil, isRecurringYearly: false, reminderOffsets: []
        )
        let entry = try FamilySyncRecordMapper.calendarItem(item, familyID: familyID)
        var journal = FamilySyncMutationJournal()

        try journal.enqueue(entry)
        XCTAssertNoThrow(try journal.validate(for: familyID))
    }

    func testHealthRelatedCalendarItemsCannotEnterFamilySyncJournal() {
        let familyID = UUID()
        let privateKinds: [FamilyItemKind] = [.healthVisit, .dentist, .medication]

        for kind in privateKinds {
            let item = FamilyItem(
                id: UUID(), familyID: familyID, title: "Private health event", details: nil,
                startsAt: Date(timeIntervalSince1970: 1_800_000_000), endsAt: nil,
                kind: kind, memberID: nil, isRecurringYearly: false, reminderOffsets: []
            )

            XCTAssertThrowsError(
                try FamilySyncRecordMapper.calendarItem(item, familyID: familyID),
                "Health-related calendar kind must not be shareable: \\(kind)"
            )
        }
    }

    func testMappedFamilyRecordPassesPersistedJournalValidation() throws {
        let family = Family(id: UUID(), name: "The family")
        let entry = try FamilySyncRecordMapper.family(family)
        var journal = FamilySyncMutationJournal()

        try journal.enqueue(entry)
        XCTAssertNoThrow(try journal.validate(for: family.id))
    }

    func testMappedOccurrenceExceptionPassesPersistedJournalValidation() throws {
        let familyID = UUID()
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Weekly meeting", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly, recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )
        let exception = FamilyOccurrenceException(seriesID: series.id, occurrenceDate: anchor)
        let entry = try FamilySyncRecordMapper.occurrenceException(
            exception, series: series, familyID: familyID
        )
        var journal = FamilySyncMutationJournal()

        try journal.enqueue(entry)
        XCTAssertNoThrow(try journal.validate(for: familyID))
    }

    func testPersistedOccurrenceExceptionRejectsPayloadDateOutsideRecordDayEnvelope() throws {
        let familyID = UUID()
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Weekly meeting", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly, recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )
        let exception = FamilyOccurrenceException(seriesID: series.id, occurrenceDate: anchor)
        let mapped = try FamilySyncRecordMapper.occurrenceException(
            exception, series: series, familyID: familyID
        )
        let payload = try XCTUnwrap(mapped.payload)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        object["occurrenceDate"] = anchor.addingTimeInterval(10 * 24 * 60 * 60)
            .timeIntervalSinceReferenceDate
        let tampered = FamilySyncJournalEntry(
            mutationID: UUID(),
            recordType: mapped.recordType,
            recordName: mapped.recordName,
            familyScope: mapped.familyScope,
            operation: mapped.operation,
            payload: try JSONSerialization.data(withJSONObject: object)
        )
        var journal = FamilySyncMutationJournal()

        XCTAssertThrowsError(try journal.enqueue(tampered))
        XCTAssertEqual(journal.pendingCount, 0)
    }

    func testPersistedOccurrenceOverrideRejectsPayloadDateOutsideRecordDayEnvelope() throws {
        let familyID = UUID()
        let originalDate = Date(timeIntervalSince1970: 1_800_000_000)
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Weekly meeting", details: nil,
            startsAt: originalDate, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly, recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )
        var replacement = series
        replacement.title = "Moved meeting"
        replacement.startsAt = originalDate.addingTimeInterval(86_400)
        replacement.recurrenceFrequency = .none
        replacement.isRecurringYearly = false
        let override = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: replacement
        )
        let mapped = try FamilySyncRecordMapper.occurrenceOverride(
            override, series: series, familyID: familyID
        )
        let payload = try XCTUnwrap(mapped.payload)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        object["occurrenceDate"] = originalDate.addingTimeInterval(10 * 24 * 60 * 60)
            .timeIntervalSinceReferenceDate
        let tampered = FamilySyncJournalEntry(
            mutationID: UUID(),
            recordType: mapped.recordType,
            recordName: mapped.recordName,
            familyScope: mapped.familyScope,
            operation: mapped.operation,
            payload: try JSONSerialization.data(withJSONObject: object)
        )
        var journal = FamilySyncMutationJournal()

        XCTAssertThrowsError(try journal.enqueue(tampered))
        XCTAssertEqual(journal.pendingCount, 0)
    }

    func testDecodedPersistedJournalRejectsOccurrencePayloadDateMismatch() throws {
        let familyID = UUID()
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Weekly meeting", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly, recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )
        let exception = FamilyOccurrenceException(seriesID: series.id, occurrenceDate: anchor)
        let mapped = try FamilySyncRecordMapper.occurrenceException(
            exception, series: series, familyID: familyID
        )
        var payloadObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: XCTUnwrap(mapped.payload)) as? [String: Any]
        )
        payloadObject["occurrenceDate"] = anchor.addingTimeInterval(10 * 24 * 60 * 60)
            .timeIntervalSinceReferenceDate
        let persistedEntry = FamilySyncJournalEntry(
            mutationID: mapped.mutationID,
            recordType: mapped.recordType,
            recordName: mapped.recordName,
            familyScope: mapped.familyScope,
            operation: mapped.operation,
            payload: try JSONSerialization.data(withJSONObject: payloadObject)
        )
        let persistedData = try JSONEncoder().encode(
            ["entries": [persistedEntry]]
        )
        let restored = try JSONDecoder().decode(FamilySyncMutationJournal.self, from: persistedData)

        XCTAssertThrowsError(try restored.validate(for: familyID))
    }

    func testOccurrenceOverrideCannotShareHealthRelatedReplacementItems() throws {
        let familyID = UUID()
        let originalDate = Date(timeIntervalSince1970: 1_800_000_000)
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Weekly meeting", details: nil,
            startsAt: originalDate, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly, recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )

        for kind: FamilyItemKind in [.healthVisit, .dentist, .medication] {
            var replacement = series
            replacement.title = "Private health event"
            replacement.kind = kind
            replacement.startsAt = originalDate.addingTimeInterval(86_400)
            replacement.recurrenceFrequency = .none
            replacement.isRecurringYearly = false
            let override = FamilyOccurrenceOverride(
                seriesID: series.id, occurrenceDate: originalDate, item: replacement
            )

            XCTAssertThrowsError(
                try FamilySyncRecordMapper.occurrenceOverride(
                    override, series: series, familyID: familyID
                ),
                "Health-related override kind must not be shareable: \\(kind)"
            )
        }
    }

    func testPersistedOccurrenceOverrideRejectsReplacementIdentityTampering() throws {
        let familyID = UUID()
        let originalDate = Date(timeIntervalSince1970: 1_800_000_000)
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Weekly meeting", details: nil,
            startsAt: originalDate, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly, recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )
        var replacement = series
        replacement.title = "Moved meeting"
        replacement.startsAt = originalDate.addingTimeInterval(86_400)
        replacement.recurrenceFrequency = .none
        replacement.isRecurringYearly = false
        let override = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: replacement
        )
        let mapped = try FamilySyncRecordMapper.occurrenceOverride(
            override, series: series, familyID: familyID
        )
        let payload = try XCTUnwrap(mapped.payload)

        for field in ["id", "family_id"] {
            var object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: payload) as? [String: Any]
            )
            var item = try XCTUnwrap(object["item"] as? [String: Any])
            item[field] = UUID().uuidString.lowercased()
            object["item"] = item
            let tampered = FamilySyncJournalEntry(
                mutationID: UUID(),
                recordType: mapped.recordType,
                recordName: mapped.recordName,
                familyScope: mapped.familyScope,
                operation: mapped.operation,
                payload: try JSONSerialization.data(withJSONObject: object)
            )
            var journal = FamilySyncMutationJournal()

            XCTAssertThrowsError(try journal.enqueue(tampered), field)
            XCTAssertEqual(journal.pendingCount, 0, field)
        }
    }

    func testPersistedOccurrenceOverrideRejectsHealthRelatedReplacementKind() throws {
        let familyID = UUID()
        let originalDate = Date(timeIntervalSince1970: 1_800_000_000)
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Weekly meeting", details: nil,
            startsAt: originalDate, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly, recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )
        var replacement = series
        replacement.title = "Moved meeting"
        replacement.startsAt = originalDate.addingTimeInterval(86_400)
        replacement.recurrenceFrequency = .none
        replacement.isRecurringYearly = false
        let override = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: replacement
        )
        let mapped = try FamilySyncRecordMapper.occurrenceOverride(
            override, series: series, familyID: familyID
        )
        let payload = try XCTUnwrap(mapped.payload)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: payload) as? [String: Any]
        )
        var item = try XCTUnwrap(object["item"] as? [String: Any])
        item["kind"] = "health_visit"
        object["item"] = item
        let tamperedPayload = try JSONSerialization.data(withJSONObject: object)
        let tampered = FamilySyncJournalEntry(
            mutationID: mapped.mutationID,
            recordType: mapped.recordType,
            recordName: mapped.recordName,
            familyScope: mapped.familyScope,
            operation: mapped.operation,
            payload: tamperedPayload
        )
        var journal = FamilySyncMutationJournal()

        XCTAssertThrowsError(try journal.enqueue(tampered))
        XCTAssertEqual(journal.pendingCount, 0)
    }

    func testMappedOccurrenceOverridePassesPersistedJournalValidation() throws {
        let familyID = UUID()
        let originalDate = Date(timeIntervalSince1970: 1_800_000_000)
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Weekly meeting", details: nil,
            startsAt: originalDate, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly, recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )
        var replacement = series
        replacement.title = "Moved meeting"
        replacement.startsAt = originalDate.addingTimeInterval(86_400)
        replacement.recurrenceFrequency = .none
        replacement.isRecurringYearly = false
        let override = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: replacement
        )
        let entry = try FamilySyncRecordMapper.occurrenceOverride(
            override, series: series, familyID: familyID
        )
        var journal = FamilySyncMutationJournal()

        try journal.enqueue(entry)
        XCTAssertNoThrow(try journal.validate(for: familyID))
    }

    func testMappedShoppingItemPassesPersistedJournalValidation() throws {
        let familyID = UUID()
        let item = ShoppingItem(
            id: UUID(), listID: familyID, title: "Milk", isChecked: false,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let entry = try FamilySyncRecordMapper.shoppingItem(item, familyID: familyID)
        var journal = FamilySyncMutationJournal()

        try journal.enqueue(entry)
        XCTAssertNoThrow(try journal.validate(for: familyID))
    }

    func testMappedFamilyMessagePassesPersistedJournalValidation() throws {
        let familyID = UUID()
        let message = FamilyMessage(
            id: UUID(), conversationID: "family", kind: .family,
            senderID: UUID(), text: "Hello", sentAt: Date(timeIntervalSince1970: 1_800_000_000),
            readAt: nil
        )
        let entry = try FamilySyncRecordMapper.message(message, familyID: familyID)
        var journal = FamilySyncMutationJournal()

        try journal.enqueue(entry)
        XCTAssertNoThrow(try journal.validate(for: familyID))
    }

}
