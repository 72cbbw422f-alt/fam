import XCTest
@testable import Familjen

@MainActor
final class ShoppingListViewModelRepositoryTests: XCTestCase {
    private final class FakeShoppingRepository: ShoppingRepository {
        var items: [ShoppingItem] = []
        var favoriteTitles: [String] = []
        var nextFailure: RepositoryFailure?
        var mutationCount = 0
        var delayNextSnapshot = false
        var delayedSnapshotContinuation: CheckedContinuation<ShoppingListSnapshot, Never>?
        var onDelayedSnapshotStarted: (() -> Void)?
        var delayNextAdd = false
        var delayedAddContinuation: CheckedContinuation<Void, Never>?
        var onDelayedAddStarted: (() -> Void)?

        func snapshot() async -> ShoppingListSnapshot {
            let captured = ShoppingListSnapshot(items: items, favoriteTitles: favoriteTitles)
            guard delayNextSnapshot else { return captured }
            delayNextSnapshot = false
            return await withCheckedContinuation { continuation in
                delayedSnapshotContinuation = continuation
                onDelayedSnapshotStarted?()
            }
        }

        func resumeDelayedSnapshot() {
            delayedSnapshotContinuation?.resume(returning: ShoppingListSnapshot(
                items: [],
                favoriteTitles: []
            ))
            delayedSnapshotContinuation = nil
        }

        func resumeDelayedAdd() {
            delayedAddContinuation?.resume()
            delayedAddContinuation = nil
        }

        func addItem(title: String, category: ShoppingCategory) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            if delayNextAdd {
                delayNextAdd = false
                await withCheckedContinuation { continuation in
                    delayedAddContinuation = continuation
                    onDelayedAddStarted?()
                }
            }
            if let failure = nextFailure {
                nextFailure = nil
                return .failure(failure)
            }
            mutationCount += 1
            items.append(ShoppingItem(
                id: UUID(),
                listID: UUID(),
                title: title,
                isChecked: false,
                createdAt: Date(),
                category: category
            ))
            return success()
        }

