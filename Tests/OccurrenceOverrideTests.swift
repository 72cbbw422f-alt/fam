import XCTest
@testable import Familjen

@MainActor
final class OccurrenceOverrideTests: XCTestCase {
    private func makeStore() throws -> (LocalFamilyStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenOccurrenceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json")), directory)
    }

    func testOccurrenceOverridePersistsByOriginalDateAndReplacesInsteadOfDuplicating() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")

        let originalDate = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: originalDate,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let movedDate = originalDate.addingTimeInterval(86_400)
        let movedOccurrence = FamilyItem(
            id: series.id, familyID: series.familyID, title: "Veckomöte – flyttat",
            details: "Ny tid", startsAt: movedDate, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [3600],
            isForEveryone: true, recurrenceFrequency: FamilyRecurrenceFrequency.none
        )

        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: movedOccurrence
        )

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.occurrenceOverrides.count, 1)
        XCTAssertEqual(reloaded.occurrenceOverrides.first?.seriesID, series.id)
        XCTAssertEqual(reloaded.occurrenceOverrides.first?.occurrenceDate, originalDate)
        XCTAssertEqual(reloaded.occurrenceOverrides.first?.item.startsAt, movedDate)

        var revisedOccurrence = movedOccurrence
        revisedOccurrence.title = "Veckomöte – ny tid"
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: revisedOccurrence
        )

        XCTAssertEqual(store.occurrenceOverrides.count, 1)
        XCTAssertEqual(store.occurrenceOverrides.first?.item.title, "Veckomöte – ny tid")
    }

    func testFailedOccurrenceOverrideWriteRollsBackWithoutLosingExistingOverrides() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let originalDate = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: originalDate,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let firstOverride = FamilyItem(
            id: series.id, familyID: series.familyID, title: "Första ändringen",
            details: nil, startsAt: originalDate.addingTimeInterval(3600),
            endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: []
        )
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: firstOverride
        )
        let originalOverrides = store.occurrenceOverrides

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)
        let secondDate = originalDate.addingTimeInterval(7 * 86_400)
        let secondOverride = FamilyItem(
            id: series.id, familyID: series.familyID, title: "Andra ändringen",
            details: nil, startsAt: secondDate.addingTimeInterval(3600),
            endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: []
        )

        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: secondDate, item: secondOverride
        )

        XCTAssertEqual(store.occurrenceOverrides, originalOverrides)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }
    func testMovedOverrideFromPastOriginalDateRemainsUpcoming() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 8)))
        let originalOccurrence = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 9)))
        let movedDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 11)))
        let item = FamilyItem(
            id: UUID(), familyID: UUID(), title: "Veckomöte", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [3600], recurrenceFrequency: .weekly
        )
        var overrideItem = item
        overrideItem.title = "Veckomöte – flyttat"
        overrideItem.startsAt = movedDate
        let override = FamilyOccurrenceOverride(
            seriesID: item.id, occurrenceDate: originalOccurrence, item: overrideItem
        )

        let projected = DashboardViewModel.project([item], from: now, overrides: [override])
        XCTAssertEqual(projected.first?.title, "Veckomöte – flyttat")
        XCTAssertEqual(projected.first?.startsAt, movedDate)
    }


    func testUpcomingOverrideIsProjectedExactlyOnce() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 8)))
        let originalOccurrence = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 9)))
        let movedDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 11)))
        let series = FamilyItem(
            id: UUID(), familyID: UUID(), title: "Veckomöte", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [3600],
            recurrenceFrequency: .weekly
        )
        var overrideItem = series
        overrideItem.title = "Veckomöte – flyttat"
        overrideItem.startsAt = movedDate
        let override = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalOccurrence, item: overrideItem
        )

        let projected = DashboardViewModel.project([series], from: now, overrides: [override])
        let movedOccurrences = projected.filter { $0.title == "Veckomöte – flyttat" }

        XCTAssertEqual(movedOccurrences.count, 1)
        XCTAssertEqual(movedOccurrences.first?.startsAt, movedDate)
        XCTAssertEqual(projected.count, 2)
    }


    func testMultipleUpcomingOverridesInSameSeriesAreAllProjected() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 8)))
        let firstOriginal = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 9)))
        let secondOriginal = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9)))
        let firstMoved = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 11)))
        let secondMoved = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 13)))
        let series = FamilyItem(
            id: UUID(), familyID: UUID(), title: "Veckomöte", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        var firstItem = series
        firstItem.title = "Första flyttade mötet"
        firstItem.startsAt = firstMoved
        firstItem.recurrenceFrequency = .none
        var secondItem = series
        secondItem.title = "Andra flyttade mötet"
        secondItem.startsAt = secondMoved
        secondItem.recurrenceFrequency = .none
        let overrides = [
            FamilyOccurrenceOverride(seriesID: series.id, occurrenceDate: firstOriginal, item: firstItem),
            FamilyOccurrenceOverride(seriesID: series.id, occurrenceDate: secondOriginal, item: secondItem)
        ]

        let projected = DashboardViewModel.project([series], from: now, overrides: overrides)

        XCTAssertEqual(projected.filter { $0.title == "Första flyttade mötet" }.count, 1)
        XCTAssertEqual(projected.filter { $0.title == "Andra flyttade mötet" }.count, 1)
        XCTAssertTrue(projected.contains { $0.startsAt == firstMoved })
        XCTAssertTrue(projected.contains { $0.startsAt == secondMoved })
    }

    func testRecurringProjectionPreservesEventDuration() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9)))
        let end = start.addingTimeInterval(2 * 60 * 60)
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 8)))
        let series = FamilyItem(
            id: UUID(), familyID: UUID(), title: "Långt möte", details: nil,
            startsAt: start, endsAt: end, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )

        let projected = try XCTUnwrap(DashboardViewModel.project([series], from: now).first)
        let projectedEnd = try XCTUnwrap(projected.endsAt)

        XCTAssertEqual(projected.startsAt, calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 9)))
        XCTAssertEqual(projectedEnd.timeIntervalSince(projected.startsAt), 2 * 60 * 60, accuracy: 1)
    }


    func testProjectionContinuesAfterMoreThanFourHundredSkippedOccurrences() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 8)))
        let series = FamilyItem(
            id: UUID(), familyID: UUID(), title: "Veckomöte", details: nil,
            startsAt: start, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let firstUpcoming = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 9)))
        let exceptions = (0...400).compactMap { week -> FamilyOccurrenceException? in
            guard let occurrence = calendar.date(byAdding: .day, value: week * 7, to: firstUpcoming) else {
                return nil
            }
            return FamilyOccurrenceException(seriesID: series.id, occurrenceDate: occurrence)
        }
        let expected = try XCTUnwrap(calendar.date(byAdding: .day, value: 401 * 7, to: firstUpcoming))

        let projected = DashboardViewModel.project([series], from: now, skipping: exceptions)

        XCTAssertEqual(projected.first?.startsAt, expected)
    }


    func testCreatingRecurringCalendarItemsPersistsFrequencyAndProjectsNextOccurrence() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 10)))
        let cases: [(FamilyRecurrenceFrequency, DateComponents, DateComponents)] = [
            (.weekly,
             DateComponents(year: 2026, month: 12, day: 25, hour: 9),
             DateComponents(year: 2027, month: 1, day: 8, hour: 9)),
            (.monthly,
             DateComponents(year: 2026, month: 12, day: 15, hour: 9),
             DateComponents(year: 2027, month: 1, day: 15, hour: 9)),
            (.yearly,
             DateComponents(year: 2026, month: 4, day: 14, hour: 9),
             DateComponents(year: 2027, month: 4, day: 14, hour: 9))
        ]

        for (frequency, anchorComponents, expectedComponents) in cases {
            let anchor = try XCTUnwrap(calendar.date(from: anchorComponents))
            let expected = try XCTUnwrap(calendar.date(from: expectedComponents))
            store.saveCalendarItem(
                id: nil, title: "Återkommande test", details: nil, startsAt: anchor,
                kind: .event, memberIDs: [], isForEveryone: true,
                responsibleMemberID: nil, recurring: false, reminderOffsets: [],
                recurrenceFrequency: frequency
            )

            let series = try XCTUnwrap(store.items.last)
            XCTAssertEqual(series.recurrenceFrequency, frequency)
            let projected = try XCTUnwrap(
                DashboardViewModel.project([series], from: now).first
            )
            XCTAssertEqual(projected.startsAt, expected)
        }
    }


    func testNotificationTargetFallsBackToSeriesWhenOccurrenceIsNoLongerProjected() throws {
        let id = UUID()
        let familyID = UUID()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 9)))
        let staleOccurrence = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 8, hour: 9)))
        let laterOccurrence = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 15, hour: 9)))
        let series = FamilyItem(
            id: id, familyID: familyID, title: "Återkommande", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: []
        )
        var projected = series
        projected.startsAt = laterOccurrence

        let target = FamilyCalendarViewModel.notificationTarget(
            itemID: id,
            occurrenceStart: staleOccurrence,
            projectedItems: [projected],
            sourceItems: [series],
            calendar: calendar
        )
        XCTAssertEqual(target?.startsAt, anchor)
    }

    func testNotificationTargetSelectsExactProjectedOccurrenceWhenAvailable() throws {
        let id = UUID()
        let familyID = UUID()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 9)))
        let occurrence = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 8, hour: 9)))
        let series = FamilyItem(
            id: id, familyID: familyID, title: "Återkommande", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: []
        )
        var projected = series
        projected.startsAt = occurrence

        let target = FamilyCalendarViewModel.notificationTarget(
            itemID: id,
            occurrenceStart: occurrence,
            projectedItems: [projected],
            sourceItems: [series],
            calendar: calendar
        )
        XCTAssertEqual(target?.startsAt, occurrence)
    }


    func testCalendarProjectionIncludesEveryWeeklyOccurrenceInRequestedRange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 18)))
        let from = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 0)))
        let through = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 25, hour: 23)))
        let series = FamilyItem(
            id: UUID(), familyID: UUID(), title: "Veckoträff", details: nil,
            startsAt: start, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [], recurrenceFrequency: .weekly
        )

        let projected = DashboardViewModel.project([series], from: from, through: through)

        XCTAssertEqual(projected.map(\\.startsAt), [
            start,
            try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: start)),
            try XCTUnwrap(calendar.date(byAdding: .day, value: 14, to: start)),
            try XCTUnwrap(calendar.date(byAdding: .day, value: 21, to: start))
        ])
    }

}
