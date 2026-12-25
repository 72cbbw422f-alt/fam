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

        let entry = FamilySyncJournalEntry(
            recordType: "FamilyMessage",
            recordName: "FamilyMessage-00000000-0000-0000-0000-000000000001",
            familyScope: "family-a",
            operation: .upsert,
            payload: Data("{\"text\":\"hello\"}".utf8)
        )

        let firstStore = LocalFamilyStore(fileURL: url)
        try firstStore.enqueueSyncMutation(entry)
        XCTAssertEqual(firstStore.syncJournal.entries, [entry])

        let reopenedStore = LocalFamilyStore(fileURL: url)
        XCTAssertEqual(reopenedStore.syncJournal.entries, [entry])
    }

    func testAcknowledgementIsPersisted() throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let entry = FamilySyncJournalEntry(
            recordType: "FamilyMessage",
            recordName: "FamilyMessage-00000000-0000-0000-0000-000000000002",
            familyScope: "family-a",
            operation: .upsert,
            payload: Data("{}".utf8)
        )

        let store = LocalFamilyStore(fileURL: url)
        try store.enqueueSyncMutation(entry)
        try store.acknowledgeSyncMutation(entry.mutationID)

        let reopenedStore = LocalFamilyStore(fileURL: url)
        XCTAssertEqual(reopenedStore.syncJournal.pendingCount, 0)
    }

    func testFailureMetadataIsPersisted() throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let entry = FamilySyncJournalEntry(
            recordType: "FamilyMessage",
            recordName: "FamilyMessage-00000000-0000-0000-0000-000000000003",
            familyScope: "family-a",
            operation: .upsert,
            payload: Data("{}".utf8)
        )

        let store = LocalFamilyStore(fileURL: url)
        try store.enqueueSyncMutation(entry)
        try store.recordSyncMutationFailure(entry.mutationID, message: "Temporary network failure")

        let reopenedStore = LocalFamilyStore(fileURL: url)
        XCTAssertEqual(reopenedStore.syncJournal.entries.first?.attemptCount, 1)
        XCTAssertEqual(reopenedStore.syncJournal.entries.first?.lastError, "Temporary network failure")
    }
}
