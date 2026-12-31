import XCTest
@testable import Familjen

@MainActor
final class OccurrenceOverrideRestorationTests: XCTestCase {
    private func makeStore() throws -> (LocalFamilyStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenOverrideRestore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json")), directory)
    }

    func testEditingPreviouslySkippedOccurrenceRestoresItAndPersistsOverride() throws {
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
        let occurrence = FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: originalDate, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: FamilyRecurrenceFrequency.none
        )

        store.skipOccurrence(of: occurrence)
        XCTAssertEqual(store.skippedOccurrences.count, 1)

        let movedDate = originalDate.addingTimeInterval(86_400)
        var edited = occurrence
        edited.title = "Veckomöte – flyttat"
        edited.startsAt = movedDate
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: edited
        )

        XCTAssertTrue(store.skippedOccurrences.isEmpty)
        XCTAssertEqual(store.occurrenceOverrides.count, 1)
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(reloaded.skippedOccurrences.isEmpty)
        XCTAssertEqual(reloaded.occurrenceOverrides.first?.item.title, "Veckomöte – flyttat")
        XCTAssertEqual(reloaded.occurrenceOverrides.first?.item.startsAt, movedDate)

        let projected = DashboardViewModel.project(
            reloaded.items, from: originalDate,
            skipping: reloaded.skippedOccurrences, overrides: reloaded.occurrenceOverrides
        )
        XCTAssertEqual(projected.first?.title, "Veckomöte – flyttat")
        XCTAssertEqual(projected.first?.startsAt, movedDate)
    }

    func testFailedOverrideSaveRestoresBothExistingSkipAndOverrides() throws {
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
        let occurrence = FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: originalDate, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: FamilyRecurrenceFrequency.none
        )
        store.skipOccurrence(of: occurrence)
        let originalSkips = store.skippedOccurrences
        let originalOverrides = store.occurrenceOverrides

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)
        var edited = occurrence
        edited.title = "Ändrad aktivitet"
        edited.startsAt = originalDate.addingTimeInterval(3600)

        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: edited
        )

        XCTAssertEqual(store.skippedOccurrences, originalSkips)
        XCTAssertEqual(store.occurrenceOverrides, originalOverrides)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }
    func testSavingSecondOverrideAtSameStartTimeIsRejected() throws {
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
        let firstOriginal = anchor.addingTimeInterval(7 * 86_400)
        let secondOriginal = anchor.addingTimeInterval(14 * 86_400)
        let sharedMovedDate = anchor.addingTimeInterval(20 * 86_400)

        var firstOverride = series
        firstOverride.title = "Första tillfället"
        firstOverride.startsAt = sharedMovedDate
        firstOverride.recurrenceFrequency = .none
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: firstOriginal, item: firstOverride
        )

        var secondOverride = series
        secondOverride.title = "Andra tillfället"
        // Different Date values within the same displayed identity second
        // must be rejected because the calendar row key truncates to seconds.
        secondOverride.startsAt = sharedMovedDate.addingTimeInterval(0.5)
        secondOverride.recurrenceFrequency = .none
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: secondOriginal, item: secondOverride
        )

        XCTAssertEqual(store.occurrenceOverrides.count, 1)
        XCTAssertEqual(store.occurrenceOverrides.first?.occurrenceDate, firstOriginal)
        XCTAssertNotNil(store.persistenceError)
    }

    func testSkippingMovedOverrideUsesOriginalOccurrenceDate() throws {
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
        let movedDate = originalDate.addingTimeInterval(2 * 86_400)
        var movedOccurrence = series
        movedOccurrence.title = "Veckomöte – flyttat"
        movedOccurrence.startsAt = movedDate
        movedOccurrence.recurrenceFrequency = .none
        movedOccurrence.isRecurringYearly = false
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: movedOccurrence
        )

        store.skipOccurrence(of: movedOccurrence)

        XCTAssertTrue(store.occurrenceOverrides.isEmpty)
        XCTAssertEqual(store.skippedOccurrences.count, 1)
        XCTAssertEqual(store.skippedOccurrences.first?.occurrenceDate, originalDate)

        let projected = DashboardViewModel.project(
            store.items, from: originalDate, skipping: store.skippedOccurrences,
            overrides: store.occurrenceOverrides
        )
        XCTAssertFalse(projected.contains { $0.startsAt == movedDate })
        XCTAssertEqual(projected.first?.startsAt,
                       Calendar.current.date(byAdding: .day, value: 7, to: originalDate))
    }

}
