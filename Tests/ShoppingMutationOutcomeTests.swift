import XCTest
@testable import Familjen

@MainActor
final class ShoppingMutationOutcomeTests: XCTestCase {
    private func makeStore() throws -> (LocalFamilyStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenShoppingOutcomeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json")), directory)
    }

    func testFamilyStoreSurfacesShoppingValidationFailure() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        let facade = FamilyStore(repository: store)

        let result = facade.addShoppingItem("   ", category: .other)

        guard case .failure(.validation) = result else {
            return XCTFail("The facade must preserve the shopping validation failure.")
        }
        XCTAssertEqual(facade.lastMutationError, "Ange en vara på 1–160 tecken.")
        XCTAssertTrue(facade.shoppingItems.isEmpty)
    }

    func testFamilyStoreSurfacesShoppingPersistenceFailureAndRefreshesRolledBackState() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        let facade = FamilyStore(repository: store)
        let fileURL = directory.appendingPathComponent("snapshot.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: false)

        let result = facade.addShoppingItem("Mjölk", category: .other)

        guard case .failure(.persistence) = result else {
            return XCTFail("A failed disk write must reach the facade as a persistence failure.")
        }
        XCTAssertNotNil(facade.lastMutationError)
        XCTAssertTrue(facade.shoppingItems.isEmpty)
        XCTAssertTrue(store.shoppingItems.isEmpty)
    }

    func testSuccessfulShoppingMutationClearsPreviousMutationError() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        let facade = FamilyStore(repository: store)

        _ = facade.addShoppingItem("   ", category: .other)
        XCTAssertNotNil(facade.lastMutationError)

        let result = facade.addShoppingItem("Mjölk", category: .other)

        guard case .success(true) = result else {
            return XCTFail("A valid shopping item should be saved.")
        }
        XCTAssertNil(facade.lastMutationError)
        XCTAssertEqual(facade.shoppingItems.map(\\.title), ["Mjölk"])
    }

    func testMissingShoppingItemDeleteIsSuccessfulNoOpAndClearsPreviousError() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        let facade = FamilyStore(repository: store)
        _ = facade.addShoppingItem(" ", category: .other)

        let result = facade.deleteShoppingItem(UUID())

        guard case .success(false) = result else {
            return XCTFail("Deleting a missing item should be a successful no-op.")
        }
        XCTAssertNil(facade.lastMutationError)
        XCTAssertTrue(facade.shoppingItems.isEmpty)
    }
}
