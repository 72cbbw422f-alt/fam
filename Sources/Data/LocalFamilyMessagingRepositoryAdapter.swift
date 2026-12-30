import Combine
import Foundation

/// Async boundary for family and direct conversations. The local adapter is
/// intentionally local-only; a future shared repository must enforce identity
/// and conversation membership on the server, not trust conversationID from UI.
@MainActor
protocol FamilyMessagingRepository: AnyObject {
    var changePublisher: AnyPublisher<Void, Never> { get }
    func snapshot() async -> FamilyMessagingSnapshot
    func sendMessage(_ text: String, conversationID: String, kind: FamilyConversationKind) async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    func markConversationRead(_ conversationID: String) async -> Result<RepositoryMutationReceipt, RepositoryFailure>
}

struct FamilyMessagingSnapshot {
    let family: Family?
    let members: [FamilyMember]
    let messages: [FamilyMessage]
}

@MainActor
final class LocalFamilyMessagingRepositoryAdapter: FamilyMessagingRepository {
    private let store: any FamilyRepository
    private var localRevision: Int64 = 0

    var changePublisher: AnyPublisher<Void, Never> { store.changePublisher }

    init(store: any FamilyRepository) {
        self.store = store
    }

    func snapshot() async -> FamilyMessagingSnapshot {
        FamilyMessagingSnapshot(family: store.family, members: store.members, messages: store.messages)
    }

    func sendMessage(_ text: String, conversationID: String, kind: FamilyConversationKind) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        store.sendMessage(text, conversationID: conversationID, kind: kind)
        return finishMutation()
    }

    func markConversationRead(_ conversationID: String) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        store.markConversationRead(conversationID)
        return finishMutation()
    }

    private func finishMutation() -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        guard store.persistenceError == nil else {
            return .failure(.persistence(store.persistenceError ?? "Local message persistence failed."))
        }
        localRevision += 1
        return .success(RepositoryMutationReceipt(localRevision: localRevision, syncDisposition: .localOnly))
    }
}
