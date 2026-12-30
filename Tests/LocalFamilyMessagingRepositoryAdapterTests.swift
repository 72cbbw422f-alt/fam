import XCTest
@testable import Familjen

@MainActor
final class LocalFamilyMessagingRepositoryAdapterTests: XCTestCase {
    func testUnconfiguredSendReturnsOperationSpecificFailure() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let blocker = directory.appendingPathComponent("not-a-directory")
        try Data("file".utf8).write(to: blocker)
        let store = LocalFamilyStore(fileURL: blocker.appendingPathComponent("family.json"))
        let adapter = LocalFamilyMessagingRepositoryAdapter(store: store)

        let result = await adapter.sendMessage("Hej", conversationID: "family", kind: .family)

        XCTAssertEqual(result.failureValue, .notConfigured)
        XCTAssertNotNil(store.persistenceError)
        try? FileManager.default.removeItem(at: directory)
    }

    func testInvalidSendDoesNotInheritAnEarlierPersistenceError() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeFile = directory.appendingPathComponent("family.json")
        let store = LocalFamilyStore(fileURL: storeFile)
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        try FileManager.default.removeItem(at: storeFile)
        try FileManager.default.createDirectory(at: storeFile, withIntermediateDirectories: false)
        let adapter = LocalFamilyMessagingRepositoryAdapter(store: store)

        let failedWrite = await adapter.sendMessage("Ett giltigt meddelande", conversationID: "family", kind: .family)
        XCTAssertEqual(failedWrite.failureValue, .persistence(store.persistenceError ?? ""))

        let result = await adapter.sendMessage("   ", conversationID: "family", kind: .family)

        XCTAssertEqual(result.failureValue, .validation("Skriv ett meddelande på 1–4000 tecken."))
        XCTAssertNotNil(store.persistenceError)
        try? FileManager.default.removeItem(at: directory)
    }

    func testMarkReadPersistenceFailureRollsBackReadState() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeFile = directory.appendingPathComponent("family.json")
        let store = LocalFamilyStore(fileURL: storeFile)
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        let adapter = LocalFamilyMessagingRepositoryAdapter(store: store)
        let sent = await adapter.sendMessage("Hej", conversationID: "family", kind: .family)
        guard case .success = sent else { return XCTFail("Setup message should persist.") }

        try FileManager.default.removeItem(at: storeFile)
        try FileManager.default.createDirectory(at: storeFile, withIntermediateDirectories: false)
        let result = await adapter.markConversationRead("family")

        XCTAssertEqual(result.failureValue, .persistence(store.persistenceError ?? ""))
        XCTAssertNil(store.messages.first?.readAt)
        try? FileManager.default.removeItem(at: directory)
    }

    func testSuccessfulSendReturnsPersistedLocalReceipt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = LocalFamilyStore(fileURL: directory.appendingPathComponent("family.json"))
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        let adapter = LocalFamilyMessagingRepositoryAdapter(store: store)

        let result = await adapter.sendMessage(" Hej ", conversationID: "family", kind: .family)

        guard case .success(let receipt) = result else {
            return XCTFail("A valid message should return a success receipt.")
        }
        XCTAssertEqual(receipt.localRevision, 1)
        XCTAssertEqual(receipt.syncDisposition, .localOnly)
        XCTAssertEqual(store.messages.map(\\.text), ["Hej"])
        try? FileManager.default.removeItem(at: directory)
    }

    func testMarkReadWithNoUnreadMessagesIsSuccessfulNoOp() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = LocalFamilyStore(fileURL: directory.appendingPathComponent("family.json"))
        let adapter = LocalFamilyMessagingRepositoryAdapter(store: store)

        let result = await adapter.markConversationRead("family")

        guard case .success(let receipt) = result else {
            return XCTFail("A no-op read receipt should succeed.")
        }
        XCTAssertEqual(receipt.syncDisposition, .localOnly)
        XCTAssertEqual(receipt.localRevision, 0)
        try? FileManager.default.removeItem(at: directory)
    }
}

private extension Result where Success == RepositoryMutationReceipt, Failure == RepositoryFailure {
    var failureValue: RepositoryFailure? {
        if case .failure(let failure) = self { return failure }
        return nil
    }
}
