import XCTest
@testable import Familjen

final class SeasonalFamilyHeroTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    func testSeasonalHeroUsesPhotographicSeasonForOrdinaryDates() {
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 1, 15), calendar: calendar), .winter)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 4, 15), calendar: calendar), .spring)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 7, 15), calendar: calendar), .summer)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 10, 15), calendar: calendar), .autumn)
    }

    func testChristmasAndLuciaTakePriorityOverSeason() {
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 12, 13), calendar: calendar), .lucia)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 12, 24), calendar: calendar), .christmas)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2028, 1, 6), calendar: calendar), .christmas)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2028, 1, 7), calendar: calendar), .winter)
    }

    func testAdventStartsOnFirstSundayOnOrAfterNovember27() {
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 11, 27), calendar: calendar), .winter)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 11, 28), calendar: calendar), .advent)
    }

    func testEasterPhotoCoversMaundyThursdayThroughEasterMonday() {
        XCTAssertTrue(calendar.isDate(try XCTUnwrap(SeasonalSceneResolver.easterSunday(year: 2027, calendar: calendar)), inSameDayAs: date(2027, 3, 28)))
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 3, 25), calendar: calendar), .easter)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 3, 29), calendar: calendar), .easter)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 3, 30), calendar: calendar), .spring)
    }

    func testAdventCandlesAdvanceWeeklyAndStopAtFour() {
        XCTAssertEqual(SeasonalSceneResolver.adventLitCount(for: date(2027, 11, 28), calendar: calendar), 1)
        XCTAssertEqual(SeasonalSceneResolver.adventLitCount(for: date(2027, 12, 5), calendar: calendar), 2)
        XCTAssertEqual(SeasonalSceneResolver.adventLitCount(for: date(2027, 12, 12), calendar: calendar), 3)
        XCTAssertEqual(SeasonalSceneResolver.adventLitCount(for: date(2027, 12, 19), calendar: calendar), 4)
        XCTAssertEqual(SeasonalSceneResolver.adventLitCount(for: date(2027, 12, 24), calendar: calendar), 4)
    }

    func testMidsummerPhotoCoversFridayThroughSunday() {
        XCTAssertTrue(calendar.isDate(try XCTUnwrap(SeasonalSceneResolver.midsummerFriday(year: 2027, calendar: calendar)), inSameDayAs: date(2027, 6, 25)))
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 6, 24), calendar: calendar), .summer)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 6, 25), calendar: calendar), .midsummer)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 6, 27), calendar: calendar), .midsummer)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 6, 28), calendar: calendar), .summer)
    }
}
