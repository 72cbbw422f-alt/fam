import XCTest
@testable import Familjen

final class CalendarWidgetSnapshotTests: XCTestCase {
    func testSnapshotSortsEventsAndMapsFamilyMembers() {
        let familyID = UUID(), memberID = UUID()
        let member = FamilyMember(id: memberID, familyID: familyID, displayName: "Alva", role: .child, linkedUserID: nil)
        let later = item(familyID: familyID, title: "Träning", days: 2, memberIDs: [memberID])
        let earlier = item(familyID: familyID, title: "Skolavslutning", days: 1, memberIDs: [memberID])
        let snapshot = CalendarWidgetSnapshot.make(familyName: "Familjen", members: [member], items: [later, earlier])
        XCTAssertEqual(snapshot.events.map(\.title), ["Skolavslutning", "Träning"])
        XCTAssertEqual(snapshot.events.first?.participantLabel, "Alva")
        XCTAssertEqual(snapshot.familyName, "Familjen")
    }

    func testSnapshotExcludesShoppingAndPastEvents() {
        let familyID = UUID()
        let past = FamilyItem(id: UUID(), familyID: familyID, title: "Gammalt", details: nil,
            startsAt: .now.addingTimeInterval(-3600), endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: nil)
        let shopping = FamilyItem(id: UUID(), familyID: familyID, title: "Mjölk", details: nil,
            startsAt: .now.addingTimeInterval(3600), endsAt: nil, kind: .shopping,
            memberID: nil, isRecurringYearly: false, reminderOffsets: nil)
        let snapshot = CalendarWidgetSnapshot.make(familyName: nil, members: [], items: [past, shopping])
        XCTAssertTrue(snapshot.events.isEmpty)
    }

    func testSnapshotDistinguishesWholeFamilyFromUnassigned() {
        let familyID = UUID()
        let everyone = FamilyItem(id: UUID(), familyID: familyID, title: "Familjemiddag", details: nil,
            startsAt: .now.addingTimeInterval(3600), endsAt: nil, kind: .family,
            memberID: nil, isRecurringYearly: false, reminderOffsets: nil, isForEveryone: true)
        let unassigned = FamilyItem(id: UUID(), familyID: familyID, title: "Påminnelse", details: nil,
            startsAt: .now.addingTimeInterval(7200), endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: nil)
        let snapshot = CalendarWidgetSnapshot.make(familyName: nil, members: [], items: [everyone, unassigned])
        XCTAssertEqual(snapshot.events[0].participantLabel, "Hela familjen")
        XCTAssertEqual(snapshot.events[1].participantLabel, "Ej tilldelad")
    }


    func testSnapshotHandlesDuplicateMemberIDsWithoutCrashing() {
        let familyID = UUID(), memberID = UUID()
        let first = FamilyMember(id: memberID, familyID: familyID, displayName: "Alva", role: .child, linkedUserID: nil)
        let duplicate = FamilyMember(id: memberID, familyID: familyID, displayName: "Felaktig dubblett", role: .child, linkedUserID: nil)
        let event = item(familyID: familyID, title: "Träning", days: 1, memberIDs: [memberID])

        let snapshot = CalendarWidgetSnapshot.make(
            familyName: "Familjen", members: [first, duplicate], items: [event]
        )

        XCTAssertEqual(snapshot.events.first?.participantLabel, "Alva")
    }

    func testSnapshotCapsEventsAtThirtyAndKeepsNearestEvents() {
        let familyID = UUID()
        let items = (1...35).map { day in
            item(familyID: familyID, title: "Event \(day)", days: day, memberIDs: [])
        }

        let snapshot = CalendarWidgetSnapshot.make(familyName: nil, members: [], items: items)

        XCTAssertEqual(snapshot.events.count, CalendarWidgetSnapshot.maximumEvents)
        XCTAssertEqual(snapshot.events.first?.title, "Event 1")
        XCTAssertEqual(snapshot.events.last?.title, "Event 30")
    }

    func testSnapshotRoundTripsThroughJSON() throws {
        let snapshot = CalendarWidgetSnapshot.make(
            familyName: "Testfamiljen", members: [],
            items: [item(familyID: UUID(), title: "Möte", days: 1, memberIDs: [])]
        )
        let decoded = try JSONDecoder().decode(CalendarWidgetSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(decoded, snapshot)
    }

    private func item(familyID: UUID, title: String, days: Int, memberIDs: [UUID]) -> FamilyItem {
        FamilyItem(id: UUID(), familyID: familyID, title: title, details: nil,
            startsAt: Calendar.current.date(byAdding: .day, value: days, to: .now)!,
            endsAt: nil, kind: .event, memberID: memberIDs.first,
            isRecurringYearly: false, reminderOffsets: nil, memberIDs: memberIDs)
    }
}
