import XCTest
@testable import Familjen

@MainActor
final class LocalFamilyStoreMutationJournalTests: XCTestCase {
    private func makeStore() -> (LocalFamilyStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenMutationJournal-\(UUID().uuidString)", isDirectory: true)
        return (LocalFamilyStore(fileURL: directory.appendingPathComponent("family.json")), directory)
    }

    func testAddingMemberAtomicallyCreatesJournalEntry() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let familyID = try XCTUnwrap(store.family?.id)

        store.addMember(name: "Medlem")

        let member = try XCTUnwrap(store.members.first(where: { $0.displayName == "Medlem" }))
        let entry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordName == "FamilyMember-\(member.id.uuidString.lowercased())" }))
        XCTAssertEqual(entry.familyScope, familyID.uuidString.lowercased())
        XCTAssertEqual(entry.operation, .upsert)
    }

    func testShoppingChangesCoalesceAndDeletionBecomesTombstone() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")

        store.addShoppingItem("Mjölk")
        let item = try XCTUnwrap(store.shoppingItems.first)
        store.setShoppingItem(item.id, checked: true)

        XCTAssertEqual(store.syncJournal.pendingCount, 1)
        XCTAssertEqual(store.syncJournal.entries.first?.operation, .upsert)

        store.deleteShoppingItem(item.id)

        XCTAssertEqual(store.syncJournal.pendingCount, 1)
        XCTAssertEqual(store.syncJournal.entries.first?.operation, .delete)
        XCTAssertNil(store.syncJournal.entries.first?.payload)
    }

    func testSendingMessageCreatesFamilyScopedEntry() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let familyID = try XCTUnwrap(store.family?.id)

        store.sendMessage("Hej!", conversationID: "family", kind: .family)

        let message = try XCTUnwrap(store.messages.first)
        let entry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordName == "FamilyMessage-\(message.id.uuidString.lowercased())" }))
        XCTAssertEqual(entry.familyScope, familyID.uuidString.lowercased())
    }

    func testJournalAndDomainMutationSurviveReopenTogether() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addShoppingItem("Bröd")
        let originalEntry = try XCTUnwrap(store.syncJournal.entries.first)

        let reopened = LocalFamilyStore(fileURL: directory.appendingPathComponent("family.json"))

        XCTAssertEqual(reopened.shoppingItems.map(\.title), ["Bröd"])
        XCTAssertEqual(reopened.syncJournal.entries, [originalEntry])
    }
    func testFailedAtomicEnqueueRollsBackDomainAndJournalTogether() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let fileURL = directory.appendingPathComponent("family.json")
        let originalMemberIDs = store.members.map(\\.id)

        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.addMember(name: "Ska rullas tillbaka")

        XCTAssertEqual(store.members.map(\\.id), originalMemberIDs)
        XCTAssertEqual(store.syncJournal.pendingCount, 0)
    }

}