        func setChecked(_ id: UUID, checked: Bool) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            if let failure = nextFailure {
                nextFailure = nil
                return .failure(failure)
            }
            guard let index = items.firstIndex(where: { $0.id == id }) else {
                return .failure(.validation("Missing item"))
            }
            items[index].isChecked = checked
            mutationCount += 1
            return success()
        }

        func deleteItem(_ id: UUID) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            items.removeAll { $0.id == id }
            mutationCount += 1
            return success()
        }

        func setFavorite(_ title: String, isFavorite: Bool) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            favoriteTitles.removeAll { $0.caseInsensitiveCompare(title) == .orderedSame }
            if isFavorite { favoriteTitles.append(title) }
            mutationCount += 1
            return success()
        }

        func clearCompleted() async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            items.removeAll(where: \\.isChecked)
            mutationCount += 1
            return success()
        }

        func clearAll() async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            items.removeAll()
            mutationCount += 1
            return success()
        }

        private func success() -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            .success(RepositoryMutationReceipt(localRevision: Int64(mutationCount), syncDisposition: .localOnly))
        }
    }

    func testAddItemUsesRepositoryAndClearsInputAfterSuccess() async {
        let repository = FakeShoppingRepository()
        let model = ShoppingListViewModel(repository: repository)
        model.newItemTitle = "  Mjölk  "
        model.selectedCategory = .dairy

        await model.addItem()

        XCTAssertEqual(repository.mutationCount, 1)
        XCTAssertEqual(model.items.map(\\.title), ["Mjölk"])
        XCTAssertEqual(model.items.first?.category, .dairy)
        XCTAssertEqual(model.newItemTitle, "")
        XCTAssertNil(model.errorMessage)
    }

    func testFailedAddKeepsInputAndDisplaysTypedFailure() async {
        let repository = FakeShoppingRepository()
        repository.nextFailure = .persistence("Diskfel")
        let model = ShoppingListViewModel(repository: repository)
        model.newItemTitle = "Mjölk"

        await model.addItem()

        XCTAssertTrue(model.items.isEmpty)
        XCTAssertEqual(model.newItemTitle, "Mjölk")
        XCTAssertEqual(model.errorMessage, "Diskfel")
        XCTAssertEqual(repository.mutationCount, 0)
    }

    func testLoadAndFavoriteSuggestionsUseRepositorySnapshot() async {
        let repository = FakeShoppingRepository()
        repository.favoriteTitles = ["Mjölk"]
        let model = ShoppingListViewModel(repository: repository)

        await model.load()

        XCTAssertTrue(model.favoriteSuggestions.contains { $0.title == "Mjölk" })
    }

    func testOlderLoadCannotOverwriteNewerSnapshot() async {
        let repository = FakeShoppingRepository()
        let model = ShoppingListViewModel(repository: repository)
        let started = expectation(description: "First snapshot started")
        repository.delayNextSnapshot = true
        repository.onDelayedSnapshotStarted = { started.fulfill() }

        let olderLoad = Task { await model.load() }
        await fulfillment(of: [started], timeout: 1)

        repository.items = [ShoppingItem(
            id: UUID(),
            listID: UUID(),
            title: "Nyare data",
            isChecked: false,
            createdAt: Date(),
            category: .other
        )]
        await model.load()
        repository.resumeDelayedSnapshot()
        await olderLoad.value

        XCTAssertEqual(model.items.map(\\.title), ["Nyare data"])
        XCTAssertFalse(model.isLoading)
    }

    func testConcurrentAddsAreQueuedInsteadOfDropped() async {
        let repository = FakeShoppingRepository()
        let model = ShoppingListViewModel(repository: repository)
        let firstAddStarted = expectation(description: "First add started")
        repository.delayNextAdd = true
        repository.onDelayedAddStarted = { firstAddStarted.fulfill() }

        model.newItemTitle = "Mjölk"
        let firstAdd = Task { await model.addItem() }
        await fulfillment(of: [firstAddStarted], timeout: 1)

        model.newItemTitle = "Bröd"
        let secondAdd = Task { await model.addItem() }
        model.newItemTitle = "Ägg"
        XCTAssertTrue(model.isSaving)
        XCTAssertEqual(repository.mutationCount, 0)

        repository.resumeDelayedAdd()
        await firstAdd.value
        await secondAdd.value

        XCTAssertEqual(repository.mutationCount, 2)
        XCTAssertEqual(Set(model.items.map(\\.title)), Set(["Mjölk", "Bröd"]))
        XCTAssertEqual(model.newItemTitle, "Ägg")
        XCTAssertFalse(model.isSaving)
    }

    func testAddSuggestionKeepsInputWhenRepositoryFails() async {
        let repository = FakeShoppingRepository()
        repository.nextFailure = .unavailable
        let model = ShoppingListViewModel(repository: repository)
        model.newItemTitle = "mjölk"
        let suggestion = ShoppingItemSuggestion(title: "Mjölk", category: .dairy)

        await model.addSuggestion(suggestion)

        XCTAssertEqual(model.newItemTitle, "mjölk")
        XCTAssertEqual(model.errorMessage, "Inköpslistan är tillfälligt otillgänglig.")
        XCTAssertTrue(model.items.isEmpty)
    }
    func testSetCheckedReturnsFalseAndKeepsSnapshotWhenRepositoryFails() async {
        let repository = FakeShoppingRepository()
        let item = ShoppingItem(
            id: UUID(), listID: UUID(), title: "Mjölk",
            isChecked: false, createdAt: Date(), category: .dairy
        )
        repository.items = [item]
        repository.nextFailure = .persistence("Diskfel")
        let model = ShoppingListViewModel(repository: repository)
        await model.load()

        let succeeded = await model.setChecked(item, checked: true)

        XCTAssertFalse(succeeded)
        XCTAssertEqual(model.items.first?.isChecked, false)
        XCTAssertEqual(model.errorMessage, "Diskfel")
    }

    func testSetCheckedReturnsTrueAfterSuccessfulRepositoryMutation() async {
        let repository = FakeShoppingRepository()
        let item = ShoppingItem(
            id: UUID(), listID: UUID(), title: "Mjölk",
            isChecked: false, createdAt: Date(), category: .dairy
        )
        repository.items = [item]
        let model = ShoppingListViewModel(repository: repository)
        await model.load()

        let succeeded = await model.setChecked(item, checked: true)

        XCTAssertTrue(succeeded)
        XCTAssertEqual(model.items.first?.isChecked, true)
        XCTAssertNil(model.errorMessage)
    }

}
