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
        switch store.sendMessage(text, conversationID: conversationID, kind: kind) {
        case .success:
            return .success(nextReceipt())
        case .failure(let failure):
            return .failure(failure)
        }
    }

    func markConversationRead(_ conversationID: String) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        switch store.markConversationRead(conversationID) {
        case .success(let changed):
            return .success(changed ? nextReceipt() : currentReceipt())
        case .failure(let failure):
            return .failure(failure)
        }
    }

    private func nextReceipt() -> RepositoryMutationReceipt {
        localRevision += 1
        return currentReceipt()
    }

    private func currentReceipt() -> RepositoryMutationReceipt {
        RepositoryMutationReceipt(localRevision: localRevision, syncDisposition: .localOnly)
    }
}
