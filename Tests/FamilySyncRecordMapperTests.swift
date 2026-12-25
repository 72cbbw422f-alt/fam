import XCTest
@testable import Familjen

final class FamilySyncRecordMapperTests: XCTestCase {
    func testFamilyUsesItsOwnStableFamilyScope() throws {
        let family = Family(id: UUID(), name: "Familjen")
        let entry = try FamilySyncRecordMapper.family(family)

        XCTAssertEqual(entry.recordType, CloudKitRecordIdentity.RecordType.family)
        XCTAssertEqual(entry.recordName, "Family-\(family.id.uuidString.lowercased())")
        XCTAssertEqual(entry.familyScope, family.id.uuidString.lowercased())
        XCTAssertEqual(entry.operation, .upsert)
        XCTAssertNotNil(entry.payload)
    }

    func testMemberRejectsDifferentFamilyScope() {
        let familyID = UUID()
        let otherFamilyID = UUID()
        let member = FamilyMember(
            id: UUID(), familyID: otherFamilyID, displayName: "Profil",
            role: .child, linkedUserID: nil
        )

        XCTAssertThrowsError(try FamilySyncRecordMapper.member(member, familyID: familyID)) {
            XCTAssertEqual($0 as? FamilySyncRecordMapper.MappingError, .familyScopeMismatch)
        }
    }

    func testShoppingItemMustBelongToFamilyList() {
        let familyID = UUID()
        let item = ShoppingItem(
            id: UUID(), listID: UUID(), title: "Mjölk", isChecked: false,
            createdAt: Date(timeIntervalSince1970: 10)
        )

        XCTAssertThrowsError(try FamilySyncRecordMapper.shoppingItem(item, familyID: familyID)) {
            XCTAssertEqual($0 as? FamilySyncRecordMapper.MappingError, .familyScopeMismatch)
        }
    }

    func testDeletionCreatesPayloadFreeTombstone() {
        let familyID = UUID()
        let id = UUID()
        let entry = FamilySyncRecordMapper.deletion(
            recordType: CloudKitRecordIdentity.RecordType.calendarItem,
            id: id,
            familyID: familyID
        )

        XCTAssertEqual(entry.operation, .delete)
        XCTAssertNil(entry.payload)
        XCTAssertEqual(entry.familyScope, familyID.uuidString.lowercased())
        XCTAssertEqual(entry.recordName, "CalendarItem-\(id.uuidString.lowercased())")
    }

    func testMessageRejectsEmptyConversationIdentity() {
        let message = FamilyMessage(
            id: UUID(), conversationID: "  ", kind: .family,
            senderID: UUID(), text: "Hej", sentAt: .now, readAt: nil
        )

        XCTAssertThrowsError(try FamilySyncRecordMapper.message(message, familyID: UUID())) {
            XCTAssertEqual($0 as? FamilySyncRecordMapper.MappingError, .emptyMessageConversation)
        }
    }
    func testCalendarMapperRejectsHealthRelatedKinds() {
        let familyID = UUID()
        for kind in [FamilyItemKind.healthVisit, .dentist, .medication] {
            let item = FamilyItem(
                id: UUID(), familyID: familyID, title: "Privat vårduppgift",
                details: "Ska inte delas", startsAt: Date(timeIntervalSince1970: 1_800_000_000),
                endsAt: nil, kind: kind, memberID: nil,
                isRecurringYearly: false, reminderOffsets: []
            )

            XCTAssertThrowsError(try FamilySyncRecordMapper.calendarItem(item, familyID: familyID)) {
                XCTAssertEqual($0 as? FamilySyncRecordMapper.MappingError, .healthRelatedCalendarItemNotShareable)
            }
        }
    }

    func testCalendarMapperAcceptsOrdinaryFamilyEvent() throws {
        let familyID = UUID()
        let item = FamilyItem(
            id: UUID(), familyID: familyID, title: "Familjemiddag",
            details: nil, startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: []
        )

        let entry = try FamilySyncRecordMapper.calendarItem(item, familyID: familyID)

        XCTAssertEqual(entry.recordType, CloudKitRecordIdentity.RecordType.calendarItem)
        XCTAssertEqual(entry.operation, .upsert)
        XCTAssertNotNil(entry.payload)
    }

    func testCalendarMapperAcceptsRecurringSeriesWithPersistedTimeZone() throws {
        let familyID = UUID()
        let recurring = FamilyItem(
            id: UUID(), familyID: familyID, title: "Återkommande aktivitet",
            details: nil, startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly, recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )

        let entry = try FamilySyncRecordMapper.calendarItem(recurring, familyID: familyID)
        XCTAssertEqual(entry.operation, .upsert)
        XCTAssertEqual(entry.recordType, CloudKitRecordIdentity.RecordType.calendarItem)
        XCTAssertNotNil(entry.payload)
    }

    func testOccurrenceExceptionUsesOriginalDateAndFamilyScope() throws {
        let familyID = UUID()
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Veckomöte", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000), endsAt: nil,
            kind: .event, memberID: nil, isRecurringYearly: false,
            reminderOffsets: [], recurrenceFrequency: .weekly,
            recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )
        let exception = FamilyOccurrenceException(
            seriesID: series.id,
            occurrenceDate: Date(timeIntervalSince1970: 1_800_000_000)
        )

        let entry = try FamilySyncRecordMapper.occurrenceException(
            exception, series: series, familyID: familyID
        )

