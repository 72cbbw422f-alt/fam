import Combine
import Foundation

@MainActor
final class ShoppingListViewModel: ObservableObject {
    @Published private(set) var items: [ShoppingItem] = []
    @Published private(set) var listTitle = "Inköpslista"
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published var newItemTitle = ""
    @Published var selectedCategory: ShoppingCategory = .other
    @Published var errorMessage: String?

    private let repository: any ShoppingRepository
    private var favoriteTitles: [String] = []
    private var snapshotGeneration: UInt64 = 0
    private var loadGeneration: UInt64 = 0
    private var mutationTail: Task<Bool, Never>?
    private var pendingMutationCount = 0

    init(
        store: (any FamilyRepository)? = nil,
        repository: (any ShoppingRepository)? = nil
    ) {
        let resolvedStore = store ?? FamilyRepositoryFactory.makeDefault()
        self.repository = repository ?? LocalShoppingRepositoryAdapter(store: resolvedStore)
    }

    func load() async {
        loadGeneration &+= 1
        let request = loadGeneration
        isLoading = true
        defer {
            if request == loadGeneration {
                isLoading = false
            }
        }
        await refreshSnapshot()
    }

    var activeItems: [ShoppingItem] { items.filter { !$0.isChecked } }
    var completedItems: [ShoppingItem] { items.filter(\\.isChecked) }
    var suggestions: [ShoppingItemSuggestion] {
        ShoppingItemSuggestion.matching(newItemTitle, excluding: items.map(\\.title))
    }
    var favoriteSuggestions: [ShoppingItemSuggestion] {
        ShoppingItemSuggestion.catalog.filter { suggestion in
            favoriteTitles.contains { $0.caseInsensitiveCompare(suggestion.title) == .orderedSame }
        }
    }

    /// Remote observation is intentionally not implemented by the local adapter.
    func startRealtimeIfNeeded() async {}
    func stopRealtime() async {}

    func addItem() async {
        let submittedText = newItemTitle
        let title = submittedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 160 else { return }
        let category = selectedCategory
        let succeeded = await performMutation { [repository] in
            await repository.addItem(title: title, category: category)
        }
        if succeeded && newItemTitle == submittedText { newItemTitle = "" }
    }

    func addSuggestion(_ suggestion: ShoppingItemSuggestion) async {
        let submittedText = newItemTitle
        let succeeded = await performMutation { [repository] in
            await repository.addItem(title: suggestion.title, category: suggestion.category)
        }
        if succeeded {
            selectedCategory = suggestion.category
            if newItemTitle == submittedText { newItemTitle = "" }
        }
    }

    func setFavorite(_ suggestion: ShoppingItemSuggestion, isFavorite: Bool) async {
        _ = await performMutation { [repository] in
            await repository.setFavorite(suggestion.title, isFavorite: isFavorite)
        }
    }

    @discardableResult
    func setChecked(_ item: ShoppingItem, checked: Bool) async -> Bool {
        await performMutation { [repository] in
            await repository.setChecked(item.id, checked: checked)
        }
    }

    @discardableResult
    func delete(_ item: ShoppingItem) async -> Bool {
        await performMutation { [repository] in
            await repository.deleteItem(item.id)
        }
    }

    @discardableResult
    func clearCompleted() async -> Bool {
        await performMutation { [repository] in
            await repository.clearCompleted()
        }
    }

    @discardableResult
    func clearAll() async -> Bool {
        await performMutation { [repository] in
            await repository.clearAll()
        }
    }

    private func performMutation(
        _ operation: @escaping @MainActor () async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    ) async -> Bool {
        // Queue mutations instead of dropping a second user action while the first
        // repository operation is suspended.
        let previous = mutationTail
        pendingMutationCount += 1
        isSaving = true

        let task = Task { @MainActor [weak self] in
            if let previous {
                _ = await previous.value
            }
            guard let self else { return false }
            let succeeded = await self.executeMutation(operation)
            self.pendingMutationCount -= 1
            self.isSaving = self.pendingMutationCount > 0
            return succeeded
        }
        mutationTail = task
        return await task.value
    }

    private func executeMutation(
        _ operation: @MainActor () async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    ) async -> Bool {
        switch await operation() {
        case .success:
            errorMessage = nil
            await refreshSnapshot()
            return true
        case let .failure(failure):
            errorMessage = message(for: failure)
            // The repository snapshot is authoritative after a failed/rolled-back write.
            await refreshSnapshot()
            return false
        }
    }

    /// Only the newest-started read may update the published UI snapshot.
    /// This prevents a slow refresh from overwriting data loaded after a mutation.
    private func refreshSnapshot() async {
        snapshotGeneration &+= 1
        let request = snapshotGeneration
        let snapshot = await repository.snapshot()
        guard request == snapshotGeneration else { return }
        apply(snapshot)
    }

    private func apply(_ snapshot: ShoppingListSnapshot) {
        items = snapshot.items.sorted {
            if $0.isChecked != $1.isChecked { return !$0.isChecked }
            return $0.createdAt < $1.createdAt
        }
        favoriteTitles = snapshot.favoriteTitles
    }

    private func message(for failure: RepositoryFailure) -> String {
        switch failure {
        case let .persistence(message), let .validation(message), let .unknown(message):
            return message
        case .notConfigured:
            return "Inköpslistan är inte konfigurerad."
        case .permissionDenied:
            return "Du saknar behörighet att ändra inköpslistan."
        case .unavailable:
            return "Inköpslistan är tillfälligt otillgänglig."
        case .conflict:
            return "Inköpslistan har ändrats samtidigt. Läs in listan igen och försök på nytt."
        }
    }
}
