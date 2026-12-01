import XCTest
@testable import Familjen

@MainActor
final class CalendarRecurrenceProjectionTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .current
        return value
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 15) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute
        ))!
    }

    private func recurringItem(
        frequency: FamilyRecurrenceFrequency,
        anchor: Date
    ) -> FamilyItem {
        FamilyItem(
            id: UUID(), familyID: UUID(), title: "Återkommande aktivitet",
            details: nil, startsAt: anchor, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: frequency == .yearly,
            reminderOffsets: [], recurrenceFrequency: frequency
        )
    }

    func testWeeklyProjectionKeepsWeekdayAndLocalTime() throws {
        let anchor = date(2026, 11, 23)
        let item = recurringItem(frequency: .weekly, anchor: anchor)
        let projected = DashboardViewModel.project(
            [item], from: date(2026, 11, 25, 8, 0)
        )

        let occurrence = try XCTUnwrap(projected.first)
        XCTAssertEqual(occurrence.id, item.id)
        XCTAssertTrue(calendar.isDate(occurrence.startsAt, inSameDayAs: date(2026, 11, 30)))
        XCTAssertEqual(calendar.component(.hour, from: occurrence.startsAt), 9)
        XCTAssertEqual(calendar.component(.minute, from: occurrence.startsAt), 15)
    }

    func testMonthlyProjectionClampsDayToLastDayOfShortMonth() throws {
        let item = recurringItem(frequency: .monthly, anchor: date(2026, 1, 31))
        let projected = DashboardViewModel.project(
            [item], from: date(2026, 2, 1, 8, 0)
        )

        let occurrence = try XCTUnwrap(projected.first)
        XCTAssertTrue(calendar.isDate(occurrence.startsAt, inSameDayAs: date(2026, 2, 28)))
        XCTAssertEqual(calendar.component(.hour, from: occurrence.startsAt), 9)
        XCTAssertEqual(calendar.component(.minute, from: occurrence.startsAt), 15)
    }

    func testMonthlyProjectionReturnsToAnchorDayAfterShortMonth() throws {
        let item = recurringItem(frequency: .monthly, anchor: date(2026, 1, 31))
        let projected = DashboardViewModel.project(
            [item], from: date(2026, 2, 28, 10, 0)
        )

        let occurrence = try XCTUnwrap(projected.first)
        XCTAssertTrue(calendar.isDate(occurrence.startsAt, inSameDayAs: date(2026, 3, 31)))
        XCTAssertEqual(calendar.component(.hour, from: occurrence.startsAt), 9)
        XCTAssertEqual(calendar.component(.minute, from: occurrence.startsAt), 15)
    }

    func testSkippedWeeklyOccurrenceAdvancesToNextWeek() throws {
        let anchor = date(2026, 11, 23)
        let item = recurringItem(frequency: .weekly, anchor: anchor)
        let exception = FamilyOccurrenceException(
            seriesID: item.id, occurrenceDate: anchor
        )

        let projected = DashboardViewModel.project(
            [item], from: anchor, skipping: [exception]
        )

        let occurrence = try XCTUnwrap(projected.first)
        XCTAssertTrue(calendar.isDate(occurrence.startsAt, inSameDayAs: date(2026, 11, 30)))
    }
    func testYearlyLeapDayProjectionClampsInNonLeapYearAndReturnsToLeapDay() throws {
        let item = recurringItem(frequency: .yearly, anchor: date(2024, 2, 29))
        let nonLeap = DashboardViewModel.project(
            [item], from: date(2025, 1, 1, 8, 0)
        )
        let nonLeapOccurrence = try XCTUnwrap(nonLeap.first)
        XCTAssertTrue(calendar.isDate(nonLeapOccurrence.startsAt, inSameDayAs: date(2025, 2, 28)))
        XCTAssertEqual(calendar.component(.hour, from: nonLeapOccurrence.startsAt), 9)
        XCTAssertEqual(calendar.component(.minute, from: nonLeapOccurrence.startsAt), 15)

        let afterNonLeapOccurrence = DashboardViewModel.project(
            [item], from: date(2025, 3, 1, 8, 0)
        )
        let leapOccurrence = try XCTUnwrap(afterNonLeapOccurrence.first)
        XCTAssertTrue(calendar.isDate(leapOccurrence.startsAt, inSameDayAs: date(2028, 2, 29)))
    }

}
