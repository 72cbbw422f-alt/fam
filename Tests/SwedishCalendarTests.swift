import XCTest
@testable import Familjen

final class SwedishCalendarTests: XCTestCase {
    func testCalendarUsesSwedishLocaleAndMondayAsFirstWeekday() {
        let calendar = SwedishCalendar.make(timeZone: TimeZone(identifier: "Europe/Stockholm")!)

        XCTAssertEqual(calendar.locale?.identifier, "sv_SE")
        XCTAssertEqual(calendar.firstWeekday, 2)
        XCTAssertEqual(calendar.minimumDaysInFirstWeek, 4)
        XCTAssertTrue(calendar.weekdaySymbols[1].lowercased().hasPrefix("mån"))
    }

    func testWeekNumberFollowsISO8601AroundNewYear() throws {
        let calendar = SwedishCalendar.make(timeZone: TimeZone(secondsFromGMT: 0)!)
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 4)))

        XCTAssertEqual(calendar.component(.weekday, from: date), 2)
        XCTAssertEqual(calendar.component(.weekOfYear, from: date), 1)
        XCTAssertEqual(calendar.component(.yearForWeekOfYear, from: date), 2027)
    }

    func testWeekBeforeFirstMondayBelongsToPreviousISOWeekYear() throws {
        let calendar = SwedishCalendar.make(timeZone: TimeZone(secondsFromGMT: 0)!)
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))

        XCTAssertEqual(calendar.component(.weekOfYear, from: date), 53)
        XCTAssertEqual(calendar.component(.yearForWeekOfYear, from: date), 2026)
    }
}
