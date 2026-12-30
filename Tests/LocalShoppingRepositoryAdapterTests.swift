import XCTest
@testable import Familjen

@MainActor
final class LocalShoppingRepositoryAdapterTests: XCTestCase {
    private func makeStore() throws -> (LocalFamilyStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenShoppingAdapterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json")), directory)
    }

    func testSuccessfulMutationReturnsLocalOnlyReceiptAndUpdatedSnapshot() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let repository = LocalShoppingRepositoryAdapter(store: store)

        let result = await repository.addItem(title: "Mjölk", category: .other)

        guard case let .success(receipt) = result else {
            return XCTFail("Expected a successful local mutation receipt")
        }
        XCTAssertEqual(receipt.localRevision, 1)
        XCTAssertEqual(receipt.syncDisposition, .localOnly)
        let snapshot = await repository.snapshot()
        XCTAssertEqual(snapshot.items.map(\.title), ["Mjölk"])
    }

    func testFailedPersistenceReturnsFailureAndKeepsRolledBackSnapshot() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addShoppingItem("Befintlig")
        let repository = LocalShoppingRepositoryAdapter(store: store)

        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        try FileManager.default.removeItem(at: snapshotURL)
        try Data("blocking file".utf8).write(to: snapshotURL)

        let result = await repository.addItem(title: "Ny vara", category: .other)

        guard case .failure(.persistence(_)) = result else {
            return XCTFail("Expected a typed persistence failure")
        }
        let snapshot = await repository.snapshot()
        XCTAssertEqual(snapshot.items.map(\.title), ["Befintlig"])
    }
}
