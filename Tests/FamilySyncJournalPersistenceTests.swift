import XCTest
@testable import Familjen

@MainActor
final class FamilySyncJournalPersistenceTests: XCTestCase {
    private func temporaryStoreURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenSyncJournalTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("familjen-local-data.json")
    }

    func testJournalSurvivesStoreRecreation() throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let firstStore = LocalFamilyStore(fileURL: url)
        firstStore.createFamily(name: "Familjen", ownerName: "Vuxen")
        let familyID = try XCTUnwrap(firstStore.family?.id)
        let entry = FamilySyncJournalEntry(
            recordType: "FamilyMessage",
            recordName: "FamilyMessage-00000000-0000-0000-0000-000000000001",
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .upsert,
            payload: Data("{\"text\":\"hello\"}".utf8)
        )

        try firstStore.enqueueSyncMutation(entry)
        XCTAssertTrue(firstStore.syncJournal.entries.contains(entry))

        let reopenedStore = LocalFamilyStore(fileURL: url)
        XCTAssertEqual(reopenedStore.syncJournal.entries, firstStore.syncJournal.entries)
    }

    func testAcknowledgementIsPersisted() throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = LocalFamilyStore(fileURL: url)
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let familyID = try XCTUnwrap(store.family?.id)
        let entry = FamilySyncJournalEntry(
            recordType: "FamilyMessage",
            recordName: "FamilyMessage-00000000-0000-0000-0000-000000000002",
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .upsert,
            payload: Data("{}".utf8)
        )

        try store.enqueueSyncMutation(entry)
        try store.acknowledgeSyncMutation(entry.mutationID)

        let reopenedStore = LocalFamilyStore(fileURL: url)
        XCTAssertFalse(reopenedStore.syncJournal.entries.contains { $0.recordName == entry.recordName })
        XCTAssertEqual(reopenedStore.syncJournal.entries, store.syncJournal.entries)
    }

    func testFailureMetadataIsPersisted() throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = LocalFamilyStore(fileURL: url)
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let familyID = try XCTUnwrap(store.family?.id)
        let entry = FamilySyncJournalEntry(
            recordType: "FamilyMessage",
            recordName: "FamilyMessage-00000000-0000-0000-0000-000000000003",
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .upsert,
            payload: Data("{}".utf8)
        )

        try store.enqueueSyncMutation(entry)
        try store.recordSyncMutationFailure(entry.mutationID, message: "Temporary network failure")

        let reopenedStore = LocalFamilyStore(fileURL: url)
        let restoredEntry = try XCTUnwrap(reopenedStore.syncJournal.entries.first {
            $0.recordName == entry.recordName
        })
        XCTAssertEqual(restoredEntry.attemptCount, 1)
        XCTAssertEqual(restoredEntry.lastError, "Temporary network failure")
    }
}
