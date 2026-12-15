import XCTest
@testable import Familjen

final class CalendarCloudSharingPolicyTests: XCTestCase {
    func testOrdinaryFamilyCalendarItemCanBeShared() {
        let familyID = UUID()
        let item = makeItem(familyID: familyID, kind: .family)

        XCTAssertEqual(
            CalendarCloudSharingPolicy.decision(for: item, activeFamilyID: familyID, healthRecords: []),
            .share
        )
    }

    func testCalendarItemFromAnotherFamilyIsRejected() {
        let item = makeItem(familyID: UUID(), kind: .family)

        XCTAssertEqual(
            CalendarCloudSharingPolicy.decision(for: item, activeFamilyID: UUID(), healthRecords: []),
            .rejectFamilyScopeMismatch
        )
    }

    func testLinkedHealthCalendarItemStaysLocalEvenWhenHealthVisibilityIsSharedSummary() {
        let familyID = UUID()
        let memberID = UUID()
        let item = makeItem(familyID: familyID, kind: .healthVisit)
        let record = HealthRecord(
            familyID: familyID, memberID: memberID, type: .appointment,
            title: "Vårdbesök", startsAt: .now, visibility: .sharedSummary,
            calendarItemID: item.id
        )

        XCTAssertEqual(
            CalendarCloudSharingPolicy.decision(for: item, activeFamilyID: familyID, healthRecords: [record]),
            .keepLocalOnly
        )
    }

    func testHealthSpecificCalendarKindsStayLocalWithoutLinkedHealthRecord() {
        let familyID = UUID()
        for kind in [FamilyItemKind.healthVisit, .dentist, .medication] {
            let item = makeItem(familyID: familyID, kind: kind)
            XCTAssertEqual(
                CalendarCloudSharingPolicy.decision(for: item, activeFamilyID: familyID, healthRecords: []),
                .keepLocalOnly
            )
        }
    }

    func testRecurrenceExceptionRequiresShareableExistingSeries() {
        let familyID = UUID()
        let series = makeItem(familyID: familyID, kind: .family)
        let exception = FamilyOccurrenceException(seriesID: series.id, occurrenceDate: .now)

        XCTAssertEqual(
            CalendarCloudSharingPolicy.decision(
                for: exception, activeFamilyID: familyID, items: [series], healthRecords: []
            ),
            .share
        )
        let missing = FamilyOccurrenceException(seriesID: UUID(), occurrenceDate: .now)
        XCTAssertEqual(
            CalendarCloudSharingPolicy.decision(
                for: missing, activeFamilyID: familyID, items: [series], healthRecords: []
            ),
            .rejectMissingSeries
        )
    }

    func testOccurrenceOverrideMustBelongToShareableSeriesAndFamily() {
        let familyID = UUID()
        let series = makeItem(familyID: familyID, kind: .family)
        var replacement = series
        replacement.title = "Flyttat tillfälle"
        replacement.kind = .family
        let override = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: .now, item: replacement
        )

        XCTAssertEqual(
            CalendarCloudSharingPolicy.decision(
                for: override, activeFamilyID: familyID, items: [series], healthRecords: []
            ),
            .share
        )

        var foreignReplacement = replacement
        // FamilyItem's familyID is immutable; use a replacement created in another family.
        foreignReplacement = makeItem(familyID: UUID(), kind: .family)
        let invalidOverride = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: .now, item: foreignReplacement
        )
        XCTAssertEqual(
            CalendarCloudSharingPolicy.decision(
                for: invalidOverride, activeFamilyID: familyID, items: [series], healthRecords: []
            ),
            .rejectFamilyScopeMismatch
        )
    }

    private func makeItem(familyID: UUID, kind: FamilyItemKind) -> FamilyItem {
        FamilyItem(
            id: UUID(), familyID: familyID, title: "Test", details: nil,
            startsAt: .now, endsAt: nil, kind: kind, memberID: nil,
            isRecurringYearly: false, reminderOffsets: []
        )
    }
}
