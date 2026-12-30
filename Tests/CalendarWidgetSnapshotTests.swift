import XCTest
@testable import Familjen

final class CalendarWidgetSnapshotTests: XCTestCase {
    func testSnapshotSortsEventsAndMapsFamilyMembers() {
        let familyID = UUID(), memberID = UUID()
        let member = FamilyMember(id: memberID, familyID: familyID, displayName: "Alva", role: .child, linkedUserID: nil)
        let now = Date()
        let later = item(familyID: familyID, title: "Träning", date: now.addingTimeInterval(172_800), memberIDs: [memberID])
        let earlier = item(familyID: familyID, title: "Skolavslutning", date: now.addingTimeInterval(86_400), memberIDs: [memberID])
        let snapshot = CalendarWidgetSnapshot.make(familyName: "Familjen", members: [member], items: [later, earlier], now: now)
        XCTAssertEqual(snapshot.events.map(\.title), ["Skolavslutning", "Träning"])
        XCTAssertEqual(snapshot.events.first?.participantLabel, "Alva")
        XCTAssertEqual(snapshot.familyName, "Familjen")
    }

    func testSnapshotIncludesEarlierEventsFromTodayButExcludesPreviousDays() {
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 14))!
        let earlierToday = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now)!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        let familyID = UUID()
        let today = item(familyID: familyID, title: "Morgonens aktivitet", date: earlierToday, memberIDs: [])
        let old = item(familyID: familyID, title: "Igår", date: yesterday, memberIDs: [])
        let snapshot = CalendarWidgetSnapshot.make(familyName: nil, members: [], items: [old, today], now: now)
        XCTAssertEqual(snapshot.events.map(\.title), ["Morgonens aktivitet"])
        XCTAssertEqual(snapshot.events.filter { calendar.isDate($0.startsAt, inSameDayAs: now) }.map(\.title), ["Morgonens aktivitet"])
    }

    func testUpcomingEventsDropsPreviousDaysButKeepsEarlierToday() {
        let calendar = Calendar.current
        let now = Date()
        let todayStart = calendar.startOfDay(for: now)
        let earlierToday = calendar.date(byAdding: .hour, value: 8, to: todayStart)!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart)!
        let familyID = UUID()
        let snapshot = CalendarWidgetSnapshot.make(
            familyName: nil, members: [],
            items: [
                item(familyID: familyID, title: "Igår", date: yesterday, memberIDs: []),
                item(familyID: familyID, title: "Tidigare idag", date: earlierToday, memberIDs: []),
                item(familyID: familyID, title: "Imorgon", date: calendar.date(byAdding: .day, value: 1, to: now)!, memberIDs: [])
            ],
            now: now
        )
        XCTAssertEqual(snapshot.upcomingEvents.map(\.title), ["Tidigare idag", "Imorgon"])
    }

    func testSnapshotExcludesShoppingAndPastEvents() {
        let familyID = UUID(), now = Date()
        let past = item(familyID: familyID, title: "Gammalt", date: now.addingTimeInterval(-86_400), memberIDs: [])
        let shopping = FamilyItem(id: UUID(), familyID: familyID, title: "Mjölk", details: nil,
            startsAt: now.addingTimeInterval(3600), endsAt: nil, kind: .shopping,
            memberID: nil, isRecurringYearly: false, reminderOffsets: nil)
        let snapshot = CalendarWidgetSnapshot.make(familyName: nil, members: [], items: [past, shopping], now: now)
        XCTAssertTrue(snapshot.events.isEmpty)
    }

    func testSnapshotDistinguishesWholeFamilyFromUnassigned() {
        let familyID = UUID(), now = Date()
        let everyone = FamilyItem(id: UUID(), familyID: familyID, title: "Familjemiddag", details: nil,
            startsAt: now.addingTimeInterval(3600), endsAt: nil, kind: .family,
            memberID: nil, isRecurringYearly: false, reminderOffsets: nil, isForEveryone: true)
        let unassigned = FamilyItem(id: UUID(), familyID: familyID, title: "Påminnelse", details: nil,
            startsAt: now.addingTimeInterval(7200), endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: nil)
        let snapshot = CalendarWidgetSnapshot.make(familyName: nil, members: [], items: [everyone, unassigned], now: now)
        XCTAssertEqual(snapshot.events[0].participantLabel, String(localized: "Hela familjen"))
        XCTAssertEqual(snapshot.events[1].participantLabel, String(localized: "Ej tilldelad"))
    }

    func testSnapshotDoesNotResolveParticipantNamesFromAnotherFamily() {
        let eventFamilyID = UUID(), otherFamilyID = UUID(), memberID = UUID(), now = Date()
        let foreignMember = FamilyMember(
            id: memberID, familyID: otherFamilyID, displayName: "Privat familjemedlem",
            role: .child, linkedUserID: nil
        )
        let event = item(
            familyID: eventFamilyID, title: "Familjeaktivitet",
            date: now.addingTimeInterval(3600), memberIDs: [memberID]
        )

        let snapshot = CalendarWidgetSnapshot.make(
            familyName: "Familjen", members: [foreignMember], items: [event], now: now
        )

        XCTAssertEqual(snapshot.events.first?.memberNames, [])
        XCTAssertEqual(snapshot.events.first?.participantLabel, String(localized: "Ej tilldelad"))
    }

    func testSnapshotHandlesDuplicateMemberIDsWithoutCrashing() {
        let familyID = UUID(), memberID = UUID(), now = Date()
        let first = FamilyMember(id: memberID, familyID: familyID, displayName: "Alva", role: .child, linkedUserID: nil)
        let duplicate = FamilyMember(id: memberID, familyID: familyID, displayName: "Felaktig dubblett", role: .child, linkedUserID: nil)
        let event = item(familyID: familyID, title: "Träning", date: now.addingTimeInterval(86_400), memberIDs: [memberID])
        let snapshot = CalendarWidgetSnapshot.make(familyName: "Familjen", members: [first, duplicate], items: [event], now: now)
        XCTAssertEqual(snapshot.events.first?.participantLabel, "Alva")
    }

    func testSnapshotCapsEventsAtThirtyAndKeepsNearestEvents() {
        let familyID = UUID(), now = Date()
        let items = (1...35).map { day in
            item(familyID: familyID, title: "Event \(day)", date: now.addingTimeInterval(Double(day) * 86_400), memberIDs: [])
        }
        let snapshot = CalendarWidgetSnapshot.make(familyName: nil, members: [], items: items, now: now)
        XCTAssertEqual(snapshot.events.count, CalendarWidgetSnapshot.maximumEvents)
        XCTAssertEqual(snapshot.events.first?.title, "Event 1")
        XCTAssertEqual(snapshot.events.last?.title, "Event 30")
    }

    func testBusyTodayDoesNotCrowdOutTomorrowFromWidgetSnapshot() {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let now = calendar.date(from: Calendar.current.dateComponents([.year, .month, .day], from: .now))!
            .addingTimeInterval(8 * 3600)
        let familyID = UUID()
        let todayItems = (0..<35).map { index in
            item(familyID: familyID, title: "Idag \(index)",
                date: now.addingTimeInterval(Double(index + 1) * 60), memberIDs: [])
        }
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let tomorrowItems = (0..<3).map { index in
            item(familyID: familyID, title: "Imorgon \(index)",
                date: tomorrowStart.addingTimeInterval(Double(9 + index) * 3600), memberIDs: [])
        }

        let snapshot = CalendarWidgetSnapshot.make(
            familyName: nil, members: [], items: todayItems + tomorrowItems, now: now
        )

        XCTAssertEqual(snapshot.events.count, CalendarWidgetSnapshot.maximumEvents)
        XCTAssertEqual(snapshot.events.filter { calendar.isDate($0.startsAt, inSameDayAs: now) }.count, 27)
        XCTAssertEqual(
            snapshot.events.filter { calendar.isDate($0.startsAt, inSameDayAs: tomorrowStart) }.map(\.title),
            ["Imorgon 0", "Imorgon 1", "Imorgon 2"]
        )
    }

    func testSnapshotRoundTripsThroughJSON() throws {
        let now = Date()
        let snapshot = CalendarWidgetSnapshot.make(familyName: "Testfamiljen", members: [],
            items: [item(familyID: UUID(), title: "Möte", date: now.addingTimeInterval(86_400), memberIDs: [])], now: now)
        let decoded = try JSONDecoder().decode(CalendarWidgetSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(decoded, snapshot)
    }

    func testWidgetOccurrenceDataIsScopedToActiveFamily() {
        let activeFamilyID = UUID(), otherFamilyID = UUID()
        let activeSeries = item(
            familyID: activeFamilyID, title: "Aktiv serie",
            date: Date().addingTimeInterval(86_400), memberIDs: []
        )
        let otherSeries = item(
            familyID: otherFamilyID, title: "Annan serie",
            date: Date().addingTimeInterval(172_800), memberIDs: []
        )
        let activeException = FamilyOccurrenceException(
            seriesID: activeSeries.id, occurrenceDate: activeSeries.startsAt
        )
        let otherException = FamilyOccurrenceException(
            seriesID: otherSeries.id, occurrenceDate: otherSeries.startsAt
        )
        let activeOverrideItem = item(
            familyID: activeFamilyID, title: "Flyttad aktiv",
            date: Date().addingTimeInterval(259_200), memberIDs: []
        )
        let otherOverrideItem = item(
            familyID: otherFamilyID, title: "Flyttad annan",
            date: Date().addingTimeInterval(345_600), memberIDs: []
        )
        let activeOverride = FamilyOccurrenceOverride(
            seriesID: activeSeries.id, occurrenceDate: activeSeries.startsAt, item: activeOverrideItem
        )
        let foreignOverride = FamilyOccurrenceOverride(
            seriesID: otherSeries.id, occurrenceDate: otherSeries.startsAt, item: otherOverrideItem
        )

        let scoped = CalendarWidgetSnapshotWriter.occurrenceDataForActiveFamily(
            familyID: activeFamilyID,
            items: [activeSeries, otherSeries],
            skipping: [activeException, otherException],
            overrides: [activeOverride, foreignOverride]
        )

        XCTAssertEqual(scoped.skipping, [activeException])
        XCTAssertEqual(scoped.overrides, [activeOverride])

        let cleared = CalendarWidgetSnapshotWriter.occurrenceDataForActiveFamily(
            familyID: nil, items: [activeSeries, otherSeries],
            skipping: [activeException, otherException], overrides: [activeOverride, foreignOverride]
        )
        XCTAssertTrue(cleared.skipping.isEmpty)
        XCTAssertTrue(cleared.overrides.isEmpty)
    }

    func testWidgetPublisherOnlyProjectsActiveFamilyAndClearsWhenNoFamily() {
        let activeFamilyID = UUID(), otherFamilyID = UUID()
        let activeItem = item(
            familyID: activeFamilyID, title: "Aktiv familj",
            date: Date().addingTimeInterval(3600), memberIDs: []
        )
        let otherItem = item(
            familyID: otherFamilyID, title: "Annan familj",
            date: Date().addingTimeInterval(7200), memberIDs: []
        )

        let active = CalendarWidgetSnapshotWriter.itemsForActiveFamily(
            familyID: activeFamilyID, items: [activeItem, otherItem], healthRecords: []
        )
        let cleared = CalendarWidgetSnapshotWriter.itemsForActiveFamily(
            familyID: nil, items: [activeItem, otherItem], healthRecords: []
        )

        XCTAssertEqual(active.map(\.id), [activeItem.id])
        XCTAssertTrue(cleared.isEmpty)
    }

    func testWidgetOnlyIncludesExplicitlySharedLinkedHealthVisits() {
        let familyID = UUID(), memberID = UUID()
        let sharedID = UUID(), privateID = UUID(), orphanID = UUID()
        let sharedItem = healthVisit(id: sharedID, familyID: familyID)
        let privateItem = healthVisit(id: privateID, familyID: familyID)
        let orphanItem = healthVisit(id: orphanID, familyID: familyID)
        let unrelated = item(familyID: familyID, title: "Familjemiddag", date: Date().addingTimeInterval(3600), memberIDs: [])
        let sharedRecord = HealthRecord(familyID: familyID, memberID: memberID, type: .appointment,
            title: "Delat besök", startsAt: Date(), visibility: .sharedSummary, calendarItemID: sharedID)
        let privateRecord = HealthRecord(familyID: familyID, memberID: memberID, type: .appointment,
            title: "Privat besök", startsAt: Date(), visibility: .personal, calendarItemID: privateID)
        let visible = CalendarWidgetSnapshotWriter.visibleCalendarItems(
            items: [sharedItem, privateItem, orphanItem, unrelated],
            healthRecords: [sharedRecord, privateRecord]
        )
        XCTAssertEqual(visible.map(\.id), [sharedID, unrelated.id])
    }

    func testExplicitlySharedHealthVisitCanEnterWidgetSnapshot() {
        let familyID = UUID(), memberID = UUID(), itemID = UUID()
        let visit = healthVisit(id: itemID, familyID: familyID)
        let record = HealthRecord(familyID: familyID, memberID: memberID, type: .appointment,
            title: "Delat vårdbesök", startsAt: visit.startsAt, visibility: .sharedSummary, calendarItemID: itemID)
        let visible = CalendarWidgetSnapshotWriter.visibleCalendarItems(items: [visit], healthRecords: [record])
        let snapshot = CalendarWidgetSnapshot.make(familyName: nil, members: [], items: visible)
        XCTAssertEqual(snapshot.events.map(\.title), ["Vårdbesök"])
    }

    func testPrivateDuplicateHealthLinkOverridesSharedLink() {
        let familyID = UUID(), memberID = UUID(), itemID = UUID()
        let event = healthVisit(id: itemID, familyID: familyID)
        let shared = HealthRecord(familyID: familyID, memberID: memberID, type: .appointment,
            title: "Delat", startsAt: Date(), visibility: .sharedSummary, calendarItemID: itemID)
        let personal = HealthRecord(familyID: familyID, memberID: memberID, type: .appointment,
            title: "Privat", startsAt: Date(), visibility: .personal, calendarItemID: itemID)
        XCTAssertTrue(CalendarWidgetSnapshotWriter.visibleCalendarItems(
            items: [event], healthRecords: [shared, personal]
        ).isEmpty)
    }

    func testSharedHealthVisitWidgetSummaryStripsSensitiveCalendarFields() {
        let familyID = UUID(), memberID = UUID(), itemID = UUID()
        var visit = healthVisit(id: itemID, familyID: familyID)
        visit.title = "Cancerutredning – misstänkt diagnos"
        visit.details = "Privat klinisk anteckning"
        visit.location = "Specialistmottagning rum 4"
        visit.latitude = 61.0
        visit.longitude = 17.0
        visit.responsibleMemberID = UUID()
        visit.reminderOffsets = [86_400]

        let record = HealthRecord(familyID: familyID, memberID: memberID, type: .appointment,
            title: "Känslig vårdtitel", startsAt: visit.startsAt,
            provider: "Privat vårdgivare", notes: "Privata anteckningar",
            visibility: .sharedSummary, calendarItemID: itemID)

        let visible = CalendarWidgetSnapshotWriter.visibleCalendarItems(
            items: [visit], healthRecords: [record]
        )

        XCTAssertEqual(visible.count, 1)
        XCTAssertEqual(visible[0].title, HealthRecordType.appointment.title)
        XCTAssertNil(visible[0].details)
        XCTAssertNil(visible[0].location)
        XCTAssertNil(visible[0].latitude)
        XCTAssertNil(visible[0].longitude)
        XCTAssertEqual(visible[0].memberIDs, [memberID])
        XCTAssertFalse(visible[0].isForEveryone)
        XCTAssertNil(visible[0].responsibleMemberID)
        XCTAssertNil(visible[0].reminderOffsets)
    }

    func testSnapshotIncludesEveryBuiltInCalendarCategoryExceptShopping() {
        let familyID = UUID()
        let date = Date().addingTimeInterval(86_400)
        let items = FamilyItemKind.calendarKinds.map { kind in
            FamilyItem(
                id: UUID(), familyID: familyID, title: kind.displayName, details: nil,
                startsAt: date, endsAt: nil, kind: kind, memberID: nil,
                isRecurringYearly: false, reminderOffsets: nil
            )
        }

        let snapshot = CalendarWidgetSnapshot.make(
            familyName: "Familjen", members: [], items: items, now: Date()
        )

        XCTAssertEqual(snapshot.events.count, FamilyItemKind.calendarKinds.count)
        XCTAssertEqual(Set(snapshot.events.map(\.kindName)), Set(FamilyItemKind.calendarKinds.map(\.displayName)))
        XCTAssertEqual(Set(snapshot.events.map(\.symbol)), Set(FamilyItemKind.calendarKinds.map(\.symbol)))
        XCTAssertFalse(snapshot.events.contains { $0.kindName == FamilyItemKind.shopping.displayName })
    }

    private func healthVisit(id: UUID, familyID: UUID) -> FamilyItem {
        FamilyItem(id: id, familyID: familyID, title: "Vårdbesök", details: nil,
            startsAt: Date().addingTimeInterval(3600), endsAt: nil, kind: .healthVisit,
            memberID: nil, isRecurringYearly: false, reminderOffsets: nil)
    }

    private func item(familyID: UUID, title: String, date: Date, memberIDs: [UUID]) -> FamilyItem {
        FamilyItem(id: UUID(), familyID: familyID, title: title, details: nil,
            startsAt: date, endsAt: nil, kind: .event, memberID: memberIDs.first,
            isRecurringYearly: false, reminderOffsets: nil, memberIDs: memberIDs)
    }
}
