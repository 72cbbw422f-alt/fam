import Combine
import XCTest
@testable import Familjen

@MainActor
final class FamilyMessagingViewModelTests: XCTestCase {
    private final class FakeMessagingRepository: FamilyMessagingRepository {
        var current: FamilyMessagingSnapshot
        private let changes = PassthroughSubject<Void, Never>()
        var changePublisher: AnyPublisher<Void, Never> { changes.eraseToAnyPublisher() }
        var nextFailure: RepositoryFailure?
        var sendCount = 0
        var readCount = 0
        var delayNextSend = false
        var delayedSend: CheckedContinuation<Void, Never>?
        var onDelayedSend: (() -> Void)?

        init(snapshot: FamilyMessagingSnapshot) { current = snapshot }
        func snapshot() async -> FamilyMessagingSnapshot { current }

        func sendMessage(_ text: String, conversationID: String, kind: FamilyConversationKind) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            if delayNextSend {
                delayNextSend = false
                await withCheckedContinuation { continuation in
                    delayedSend = continuation
                    onDelayedSend?()
                }
            }
            if let nextFailure {
                self.nextFailure = nil
                return .failure(nextFailure)
            }
            sendCount += 1
            let sender = current.members.first?.id ?? UUID()
            current = FamilyMessagingSnapshot(
                family: current.family, members: current.members,
                messages: current.messages + [FamilyMessage(
                    id: UUID(), conversationID: conversationID, kind: kind,
                    senderID: sender, text: text, sentAt: Date(timeIntervalSince1970: Double(sendCount)),
                    readAt: nil
                )]
            )
            changes.send()
            return success(sendCount)
        }

        func markConversationRead(_ conversationID: String) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            readCount += 1
            current = FamilyMessagingSnapshot(
                family: current.family, members: current.members,
                messages: current.messages.map { message in
                    guard message.conversationID == conversationID && message.readAt == nil else { return message }
                    var updated = message
                    updated.readAt = .now
                    return updated
                }
            )
            changes.send()
            return success(readCount)
        }

        func simulateIncoming(_ message: FamilyMessage) {
            current = FamilyMessagingSnapshot(
                family: current.family, members: current.members,
                messages: current.messages + [message]
            )
            changes.send()
        }

        func resumeSend() {
            delayedSend?.resume()
            delayedSend = nil
        }

        private func success(_ revision: Int) -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            .success(RepositoryMutationReceipt(localRevision: Int64(revision), syncDisposition: .localOnly))
        }
    }

    private func makeSnapshot(messages: [FamilyMessage] = []) -> FamilyMessagingSnapshot {
        FamilyMessagingSnapshot(family: nil, members: [], messages: messages)
    }

    func testSendTrimsTextAndRefreshesConversationSnapshot() async {
        let repository = FakeMessagingRepository(snapshot: makeSnapshot())
        let model = FamilyMessagingViewModel(repository: repository)

        let sent = await model.send("  Hej familjen  ", conversationID: "family", kind: .family)

        XCTAssertTrue(sent)
        XCTAssertEqual(model.messages(in: "family").map(\\.text), ["Hej familjen"])
        XCTAssertNil(model.errorMessage)
    }

    func testInvalidMessageIsRejectedBeforeRepositoryCall() async {
        let repository = FakeMessagingRepository(snapshot: makeSnapshot())
        let model = FamilyMessagingViewModel(repository: repository)

        let sent = await model.send("   ", conversationID: "family", kind: .family)

        XCTAssertFalse(sent)
        XCTAssertEqual(repository.sendCount, 0)
        XCTAssertEqual(model.errorMessage, "Skriv ett meddelande på 1–4000 tecken.")
    }

    func testTypedSendFailureIsShownAndDoesNotCreateMessage() async {
        let repository = FakeMessagingRepository(snapshot: makeSnapshot())
        repository.nextFailure = .unavailable
        let model = FamilyMessagingViewModel(repository: repository)

        let sent = await model.send("Hej", conversationID: "family", kind: .family)

        XCTAssertFalse(sent)
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertEqual(model.errorMessage, "Meddelandena är tillfälligt otillgängliga.")
    }

    func testUnreadCountIsScopedToConversationAndCurrentMember() async {
        let currentID = UUID()
        let otherID = UUID()
        let messages = [
            FamilyMessage(id: UUID(), conversationID: "family", kind: .family, senderID: otherID,
                          text: "Hej", sentAt: .now, readAt: nil),
            FamilyMessage(id: UUID(), conversationID: "family", kind: .family, senderID: currentID,
                          text: "Svar", sentAt: .now, readAt: nil),
            FamilyMessage(id: UUID(), conversationID: "direct", kind: .direct, senderID: otherID,
                          text: "Privat", sentAt: .now, readAt: nil)
        ]
        let model = FamilyMessagingViewModel(repository: FakeMessagingRepository(snapshot: makeSnapshot(messages: messages)))
        await model.load()

        XCTAssertEqual(model.unreadCount(in: "family", currentMemberID: currentID), 1)
        XCTAssertEqual(model.unreadCount(in: "direct", currentMemberID: currentID), 1)
        XCTAssertEqual(model.messages(in: "family").count, 2)
    }

    func testRepositoryChangeRefreshesVisibleMessages() async throws {
        let repository = FakeMessagingRepository(snapshot: makeSnapshot())
        let model = FamilyMessagingViewModel(repository: repository)
        await model.load()
        let incoming = FamilyMessage(
            id: UUID(), conversationID: "family", kind: .family,
            senderID: UUID(), text: "Nytt från annan källa", sentAt: .now, readAt: nil
        )

        repository.simulateIncoming(incoming)
        try await Task.sleep(for: .milliseconds(30))

        XCTAssertEqual(model.messages(in: "family").map(\\.text), ["Nytt från annan källa"])
    }

    func testConcurrentSendsAreQueued() async {
        let repository = FakeMessagingRepository(snapshot: makeSnapshot())
        let model = FamilyMessagingViewModel(repository: repository)
        let started = expectation(description: "First send started")
        repository.delayNextSend = true
        repository.onDelayedSend = { started.fulfill() }

        let first = Task { await model.send("Ett", conversationID: "family", kind: .family) }
        await fulfillment(of: [started], timeout: 1)
        let second = Task { await model.send("Två", conversationID: "family", kind: .family) }

        XCTAssertTrue(model.isSaving)
        repository.resumeSend()
        let firstResult = await first.value
        let secondResult = await second.value
        XCTAssertTrue(firstResult)
        XCTAssertTrue(secondResult)
        XCTAssertEqual(repository.sendCount, 2)
        XCTAssertEqual(model.messages(in: "family").map(\\.text), ["Ett", "Två"])
        XCTAssertFalse(model.isSaving)
    }
}
