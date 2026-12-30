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
        finishMutation(store.addShoppingItem(title, category: category))
    }

    func setChecked(_ id: UUID, checked: Bool) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        finishMutation(store.setShoppingItem(id, checked: checked))
    }

    func deleteItem(_ id: UUID) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        finishMutation(store.deleteShoppingItem(id))
    }

    func setFavorite(_ title: String, isFavorite: Bool) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        finishMutation(store.setShoppingItemFavorite(title, isFavorite: isFavorite))
    }

    func clearCompleted() async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        finishMutation(store.clearCompletedShoppingItems())
    }

    func clearAll() async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        finishMutation(store.clearAllShoppingItems())
    }

    private func finishMutation(
        _ operation: Result<Bool, RepositoryFailure>
    ) -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        switch operation {
        case .success(let changed):
            if changed { localRevision += 1 }
            return .success(RepositoryMutationReceipt(
                localRevision: localRevision,
                syncDisposition: .localOnly
            ))
        case .failure(let failure):
            return .failure(failure)
        }
    }
}