        XCTAssertEqual(entry.recordType, CloudKitRecordIdentity.RecordType.occurrenceException)
        XCTAssertTrue(entry.recordName.hasPrefix("OccurrenceException-\\(series.id.uuidString.lowercased())-"))
        XCTAssertEqual(entry.familyScope, familyID.uuidString.lowercased())
        XCTAssertEqual(entry.operation, .upsert)
        XCTAssertNotNil(entry.payload)
    }

    func testOccurrenceOverrideRejectsCrossFamilyReplacement() {
        let familyID = UUID()
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Veckomöte", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000), endsAt: nil,
            kind: .event, memberID: nil, isRecurringYearly: false,
            reminderOffsets: [], recurrenceFrequency: .weekly,
            recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )
        let replacement = FamilyItem(
            id: series.id, familyID: UUID(), title: "Privat ersättning",
            details: nil, startsAt: series.startsAt, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        )
        let override = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: series.startsAt, item: replacement
        )

        XCTAssertThrowsError(try FamilySyncRecordMapper.occurrenceOverride(
            override, series: series, familyID: familyID
        )) {
            XCTAssertEqual($0 as? FamilySyncRecordMapper.MappingError, .invalidOccurrenceException)
        }
    }

    func testOccurrenceTombstoneUsesSameStableIdentityAsUpsert() throws {
        let familyID = UUID()
        let seriesID = UUID()
        let occurrenceDate = Date(timeIntervalSince1970: 1_800_000_000)
        let tombstone = try FamilySyncRecordMapper.occurrenceDeletion(
            seriesID: seriesID, occurrenceDate: occurrenceDate,
            timeZoneIdentifier: "Europe/Stockholm",
            recordType: CloudKitRecordIdentity.RecordType.occurrenceException,
            familyID: familyID
        )

        XCTAssertEqual(tombstone.operation, .delete)
        XCTAssertNil(tombstone.payload)
        XCTAssertEqual(tombstone.recordName, CloudKitRecordIdentity.occurrenceRecordName(
            seriesID: seriesID, occurrenceDate: occurrenceDate,
            timeZoneIdentifier: "Europe/Stockholm",
            recordType: CloudKitRecordIdentity.RecordType.occurrenceException
        ))
    }

    func testOccurrenceMapperRejectsMissingSeriesTimeZone() {
        let familyID = UUID()
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Veckomöte", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000), endsAt: nil,
            kind: .event, memberID: nil, isRecurringYearly: false,
            reminderOffsets: [], recurrenceFrequency: .weekly
        )
        let exception = FamilyOccurrenceException(
            seriesID: series.id, occurrenceDate: series.startsAt
        )

        XCTAssertThrowsError(try FamilySyncRecordMapper.occurrenceException(
            exception, series: series, familyID: familyID
        )) {
            XCTAssertEqual($0 as? FamilySyncRecordMapper.MappingError, .invalidOccurrenceException)
        }
    }

    func testOccurrenceExceptionRejectsDateOutsideSeries() {
        let familyID = UUID()
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Veckomöte", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly, recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )
        let exception = FamilyOccurrenceException(
            seriesID: series.id, occurrenceDate: anchor.addingTimeInterval(86_400)
        )

        XCTAssertThrowsError(try FamilySyncRecordMapper.occurrenceException(
            exception, series: series, familyID: familyID
        )) {
            XCTAssertEqual($0 as? FamilySyncRecordMapper.MappingError, .invalidOccurrenceException)
        }
    }

    func testOccurrenceExceptionRejectsMismatchedSeriesIdentity() {
        let familyID = UUID()
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Veckomöte", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly, recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )
        let exception = FamilyOccurrenceException(
            seriesID: UUID(), occurrenceDate: anchor
        )

        XCTAssertThrowsError(try FamilySyncRecordMapper.occurrenceException(
            exception, series: series, familyID: familyID
        )) {
            XCTAssertEqual($0 as? FamilySyncRecordMapper.MappingError, .invalidOccurrenceException)
        }
    }

    func testOccurrenceOverrideUsesOriginalDateForStableIdentityAfterMove() throws {
        let familyID = UUID()
        let originalDate = Date(timeIntervalSince1970: 1_800_000_000)
        let series = FamilyItem(
            id: UUID(), familyID: familyID, title: "Veckomöte", details: nil,
            startsAt: originalDate, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly, recurrenceTimeZoneIdentifier: "Europe/Stockholm"
        )
        var replacement = series
        replacement.title = "Veckomöte – flyttat"
        replacement.startsAt = originalDate.addingTimeInterval(86_400)
        replacement.recurrenceFrequency = .none
        replacement.isRecurringYearly = false
        let override = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: replacement
        )

        let entry = try FamilySyncRecordMapper.occurrenceOverride(
            override, series: series, familyID: familyID
        )

        XCTAssertEqual(entry.recordType, CloudKitRecordIdentity.RecordType.occurrenceOverride)
        XCTAssertEqual(entry.recordName, CloudKitRecordIdentity.occurrenceOverrideRecordName(
            seriesID: series.id, occurrenceDate: originalDate,
            timeZoneIdentifier: "Europe/Stockholm"
        ))
        XCTAssertEqual(entry.operation, .upsert)
        let payload = try XCTUnwrap(entry.payload)
        let decoded = try JSONDecoder().decode(FamilyOccurrenceOverride.self, from: payload)
        XCTAssertEqual(decoded.item.startsAt, replacement.startsAt)
        XCTAssertEqual(decoded.occurrenceDate, originalDate)
    }

}
