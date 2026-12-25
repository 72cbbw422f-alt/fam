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

    func testCalendarMapperRejectsRecurringSeriesUntilExceptionsAreMapped() {
        let familyID = UUID()
        let recurring = FamilyItem(
            id: UUID(), familyID: familyID, title: "Återkommande aktivitet",
            details: nil, startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )

        XCTAssertThrowsError(try FamilySyncRecordMapper.calendarItem(recurring, familyID: familyID)) {
            XCTAssertEqual($0 as? FamilySyncRecordMapper.MappingError, .recurrenceRequiresExceptionMapping)
        }
    }

}
