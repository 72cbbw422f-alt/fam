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

}
