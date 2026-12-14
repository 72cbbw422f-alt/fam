import XCTest
@testable import Familjen

final class CloudKitRecordIdentityTests: XCTestCase {
    func testUUIDRecordNameIsStableAndTypeScoped() {
        let id = UUID(uuidString: "A1B2C3D4-E5F6-4789-ABCD-0123456789AB")!

        let first = CloudKitRecordIdentity.recordName(
            type: CloudKitRecordIdentity.RecordType.calendarItem, id: id
        )
        let second = CloudKitRecordIdentity.recordName(
            type: CloudKitRecordIdentity.RecordType.calendarItem, id: id
        )
        let otherType = CloudKitRecordIdentity.recordName(
            type: CloudKitRecordIdentity.RecordType.shoppingItem, id: id
        )

        XCTAssertEqual(first, second)
        XCTAssertEqual(first, "CalendarItem-a1b2c3d4-e5f6-4789-abcd-0123456789ab")
        XCTAssertNotEqual(first, otherType)
    }

    func testOccurrenceIdentityUsesOriginalCalendarDayRatherThanClockTime() throws {
        let seriesID = UUID(uuidString: "A1B2C3D4-E5F6-4789-ABCD-0123456789AB")!
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        let morning = try XCTUnwrap(stockholm.date(from: DateComponents(
            year: 2027, month: 3, day: 28, hour: 8
        )))
        let evening = try XCTUnwrap(stockholm.date(from: DateComponents(
            year: 2027, month: 3, day: 28, hour: 19
        )))
        let nextDay = try XCTUnwrap(stockholm.date(from: DateComponents(
            year: 2027, month: 3, day: 29, hour: 8
        )))

        XCTAssertEqual(
            CloudKitRecordIdentity.occurrenceRecordName(
                seriesID: seriesID, occurrenceDate: morning, calendar: stockholm
            ),
            CloudKitRecordIdentity.occurrenceRecordName(
                seriesID: seriesID, occurrenceDate: evening, calendar: stockholm
            )
        )
        XCTAssertNotEqual(
            CloudKitRecordIdentity.occurrenceRecordName(
                seriesID: seriesID, occurrenceDate: morning, calendar: stockholm
            ),
            CloudKitRecordIdentity.occurrenceRecordName(
                seriesID: seriesID, occurrenceDate: nextDay, calendar: stockholm
            )
        )
    }

    func testFamilyScopeIsStableAndNormalized() {
        let familyID = UUID(uuidString: "A1B2C3D4-E5F6-4789-ABCD-0123456789AB")!
        XCTAssertEqual(
            CloudKitRecordIdentity.familyScope(familyID),
            "a1b2c3d4-e5f6-4789-abcd-0123456789ab"
        )
    }
}
