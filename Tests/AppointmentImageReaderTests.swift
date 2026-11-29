import XCTest
@testable import Familjen

final class AppointmentImageReaderTests: XCTestCase {
    func testParsesSwedishAppointmentSuggestionsIncludingLocationAndMember() throws {
        let familyID = UUID()
        let member = FamilyMember(
            id: UUID(), familyID: familyID, displayName: "Villemo",
            role: .member, linkedUserID: nil
        )
        let text = """
        Vårdcentral
        Besöksadress: Kålhagsgatan 2, Hudiksvall
        Patient: Villemo
        Tid: 17.12.2026 kl 09:30
        """

        let result = try AppointmentImageReader.parseRecognizedText(text, familyMembers: [member])

        XCTAssertEqual(result.title, "Läkarbesök")
        XCTAssertTrue(result.isHealthVisit)
        XCTAssertEqual(result.location, "Kålhagsgatan 2, Hudiksvall")
        XCTAssertEqual(result.member?.id, member.id)
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: try XCTUnwrap(result.date))
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 12)
        XCTAssertEqual(components.day, 17)
        XCTAssertEqual(components.hour, 9)
        XCTAssertEqual(components.minute, 30)
    }

    func testDoesNotInventTimeWhenOnlyDateIsRecognized() throws {
        let result = try AppointmentImageReader.parseRecognizedText(
            "Tandläkare\nDatum: 17.12.2026", familyMembers: []
        )

        XCTAssertNil(result.date)
        XCTAssertEqual(result.title, "Tandläkare")
        XCTAssertTrue(result.isHealthVisit)
    }

    func testRejectsInvalidCalendarDate() throws {
        let result = try AppointmentImageReader.parseRecognizedText(
            "Möte 31.02.2026 kl 10:00", familyMembers: []
        )

        XCTAssertNil(result.date)
    }

    func testContinuesAfterInvalidDateCandidate() throws {
        let result = try AppointmentImageReader.parseRecognizedText(
            "Felaktigt datum 31.02.2026, korrekt datum 02.03.2026 kl 11:20",
            familyMembers: []
        )
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: try XCTUnwrap(result.date))
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 3)
        XCTAssertEqual(components.day, 2)
        XCTAssertEqual(components.hour, 11)
        XCTAssertEqual(components.minute, 20)
    }

    func testRejectsEmptyRecognizedText() {
        XCTAssertThrowsError(
            try AppointmentImageReader.parseRecognizedText("  \n ", familyMembers: [])
        )
    }
}
