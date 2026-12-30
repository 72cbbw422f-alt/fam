import XCTest
@testable import Familjen

@MainActor
final class LocalCalendarRepositoryAdapterTests: XCTestCase {
    func testInvalidCalendarSaveDoesNotInheritEarlierPersistenceError() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeFile = directory.appendingPathComponent("family.json")
        let store = LocalFamilyStore(fileURL: storeFile)
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        try FileManager.default.removeItem(at: storeFile)
        try FileManager.default.createDirectory(at: storeFile, withIntermediateDirectories: false)
        let adapter = LocalCalendarRepositoryAdapter(store: store)

        let failedWrite = await adapter.saveCalendarItem(
            id: nil, title: "Möte", details: nil, startsAt: .now, kind: .event,
            memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], location: nil,
            latitude: nil, longitude: nil, recurrenceFrequency: .none
        )
        guard case .failure(.persistence) = failedWrite else {
            return XCTFail("The failed write must be reported as a persistence failure.")
        }

        let invalidSave = await adapter.saveCalendarItem(
            id: nil, title: "   ", details: nil, startsAt: .now, kind: .event,
            memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], location: nil,
            latitude: nil, longitude: nil, recurrenceFrequency: .none
        )

        guard case .failure(.validation) = invalidSave else {
            return XCTFail("Validation must be scoped to this save, not the previous write.")
        }
        try? FileManager.default.removeItem(at: directory)
    }

    func testFailedCalendarSaveRollsBackInsertedItem() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeFile = directory.appendingPathComponent("family.json")
        let store = LocalFamilyStore(fileURL: storeFile)
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        try FileManager.default.removeItem(at: storeFile)
        try FileManager.default.createDirectory(at: storeFile, withIntermediateDirectories: false)
        let adapter = LocalCalendarRepositoryAdapter(store: store)

        let result = await adapter.saveCalendarItem(
            id: nil, title: "Möte", details: nil, startsAt: .now, kind: .event,
            memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], location: nil,
            latitude: nil, longitude: nil, recurrenceFrequency: .none
        )

        guard case .failure(.persistence) = result else {
            return XCTFail("The write should fail.")
        }
        XCTAssertTrue(store.items.isEmpty)
        try? FileManager.default.removeItem(at: directory)
    }

    func testRepeatedSkipReturnsNoOpWithoutAdvancingRevision() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = LocalFamilyStore(fileURL: directory.appendingPathComponent("family.json"))
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        _ = store.saveCalendarItem(
            id: nil, title: "Återkommande", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_900_000_000), kind: .event,
            memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: true, reminderOffsets: [], location: nil,
            latitude: nil, longitude: nil, recurrenceFrequency: .yearly
        )
        let item = try XCTUnwrap(store.items.first)
        let adapter = LocalCalendarRepositoryAdapter(store: store)

        let first = await adapter.skipOccurrence(of: item)
        let second = await adapter.skipOccurrence(of: item)

        guard case .success(let firstReceipt) = first,
              case .success(let secondReceipt) = second else {
            return XCTFail("Both the initial skip and duplicate no-op should succeed.")
        }
        XCTAssertEqual(firstReceipt.localRevision, 1)
        XCTAssertEqual(secondReceipt.localRevision, 1)
        try? FileManager.default.removeItem(at: directory)
    }

    func testFailedCalendarDeleteRollsBackExistingItem() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeFile = directory.appendingPathComponent("family.json")
        let store = LocalFamilyStore(fileURL: storeFile)
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        _ = store.saveCalendarItem(
            id: nil, title: "Möte", details: nil, startsAt: .now, kind: .event,
            memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], location: nil,
            latitude: nil, longitude: nil, recurrenceFrequency: .none
        )
        let item = try XCTUnwrap(store.items.first)
        try FileManager.default.removeItem(at: storeFile)
        try FileManager.default.createDirectory(at: storeFile, withIntermediateDirectories: false)
        let adapter = LocalCalendarRepositoryAdapter(store: store)

        let result = await adapter.deleteItem(item)

        guard case .failure(.persistence) = result else {
            return XCTFail("The failed delete must report a persistence failure.")
        }
        XCTAssertEqual(store.items.map(\\.id), [item.id])
        try? FileManager.default.removeItem(at: directory)
    }

    func testFailedSkipOccurrenceRollsBackSkipException() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeFile = directory.appendingPathComponent("family.json")
        let store = LocalFamilyStore(fileURL: storeFile)
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        _ = store.saveCalendarItem(
            id: nil, title: "Återkommande", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_900_000_000), kind: .event,
            memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: true, reminderOffsets: [], location: nil,
            latitude: nil, longitude: nil, recurrenceFrequency: .yearly
        )
        let item = try XCTUnwrap(store.items.first)
        try FileManager.default.removeItem(at: storeFile)
        try FileManager.default.createDirectory(at: storeFile, withIntermediateDirectories: false)
        let adapter = LocalCalendarRepositoryAdapter(store: store)

        let result = await adapter.skipOccurrence(of: item)

        guard case .failure(.persistence) = result else {
            return XCTFail("The failed skip must report a persistence failure.")
        }
        XCTAssertTrue(store.skippedOccurrences.isEmpty)
        try? FileManager.default.removeItem(at: directory)
    }


    func testFailedOccurrenceOverrideRestoresPreviousOverrideAndSkippedOccurrences() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeFile = directory.appendingPathComponent("family.json")
        let store = LocalFamilyStore(fileURL: storeFile)
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        let seriesDate = Date(timeIntervalSince1970: 1_900_000_000)
        _ = store.saveCalendarItem(
            id: nil, title: "Återkommande", details: nil, startsAt: seriesDate,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: true, reminderOffsets: [],
            location: nil, latitude: nil, longitude: nil, recurrenceFrequency: .yearly
        )
        let series = try XCTUnwrap(store.items.first)
        let oldOverrideDate = Calendar.current.date(byAdding: .day, value: 1, to: seriesDate)!
        let skippedDate = Calendar.current.date(byAdding: .day, value: 2, to: seriesDate)!
        let oldOverrideItem = FamilyItem(
            id: UUID(), familyID: series.familyID, title: "Tidigare ändring",
            details: nil, startsAt: oldOverrideDate, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            memberIDs: [], isForEveryone: true, recurrenceFrequency: .none
        )
        guard case .success(true) = store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: oldOverrideDate, item: oldOverrideItem
        ) else { return XCTFail("Initial override should save.") }
        let skippedItem = FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: series.details, startsAt: skippedDate, endsAt: series.endsAt,
            kind: series.kind, memberID: series.memberID,
            isRecurringYearly: series.isRecurringYearly, reminderOffsets: series.reminderOffsets,
            memberIDs: series.memberIDs, isForEveryone: series.isForEveryone,
            recurrenceFrequency: series.recurrenceFrequency
        )
        guard case .success(true) = store.skipOccurrence(of: skippedItem) else { return XCTFail("Initial skip should save.") }
        let previousOverrides = store.occurrenceOverrides
        let previousSkipped = store.skippedOccurrences

        try FileManager.default.removeItem(at: storeFile)
        try FileManager.default.createDirectory(at: storeFile, withIntermediateDirectories: false)
        let replacement = FamilyItem(
            id: UUID(), familyID: series.familyID, title: "Misslyckad ändring",
            details: nil, startsAt: skippedDate, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            memberIDs: [], isForEveryone: true, recurrenceFrequency: .none
        )
        let adapter = LocalCalendarRepositoryAdapter(store: store)

        let result = await adapter.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: skippedDate, item: replacement
        )

        guard case .failure(.persistence) = result else {
            return XCTFail("The failed occurrence override must report a persistence failure.")
        }
        XCTAssertEqual(store.occurrenceOverrides.count, previousOverrides.count)
        XCTAssertEqual(store.occurrenceOverrides.first?.item.title, previousOverrides.first?.item.title)
        XCTAssertEqual(store.skippedOccurrences.count, previousSkipped.count)
        XCTAssertEqual(store.skippedOccurrences.first?.occurrenceDate, previousSkipped.first?.occurrenceDate)
        try? FileManager.default.removeItem(at: directory)
    }

}
