import Foundation

/// Narrow asynchronous boundary for the shopping feature.
/// The adapter is local-only; it deliberately does not claim remote synchronization.
@MainActor
protocol ShoppingRepository: AnyObject {
    func snapshot() async -> ShoppingListSnapshot
    func addItem(title: String, category: ShoppingCategory) async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    func setChecked(_ id: UUID, checked: Bool) async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    func deleteItem(_ id: UUID) async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    func setFavorite(_ title: String, isFavorite: Bool) async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    func clearCompleted() async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    func clearAll() async -> Result<RepositoryMutationReceipt, RepositoryFailure>
}

struct ShoppingListSnapshot {
    let items: [ShoppingItem]
    let favoriteTitles: [String]
}

@MainActor
final class LocalShoppingRepositoryAdapter: ShoppingRepository {
    private let store: any FamilyRepository
    private var localRevision: Int64 = 0

    init(store: any FamilyRepository) {
        self.store = store
    }

    func snapshot() async -> ShoppingListSnapshot {
        ShoppingListSnapshot(
            items: store.shoppingItems,
            favoriteTitles: store.favoriteShoppingItemTitles
        )
    }

    func addItem(title: String, category: ShoppingCategory) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        store.addShoppingItem(title, category: category)
        return finishMutation()
    }

    func setChecked(_ id: UUID, checked: Bool) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        store.setShoppingItem(id, checked: checked)
        return finishMutation()
    }

    func deleteItem(_ id: UUID) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        store.deleteShoppingItem(id)
        return finishMutation()
    }

    func setFavorite(_ title: String, isFavorite: Bool) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        store.setShoppingItemFavorite(title, isFavorite: isFavorite)
        return finishMutation()
    }

    func clearCompleted() async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        store.clearCompletedShoppingItems()
        return finishMutation()
    }

    func clearAll() async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        store.clearAllShoppingItems()
        return finishMutation()
    }

    private func finishMutation() -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        guard store.persistenceError == nil else {
            return .failure(.persistence(store.persistenceError ?? "Local persistence failed."))
        }
        localRevision += 1
        return .success(RepositoryMutationReceipt(
            localRevision: localRevision,
            syncDisposition: .localOnly
        ))
    }
}
