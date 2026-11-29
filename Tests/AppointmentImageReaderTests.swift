import XCTest
@testable import Familjen

final class AppointmentImageReaderTests: XCTestCase {
    private var utc: TimeZone { TimeZone(secondsFromGMT: 0)! }
    private var referenceDate: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))!
    }

    private func components(_ date: Date?) -> DateComponents? {
        guard let date else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    }

    func testParsesSwedishNumericDateAndClockTime() {
        let result = AppointmentImageReader.parseDate(
            in: "Tid: 14.30, datum 3/12/2026",
            referenceDate: referenceDate,
            timeZone: utc
        )
        XCTAssertEqual(components(result)?.year, 2026)
        XCTAssertEqual(components(result)?.month, 12)
        XCTAssertEqual(components(result)?.day, 3)
        XCTAssertEqual(components(result)?.hour, 14)
        XCTAssertEqual(components(result)?.minute, 30)
    }

    func testParsesISODateAndColonTime() {
        let result = AppointmentImageReader.parseDate(
            in: "2027-01-09 kl 08:05",
            referenceDate: referenceDate,
            timeZone: utc
        )
        XCTAssertEqual(components(result)?.year, 2027)
        XCTAssertEqual(components(result)?.month, 1)
        XCTAssertEqual(components(result)?.day, 9)
        XCTAssertEqual(components(result)?.hour, 8)
        XCTAssertEqual(components(result)?.minute, 5)
    }

    func testParsesSwedishMonthNameUsingInjectedReferenceYear() {
        let result = AppointmentImageReader.parseDate(
            in: "Besök 7 december kl. 09:15",
            referenceDate: referenceDate,
            timeZone: utc
        )
        XCTAssertEqual(components(result)?.year, 2026)
        XCTAssertEqual(components(result)?.month, 12)
        XCTAssertEqual(components(result)?.day, 7)
        XCTAssertEqual(components(result)?.hour, 9)
        XCTAssertEqual(components(result)?.minute, 15)
    }

    func testSuggestsLocationOnlyFromExplicitLabel() {
        XCTAssertEqual(AppointmentImageReader.parseLocation(in: "Besöksadress: Storgatan 12, Hudiksvall"), "Storgatan 12, Hudiksvall")
        XCTAssertEqual(AppointmentImageReader.parseLocation(in: "Plats - Hudiksvalls vårdcentral"), "Hudiksvalls vårdcentral")
    }

    func testDoesNotGuessLocationFromUnlabelledPlaceName() {
        XCTAssertNil(AppointmentImageReader.parseLocation(in: "Hudiksvalls vårdcentral\\nBesök 3 december 2026 kl 14:30"))
    }

    func testDoesNotSuggestDateWithoutExplicitTime() {
        XCTAssertNil(AppointmentImageReader.parseDate(
            in: "Besök 7 december 2026",
            referenceDate: referenceDate,
            timeZone: utc
        ))
    }

    func testRejectsImpossibleCalendarDate() {
        XCTAssertNil(AppointmentImageReader.parseDate(
            in: "31/02/2027 kl 10:00",
            referenceDate: referenceDate,
            timeZone: utc
        ))
    }

    func testRejectsInvalidClockTime() {
        XCTAssertNil(AppointmentImageReader.parseDate(
            in: "2027-02-01 kl 25:90",
            referenceDate: referenceDate,
            timeZone: utc
        ))
    }

    func testContinuesAfterInvalidNumericDateCandidate() {
        let result = AppointmentImageReader.parseDate(
            in: "Felaktigt 31/02/2027, korrekt 02/03/2027 kl 11:20",
            referenceDate: referenceDate,
            timeZone: utc
        )
        XCTAssertEqual(components(result)?.month, 3)
        XCTAssertEqual(components(result)?.day, 2)
        XCTAssertEqual(components(result)?.hour, 11)
    }
}
