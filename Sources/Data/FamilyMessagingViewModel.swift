import Combine
import Foundation

@MainActor
final class FamilyMessagingViewModel: ObservableObject {
    @Published private(set) var family: Family?
    @Published private(set) var members: [FamilyMember] = []
    @Published private(set) var messages: [FamilyMessage] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published var errorMessage: String?

    private let repository: any FamilyMessagingRepository
    private var changeCancellable: AnyCancellable?
    private var loadGeneration: UInt64 = 0
    private var snapshotGeneration: UInt64 = 0
    private var mutationTail: Task<Bool, Never>?
    private var pendingMutationCount = 0

    init(repository: any FamilyMessagingRepository) {
        self.repository = repository
        changeCancellable = repository.changePublisher
            .sink { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.refreshSnapshot()
                }
            }
    }

    func load() async {
        loadGeneration &+= 1
        let request = loadGeneration
        isLoading = true
        snapshotGeneration &+= 1
        let snapshotRequest = snapshotGeneration
        let snapshot = await repository.snapshot()
        guard request == loadGeneration else { return }
        if snapshotRequest == snapshotGeneration { apply(snapshot) }
        isLoading = false
    }

    func messages(in conversationID: String) -> [FamilyMessage] {
        messages.filter { $0.conversationID == conversationID }.sorted { $0.sentAt < $1.sentAt }
    }

    func unreadCount(in conversationID: String, currentMemberID: UUID?) -> Int {
        messages.filter {
            $0.conversationID == conversationID && $0.readAt == nil &&
            (currentMemberID == nil || $0.senderID != currentMemberID)
        }.count
    }

    func send(_ text: String, conversationID: String, kind: FamilyConversationKind) async -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 4000 else {
            errorMessage = "Skriv ett meddelande på 1–4000 tecken."
            return false
        }
        return await performMutation { [repository] in
            await repository.sendMessage(clean, conversationID: conversationID, kind: kind)
        }
    }

    func markRead(_ conversationID: String) async {
        _ = await performMutation { [repository] in
            await repository.markConversationRead(conversationID)
        }
    }

    private func performMutation(
        _ operation: @escaping @MainActor () async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    ) async -> Bool {
        let previous = mutationTail
        pendingMutationCount += 1
        isSaving = true
        let task = Task { @MainActor [weak self] in
            if let previous { _ = await previous.value }
            guard let self else { return false }
            let result = await operation()
            let succeeded: Bool
            switch result {
            case .success:
                self.errorMessage = nil
                succeeded = true
            case .failure(let failure):
                self.errorMessage = Self.message(for: failure)
                succeeded = false
            }
            await self.refreshSnapshot()
            self.pendingMutationCount -= 1
            self.isSaving = self.pendingMutationCount > 0
            return succeeded
        }
        mutationTail = task
        return await task.value
    }

    private func refreshSnapshot() async {
        snapshotGeneration &+= 1
        let request = snapshotGeneration
        let snapshot = await repository.snapshot()
        guard request == snapshotGeneration else { return }
        apply(snapshot)
    }

    private func apply(_ snapshot: FamilyMessagingSnapshot) {
        family = snapshot.family
        members = snapshot.members
        messages = snapshot.messages
    }

    private static func message(for failure: RepositoryFailure) -> String {
        switch failure {
        case .persistence(let message), .validation(let message), .unknown(let message): message
        case .notConfigured: "Meddelandena är inte konfigurerade."
        case .permissionDenied: "Du saknar behörighet att skicka meddelanden."
        case .unavailable: "Meddelandena är tillfälligt otillgängliga."
        case .conflict: "Konversationen har ändrats på en annan enhet. Läs in igen."
        }
    }
}
