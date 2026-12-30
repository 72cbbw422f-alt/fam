import XCTest
@testable import Familjen

@MainActor
final class LocalShoppingRepositoryAdapterOperationTests: XCTestCase {
    func testInvalidAddDoesNotInheritEarlierPersistenceError() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeFile = directory.appendingPathComponent("family.json")
        let store = LocalFamilyStore(fileURL: storeFile)
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        try FileManager.default.removeItem(at: storeFile)
        try FileManager.default.createDirectory(at: storeFile, withIntermediateDirectories: false)
        let adapter = LocalShoppingRepositoryAdapter(store: store)

        let failedWrite = await adapter.addItem(title: "Mjölk", category: .dairy)
        guard case .failure(.persistence) = failedWrite else {
            return XCTFail("The first add should report a persistence failure.")
        }
        let invalidAdd = await adapter.addItem(title: "   ", category: .dairy)
        guard case .failure(.validation) = invalidAdd else {
            return XCTFail("The validation failure must belong to this add operation.")
        }
        XCTAssertTrue(store.shoppingItems.isEmpty)
        try? FileManager.default.removeItem(at: directory)
    }

    func testFailedCheckRollsBackShoppingItemState() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeFile = directory.appendingPathComponent("family.json")
        let store = LocalFamilyStore(fileURL: storeFile)
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        _ = store.addShoppingItem("Mjölk", category: .dairy)
        let item = try XCTUnwrap(store.shoppingItems.first)
        try FileManager.default.removeItem(at: storeFile)
        try FileManager.default.createDirectory(at: storeFile, withIntermediateDirectories: false)
        let adapter = LocalShoppingRepositoryAdapter(store: store)

        let result = await adapter.setChecked(item.id, checked: true)

        guard case .failure(.persistence) = result else {
            return XCTFail("The failed check must return a persistence failure.")
        }
        XCTAssertFalse(store.shoppingItems.first?.isChecked ?? true)
        try? FileManager.default.removeItem(at: directory)
    }

    func testNoOpCheckDoesNotAdvanceLocalRevision() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = LocalFamilyStore(fileURL: directory.appendingPathComponent("family.json"))
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        _ = store.addShoppingItem("Mjölk", category: .dairy)
        let item = try XCTUnwrap(store.shoppingItems.first)
        let adapter = LocalShoppingRepositoryAdapter(store: store)

        let result = await adapter.setChecked(item.id, checked: false)

        guard case .success(let receipt) = result else {
            return XCTFail("A no-op check should be successful.")
        }
        XCTAssertEqual(receipt.localRevision, 0)
        try? FileManager.default.removeItem(at: directory)
    }

    func testFailedDeleteRollsBackShoppingItem() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeFile = directory.appendingPathComponent("family.json")
        let store = LocalFamilyStore(fileURL: storeFile)
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        _ = store.addShoppingItem("Mjölk", category: .dairy)
        let item = try XCTUnwrap(store.shoppingItems.first)
        try FileManager.default.removeItem(at: storeFile)
        try FileManager.default.createDirectory(at: storeFile, withIntermediateDirectories: false)
        let adapter = LocalShoppingRepositoryAdapter(store: store)

        let result = await adapter.deleteItem(item.id)

        guard case .failure(.persistence) = result else {
            return XCTFail("The failed delete must return a persistence failure.")
        }
        XCTAssertEqual(store.shoppingItems.map(\\.id), [item.id])
        try? FileManager.default.removeItem(at: directory)
    }

    func testFailedClearCompletedRollsBackAllShoppingItems() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeFile = directory.appendingPathComponent("family.json")
        let store = LocalFamilyStore(fileURL: storeFile)
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        _ = store.addShoppingItem("Mjölk", category: .dairy)
        _ = store.addShoppingItem("Bröd", category: .bakery)
        let first = try XCTUnwrap(store.shoppingItems.first)
        _ = store.setShoppingItem(first.id, checked: true)
        let originalIDs = Set(store.shoppingItems.map(\\.id))
        try FileManager.default.removeItem(at: storeFile)
        try FileManager.default.createDirectory(at: storeFile, withIntermediateDirectories: false)
        let adapter = LocalShoppingRepositoryAdapter(store: store)

        let result = await adapter.clearCompleted()

        guard case .failure(.persistence) = result else {
            return XCTFail("The failed clear must return a persistence failure.")
        }
        XCTAssertEqual(Set(store.shoppingItems.map(\\.id)), originalIDs)
        XCTAssertTrue(store.shoppingItems.first(where: { $0.id == first.id })?.isChecked == true)
        try? FileManager.default.removeItem(at: directory)
    }

}
