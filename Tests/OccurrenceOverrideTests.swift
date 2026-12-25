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

    func testSkipOccurrenceRejectsDatesOutsideSeriesAndAcceptsProjectedOccurrence() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let anchorDate = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchorDate,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let invalidDate = anchorDate.addingTimeInterval(3 * 86_400)
        let invalidCopy = FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: invalidDate, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        )

        store.skipOccurrence(of: invalidCopy)

        XCTAssertTrue(store.skippedOccurrences.isEmpty)
        XCTAssertNotNil(store.persistenceError)

        store.skipOccurrence(of: series)
        XCTAssertEqual(store.skippedOccurrences.count, 1)
        XCTAssertEqual(store.skippedOccurrences.first?.seriesID, series.id)
        XCTAssertTrue(Calendar.current.isDate(
            try XCTUnwrap(store.skippedOccurrences.first?.occurrenceDate),
            inSameDayAs: anchorDate
        ))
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

    func testOccurrenceOverrideRejectsMovingTwoSeriesOccurrencesToSameDate() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Test")
        let anchorDate = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchorDate,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let firstOccurrence = anchorDate
        let secondOccurrence = anchorDate.addingTimeInterval(7 * 86_400)
        let sharedMovedDate = anchorDate.addingTimeInterval(2 * 86_400)

        var firstOverride = series
        firstOverride.title = "Första flyttade mötet"
        firstOverride.startsAt = sharedMovedDate
        firstOverride.recurrenceFrequency = .none
        firstOverride.isRecurringYearly = false
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: firstOccurrence, item: firstOverride
        )
        let savedOverrides = store.occurrenceOverrides

        var secondOverride = series
        secondOverride.title = "Andra flyttade mötet"
        secondOverride.startsAt = sharedMovedDate.addingTimeInterval(3600)
        secondOverride.recurrenceFrequency = .none
        secondOverride.isRecurringYearly = false
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: secondOccurrence, item: secondOverride
        )

        XCTAssertEqual(store.occurrenceOverrides, savedOverrides)
        XCTAssertEqual(store.occurrenceOverrides.count, 1)
        XCTAssertEqual(store.occurrenceOverrides.first?.occurrenceDate, firstOccurrence)
        XCTAssertNotNil(store.persistenceError)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.occurrenceOverrides, savedOverrides)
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
    func testOccurrenceOverrideRejectsMismatchedIdentityAndInvalidCoordinates() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Återkommande möte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let beforeOverrides = store.occurrenceOverrides
        let beforeSkips = store.skippedOccurrences

        let mismatchedIdentity = FamilyItem(
            id: UUID(), familyID: series.familyID, title: series.title,
            details: nil, startsAt: anchor, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        )
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: anchor, item: mismatchedIdentity
        )
        XCTAssertEqual(store.occurrenceOverrides, beforeOverrides)
        XCTAssertEqual(store.skippedOccurrences, beforeSkips)
        XCTAssertNotNil(store.persistenceError)

        var invalidCoordinates = series
        invalidCoordinates.recurrenceFrequency = .none
        invalidCoordinates.isRecurringYearly = false
        invalidCoordinates.latitude = 91
        invalidCoordinates.longitude = 10
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: anchor, item: invalidCoordinates
        )
        XCTAssertEqual(store.occurrenceOverrides, beforeOverrides)
        XCTAssertEqual(store.skippedOccurrences, beforeSkips)
        XCTAssertNotNil(store.persistenceError)
    }

    func testOccurrenceOverrideRejectsDateOutsideRecurringSeries() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Test")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 11, day: 2, hour: 9, minute: 15
        )))
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let unrelatedDate = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 11, day: 25, hour: 9, minute: 15
        )))
        let beforeAnchor = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 10, day: 26, hour: 9, minute: 15
        )))
        let beforeOverrides = store.occurrenceOverrides
        var overrideItem = series
        overrideItem.recurrenceFrequency = .none
        overrideItem.isRecurringYearly = false

        for invalidDate in [unrelatedDate, beforeAnchor] {
            store.saveOccurrenceOverride(
                seriesID: series.id, occurrenceDate: invalidDate, item: overrideItem
            )
            XCTAssertEqual(store.occurrenceOverrides, beforeOverrides)
            XCTAssertNotNil(store.persistenceError)
        }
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


    func testDeletingRecurringSeriesRemovesAllOverridesAndSkipsPersistently() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let skippedDate = anchor.addingTimeInterval(7 * 86_400)
        let overriddenDate = anchor.addingTimeInterval(14 * 86_400)
        var overriddenItem = series
        overriddenItem.title = "Flyttat möte"
        overriddenItem.startsAt = overriddenDate.addingTimeInterval(3600)

        store.skipOccurrence(of: FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: skippedDate, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        ))
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: overriddenDate, item: overriddenItem
        )
        XCTAssertEqual(store.skippedOccurrences.count, 1)
        XCTAssertEqual(store.occurrenceOverrides.count, 1)

        store.deleteItem(series)

        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(store.skippedOccurrences.isEmpty)
        XCTAssertTrue(store.occurrenceOverrides.isEmpty)
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(reloaded.items.isEmpty)
        XCTAssertTrue(reloaded.skippedOccurrences.isEmpty)
        XCTAssertTrue(reloaded.occurrenceOverrides.isEmpty)
    }

    func testFailedSeriesDeletionRestoresSeriesAndOccurrenceMetadata() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let skippedDate = anchor.addingTimeInterval(7 * 86_400)
        let overrideDate = anchor.addingTimeInterval(14 * 86_400)
        var overrideItem = series
        overrideItem.title = "Ändrat möte"
        overrideItem.startsAt = overrideDate.addingTimeInterval(3600)
        store.skipOccurrence(of: FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: skippedDate, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        ))
        store.saveOccurrenceOverride(seriesID: series.id, occurrenceDate: overrideDate, item: overrideItem)
        let previousItems = store.items
        let previousSkips = store.skippedOccurrences
        let previousOverrides = store.occurrenceOverrides

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)
        store.deleteItem(series)

        XCTAssertEqual(store.items, previousItems)
        XCTAssertEqual(store.skippedOccurrences, previousSkips)
        XCTAssertEqual(store.occurrenceOverrides, previousOverrides)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

    func testSkippingMovedOccurrenceUsesOriginalSeriesDateAndRemovesOverride() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Test")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 11, day: 2, hour: 9
        )))
        let originalOccurrence = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 11, day: 9, hour: 9
        )))
        let movedDate = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 11, day: 10, hour: 11
        )))
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [3600],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        var movedItem = series
        movedItem.title = "Veckomöte – flyttat"
        movedItem.startsAt = movedDate
        movedItem.recurrenceFrequency = .none
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalOccurrence, item: movedItem
        )
        XCTAssertEqual(store.occurrenceOverrides.count, 1)

        store.skipOccurrence(of: movedItem)

        XCTAssertTrue(store.occurrenceOverrides.isEmpty)
        XCTAssertEqual(store.skippedOccurrences.count, 1)
        XCTAssertEqual(store.skippedOccurrences.first?.occurrenceDate, originalOccurrence)
        let next = DashboardViewModel.project(
            [series], from: originalOccurrence.addingTimeInterval(-60),
            skipping: store.skippedOccurrences, overrides: store.occurrenceOverrides
        ).first
        XCTAssertEqual(next?.startsAt, originalOccurrence.addingTimeInterval(7 * 86_400))
        XCTAssertNil(store.persistenceError)
    }
    func testEditingSeriesTimePreservesValidSkippedAndOverriddenOccurrences() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Test")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 11, day: 2, hour: 9
        )))
        let skippedDate = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 11, day: 9, hour: 9
        )))
        let overriddenDate = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 11, day: 16, hour: 9
        )))
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        store.skipOccurrence(of: FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: skippedDate, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        ))
        var overrideItem = series
        overrideItem.title = "Möte flyttat"
        overrideItem.startsAt = overriddenDate.addingTimeInterval(3600)
        overrideItem.recurrenceFrequency = .none
        overrideItem.isRecurringYearly = false
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: overriddenDate, item: overrideItem
        )
        XCTAssertEqual(store.skippedOccurrences.count, 1)
        XCTAssertEqual(store.occurrenceOverrides.count, 1)

        store.saveCalendarItem(
            id: series.id, title: "Veckomöte – uppdaterat", details: nil,
            startsAt: anchor.addingTimeInterval(3600), kind: .event,
            memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], recurrenceFrequency: .weekly
        )

        XCTAssertEqual(store.skippedOccurrences.count, 1)
        XCTAssertEqual(store.skippedOccurrences.first?.occurrenceDate, skippedDate)
        XCTAssertEqual(store.occurrenceOverrides.count, 1)
        XCTAssertEqual(store.occurrenceOverrides.first?.occurrenceDate, overriddenDate)
        XCTAssertNil(store.persistenceError)
    }

    func testEditingSeriesWeekdayRemovesExceptionsThatNoLongerMatch() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Test")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 11, day: 2, hour: 9
        )))
        let skippedDate = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 11, day: 9, hour: 9
        )))
        let overriddenDate = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 11, day: 16, hour: 9
        )))
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        store.skipOccurrence(of: FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: skippedDate, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        ))
        var overrideItem = series
        overrideItem.startsAt = overriddenDate.addingTimeInterval(3600)
        overrideItem.recurrenceFrequency = .none
        overrideItem.isRecurringYearly = false
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: overriddenDate, item: overrideItem
        )

        store.saveCalendarItem(
            id: series.id, title: series.title, details: nil,
            startsAt: anchor.addingTimeInterval(86_400), kind: .event,
            memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], recurrenceFrequency: .weekly
        )

        XCTAssertTrue(store.skippedOccurrences.isEmpty)
        XCTAssertTrue(store.occurrenceOverrides.isEmpty)
        XCTAssertNil(store.persistenceError)
    }

    func testOccurrenceOverrideRejectsNonFiniteReplacementDates() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Test")
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let before = store.occurrenceOverrides

        var invalidStart = series
        invalidStart.recurrenceFrequency = .none
        invalidStart.isRecurringYearly = false
        invalidStart.startsAt = Date(timeIntervalSince1970: .nan)
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: anchor, item: invalidStart
        )
        XCTAssertEqual(store.occurrenceOverrides, before)
        XCTAssertNotNil(store.persistenceError)

        var invalidEnd = series
        invalidEnd.recurrenceFrequency = .none
        invalidEnd.isRecurringYearly = false
        invalidEnd.endsAt = Date(timeIntervalSince1970: .infinity)
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: anchor, item: invalidEnd
        )
        XCTAssertEqual(store.occurrenceOverrides, before)
        XCTAssertNotNil(store.persistenceError)
    }

    func testOccurrenceMutationsRejectLegacySeriesWithoutStoredTimeZone() throws {
        let (initialStore, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        initialStore.createFamily(name: "Familjen", ownerName: "Test")
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        initialStore.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )

        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        let data = try Data(contentsOf: snapshotURL)
        var snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var items = try XCTUnwrap(snapshot["items"] as? [[String: Any]])
        items[0]["recurrenceTimeZoneIdentifier"] = NSNull()
        snapshot["items"] = items
        let legacyData = try JSONSerialization.data(withJSONObject: snapshot)
        try legacyData.write(to: snapshotURL, options: .atomic)

        let store = LocalFamilyStore(fileURL: snapshotURL)
        let series = try XCTUnwrap(store.items.first)
        let occurrence = FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: series.startsAt, endsAt: nil, kind: series.kind,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        )

        store.skipOccurrence(of: occurrence)
        XCTAssertTrue(store.skippedOccurrences.isEmpty)
        XCTAssertNotNil(store.persistenceError)

        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: series.startsAt, item: occurrence
        )
        XCTAssertTrue(store.occurrenceOverrides.isEmpty)
        XCTAssertNotNil(store.persistenceError)
    }

}
