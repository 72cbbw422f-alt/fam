import XCTest
@testable import Familjen

@MainActor
final class LocalFamilyStoreMutationJournalTests: XCTestCase {
    private func makeStore() -> (LocalFamilyStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenMutationJournal-\(UUID().uuidString)", isDirectory: true)
        return (LocalFamilyStore(fileURL: directory.appendingPathComponent("family.json")), directory)
    }

    func testFamilyCreationAndRenameAreJournaledAsRootRecord() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let family = try XCTUnwrap(store.family)
        let recordName = "Family-\(family.id.uuidString.lowercased())"
        var entry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordName == recordName }))
        XCTAssertEqual(entry.recordType, CloudKitRecordIdentity.RecordType.family)
        XCTAssertEqual(entry.operation, .upsert)
        var payload = try XCTUnwrap(entry.payload)
        var mapped = try JSONDecoder().decode(Family.self, from: payload)
        XCTAssertEqual(mapped.name, "Familjen")
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        XCTAssertTrue(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.member
                && $0.recordName == "FamilyMember-\(owner.id.uuidString.lowercased())"
                && $0.operation == .upsert
        })

        store.renameFamily(name: "Vår familj")

        entry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordName == recordName }))
        payload = try XCTUnwrap(entry.payload)
        mapped = try JSONDecoder().decode(Family.self, from: payload)
        XCTAssertEqual(mapped.name, "Vår familj")
        XCTAssertEqual(store.syncJournal.entries.filter { $0.recordType == CloudKitRecordIdentity.RecordType.family }.count, 1)
    }

    func testJournalEnqueueRequiresAnActiveFamilyAndMatchingScope() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let entryWithoutFamily = FamilySyncJournalEntry(
            recordType: "FamilyMessage",
            recordName: "FamilyMessage-00000000-0000-0000-0000-000000000001",
            familyScope: "orphaned-family",
            operation: .upsert,
            payload: Data("{}".utf8)
        )
        XCTAssertThrowsError(try store.enqueueSyncMutation(entryWithoutFamily))
        XCTAssertTrue(store.syncJournal.entries.isEmpty)

        store.createFamily(name: "Ny familj", ownerName: "Ägare")
        let familyID = try XCTUnwrap(store.family?.id)
        let wrongScopeEntry = FamilySyncJournalEntry(
            recordType: "FamilyMessage",
            recordName: "FamilyMessage-00000000-0000-0000-0000-000000000002",
            familyScope: "another-family",
            operation: .upsert,
            payload: Data("{}".utf8)
        )
        XCTAssertThrowsError(try store.enqueueSyncMutation(wrongScopeEntry))
        XCTAssertTrue(store.syncJournal.entries.allSatisfy {
            $0.familyScope == CloudKitRecordIdentity.familyScope(familyID)
        })

        let reopened = LocalFamilyStore(fileURL: directory.appendingPathComponent("family.json"))
        XCTAssertEqual(reopened.family?.id, familyID)
        XCTAssertTrue(reopened.syncJournal.entries.allSatisfy {
            $0.familyScope == CloudKitRecordIdentity.familyScope(familyID)
        })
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

        XCTAssertEqual(store.syncJournal.pendingCount, 3)
        XCTAssertEqual(store.syncJournal.entries.first(where: { $0.recordType == CloudKitRecordIdentity.RecordType.shoppingItem })?.operation, .upsert)

        store.deleteShoppingItem(item.id)

        XCTAssertEqual(store.syncJournal.pendingCount, 3)
        let deletedShoppingEntry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordType == CloudKitRecordIdentity.RecordType.shoppingItem }))
        XCTAssertEqual(deletedShoppingEntry.operation, .delete)
        XCTAssertNil(deletedShoppingEntry.payload)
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
        let originalEntry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordType == CloudKitRecordIdentity.RecordType.shoppingItem }))

        let reopened = LocalFamilyStore(fileURL: directory.appendingPathComponent("family.json"))

        XCTAssertEqual(reopened.shoppingItems.map(\.title), ["Bröd"])
        XCTAssertEqual(reopened.syncJournal.entries.filter { $0.recordType == CloudKitRecordIdentity.RecordType.shoppingItem }, [originalEntry])
        XCTAssertTrue(reopened.syncJournal.entries.contains { $0.recordType == CloudKitRecordIdentity.RecordType.family })
    }
    func testInvalidPersistedJournalIsQuarantinedBeforeFamilyDataLoads() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let fileURL = directory.appendingPathComponent("family.json")
        let snapshotData = try Data(contentsOf: fileURL)
        var snapshot = try XCTUnwrap(
            JSONSerialization.jsonObject(with: snapshotData) as? [String: Any]
        )
        var journal = try XCTUnwrap(snapshot["syncJournal"] as? [String: Any])
        var entries = try XCTUnwrap(journal["entries"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(entries.count, 2)
        let duplicateID = try XCTUnwrap(entries.first?["mutationID"] as? String)
        entries[1]["mutationID"] = duplicateID
        journal["entries"] = entries
        snapshot["syncJournal"] = journal
        let tamperedData = try JSONSerialization.data(withJSONObject: snapshot)
        try tamperedData.write(to: fileURL, options: .atomic)

        let reopened = LocalFamilyStore(fileURL: fileURL)

        XCTAssertTrue(reopened.recoveryRequired)
        XCTAssertNil(reopened.family)
        XCTAssertTrue(reopened.syncJournal.entries.isEmpty)
        XCTAssertNotNil(reopened.persistenceError)
        let recoveryCopies = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.contains(".corrupt-") }
        XCTAssertEqual(recoveryCopies.count, 1)
    }

    func testFailedAtomicEnqueueRollsBackDomainAndJournalTogether() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let fileURL = directory.appendingPathComponent("family.json")
        let originalMemberIDs = store.members.map(\.id)

        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.addMember(name: "Ska rullas tillbaka")

        XCTAssertEqual(store.members.map(\.id), originalMemberIDs)
        XCTAssertEqual(store.syncJournal.pendingCount, 2)
        XCTAssertTrue(store.syncJournal.entries.allSatisfy {
            [CloudKitRecordIdentity.RecordType.family, CloudKitRecordIdentity.RecordType.member].contains($0.recordType)
        })
    }

    func testOrdinaryNonRecurringCalendarItemIsJournaledAtomically() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")

        store.saveCalendarItem(
            id: nil, title: "Familjemiddag", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )

        let item = try XCTUnwrap(store.items.first)
        let entry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem }))
        XCTAssertEqual(entry.recordType, CloudKitRecordIdentity.RecordType.calendarItem)
        XCTAssertEqual(entry.recordName, "CalendarItem-\(item.id.uuidString.lowercased())")
        XCTAssertEqual(entry.operation, .upsert)
    }

    func testCalendarEditRollsBackWhenLegacyRecurrenceCleanupCannotBeMapped() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let start = Date(timeIntervalSince1970: 1_800_000_000)

        store.saveCalendarItem(
            id: nil, title: "Återkommande aktivitet", details: nil,
            startsAt: start, kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let item = try XCTUnwrap(store.items.first)
        let fileURL = directory.appendingPathComponent("family.json")
        let snapshotData = try Data(contentsOf: fileURL)
        var snapshot = try XCTUnwrap(
            JSONSerialization.jsonObject(with: snapshotData) as? [String: Any]
        )
        var storedItems = try XCTUnwrap(snapshot["items"] as? [[String: Any]])
        let itemIndex = try XCTUnwrap(storedItems.firstIndex {
            ($0["id"] as? String)?.lowercased() == item.id.uuidString.lowercased()
        })
        storedItems[itemIndex]["recurrence_time_zone_identifier"] = "Invalid/Legacy-Time-Zone"
        snapshot["items"] = storedItems
        try JSONSerialization.data(withJSONObject: snapshot).write(to: fileURL, options: .atomic)

        let reopened = LocalFamilyStore(fileURL: fileURL)
        let journalBeforeEdit = reopened.syncJournal
        let storedBeforeEdit = try XCTUnwrap(reopened.items.first(where: { $0.id == item.id }))

        reopened.saveCalendarItem(
            id: item.id, title: "Ändrad aktivitet", details: nil,
            startsAt: start, kind: .event,
            memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], recurrenceFrequency: .none
        )

        let storedAfterEdit = try XCTUnwrap(reopened.items.first(where: { $0.id == item.id }))
        XCTAssertEqual(storedAfterEdit, storedBeforeEdit)
        XCTAssertEqual(reopened.syncJournal, journalBeforeEdit)
        XCTAssertNotNil(reopened.persistenceError)
    }

    func testHealthRelatedCalendarItemsRemainLocalOnly() {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")

        for kind in [FamilyItemKind.healthVisit, .dentist, .medication] {
            store.saveCalendarItem(
                id: nil, title: "Privat vårduppgift", details: "Känslig information",
                startsAt: Date(timeIntervalSince1970: 1_800_000_000),
                kind: kind, memberIDs: [], isForEveryone: false,
                responsibleMemberID: nil, recurring: false, reminderOffsets: []
            )
        }

        XCTAssertEqual(store.items.count, 3)
        XCTAssertTrue(store.syncJournal.entries.allSatisfy { $0.recordType == CloudKitRecordIdentity.RecordType.family })
    }

    func testDeletingHealthRecordTombstonesOnlyLegacyCalendarRepresentation() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Privat vårdbesök", startsAt: start
        )
        store.saveHealthRecord(record)
        let calendarID = try XCTUnwrap(store.healthRecords.first?.calendarItemID)
        let legacyEntry = FamilySyncJournalEntry(
            recordType: CloudKitRecordIdentity.RecordType.calendarItem,
            recordName: "CalendarItem-\\(calendarID.uuidString.lowercased())",
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .upsert,
            payload: Data("legacy calendar payload".utf8)
        )
        try store.enqueueSyncMutation(legacyEntry)

        store.saveCalendarItem(
            id: calendarID, title: "Aktivitet", details: nil, startsAt: start,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )

        let tombstone = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem
                && $0.recordName == "CalendarItem-\(calendarID.uuidString.lowercased())"
        }))
        XCTAssertEqual(tombstone.operation, .delete)
        XCTAssertNil(tombstone.payload)
        let retainedHealthRecord = try XCTUnwrap(store.healthRecords.first(where: { $0.id == record.id }))
        XCTAssertNil(retainedHealthRecord.calendarItemID)
        XCTAssertEqual(retainedHealthRecord.status, .cancelled)
        XCTAssertFalse(store.syncJournal.entries.contains {
            $0.recordType == "HealthRecord" || $0.recordType == "HealthReminder"
        })
    }

    func testFailedCalendarDeletionRestoresItemAndPriorJournalEntry() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.saveCalendarItem(
            id: nil, title: "Familjemiddag", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let item = try XCTUnwrap(store.items.first)
        let previousJournal = store.syncJournal

        let fileURL = directory.appendingPathComponent("family.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.deleteItem(item)

        XCTAssertEqual(store.items, [item])
        XCTAssertEqual(store.syncJournal, previousJournal)
        XCTAssertNotNil(store.persistenceError)
    }

    func testDeletingMemberAtomicallyTombstonesMemberAndUpdatesShareableCalendarReferences() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addChild(name: "Barn")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Barn" }))
        store.saveCalendarItem(
            id: nil, title: "Skolavslutning", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .event, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let item = try XCTUnwrap(store.items.first)
        store.saveCalendarItem(
            id: nil, title: "Födelsedag", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .birthday, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first(where: { $0.kind == .birthday }))
        store.addGiftIdea(memberID: child.id, birthdayItemID: birthday.id, title: "Bok", note: nil)
        let idea = try XCTUnwrap(store.giftIdeas.first)

        store.deleteMember(id: child.id)

        XCTAssertFalse(store.members.contains(where: { $0.id == child.id }))
        XCTAssertFalse(store.giftIdeas.contains(where: { $0.id == idea.id }))
        XCTAssertEqual(store.items.first?.memberIDs ?? [], [])
        let memberEntry = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordType == CloudKitRecordIdentity.RecordType.member
                && $0.recordName == "FamilyMember-\(child.id.uuidString.lowercased())"
        }))
        XCTAssertEqual(memberEntry.operation, .delete)
        XCTAssertNil(memberEntry.payload)

        let calendarEntry = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem
                && $0.recordName == "CalendarItem-\(item.id.uuidString.lowercased())"
        }))
        XCTAssertEqual(calendarEntry.operation, .upsert)
        let payload = try XCTUnwrap(calendarEntry.payload)
        let updatedItem = try JSONDecoder().decode(FamilyItem.self, from: payload)
        XCTAssertEqual(updatedItem.memberIDs, [])

        let giftIdeaEntry = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordType == CloudKitRecordIdentity.RecordType.giftIdea
                && $0.recordName == "GiftIdea-\(idea.id.uuidString.lowercased())"
        }))
        XCTAssertEqual(giftIdeaEntry.operation, .delete)
        XCTAssertNil(giftIdeaEntry.payload)
    }

    func testFailedMemberDeletionRestoresDomainStateAndJournal() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addChild(name: "Barn")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Barn" }))
        store.saveCalendarItem(
            id: nil, title: "Skolavslutning", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .event, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        store.saveCalendarItem(
            id: nil, title: "Födelsedag", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .birthday, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first(where: { $0.kind == .birthday }))
        store.addGiftIdea(memberID: child.id, birthdayItemID: birthday.id, title: "Bok", note: nil)
        let previousGiftIdeas = store.giftIdeas
        let previousMembers = store.members
        let previousItems = store.items
        let previousJournal = store.syncJournal

        let fileURL = directory.appendingPathComponent("family.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.deleteMember(id: child.id)

        XCTAssertEqual(store.members, previousMembers)
        XCTAssertEqual(store.items, previousItems)
        XCTAssertEqual(store.giftIdeas, previousGiftIdeas)
        XCTAssertEqual(store.syncJournal, previousJournal)
        XCTAssertNotNil(store.persistenceError)
    }

    func testClearingCompletedShoppingItemsCreatesTombstonesAndKeepsUncheckedItems() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addShoppingItem("Mjölk")
        store.addShoppingItem("Bröd")
        let milk = try XCTUnwrap(store.shoppingItems.first(where: { $0.title == "Mjölk" }))
        let bread = try XCTUnwrap(store.shoppingItems.first(where: { $0.title == "Bröd" }))
        store.setShoppingItem(milk.id, checked: true)

        store.clearCompletedShoppingItems()

        XCTAssertEqual(store.shoppingItems.map(\.id), [bread.id])
        let milkEntry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordName == "ShoppingItem-\(milk.id.uuidString.lowercased())" }))
        XCTAssertEqual(milkEntry.operation, .delete)
        XCTAssertNil(milkEntry.payload)
        let breadEntry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordName == "ShoppingItem-\(bread.id.uuidString.lowercased())" }))
        XCTAssertEqual(breadEntry.operation, .upsert)
    }

    func testClearingAllShoppingItemsCreatesTombstonesForEveryItem() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addShoppingItem("Mjölk")
        store.addShoppingItem("Bröd")
        let itemIDs = Set(store.shoppingItems.map(\.id))

        store.clearAllShoppingItems()

        XCTAssertTrue(store.shoppingItems.isEmpty)
        let tombstones = store.syncJournal.entries.filter {
            $0.recordType == CloudKitRecordIdentity.RecordType.shoppingItem
                && $0.operation == .delete
        }
        let deletedIDs = Set(tombstones.compactMap { entry in
            UUID(uuidString: String(entry.recordName.dropFirst("ShoppingItem-".count)))
        })
        XCTAssertEqual(deletedIDs, itemIDs)
        XCTAssertTrue(tombstones.allSatisfy { $0.payload == nil })
    }

    func testFailedBulkShoppingClearRestoresItemsAndJournal() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addShoppingItem("Mjölk")
        let item = try XCTUnwrap(store.shoppingItems.first)
        store.setShoppingItem(item.id, checked: true)
        let previousItems = store.shoppingItems
        let previousJournal = store.syncJournal

        let fileURL = directory.appendingPathComponent("family.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.clearCompletedShoppingItems()

        XCTAssertEqual(store.shoppingItems, previousItems)
        XCTAssertEqual(store.syncJournal, previousJournal)
        XCTAssertNotNil(store.persistenceError)
    }

    func testGiftIdeaCreateUpdateAndDeleteAreJournaled() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addChild(name: "Barn")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Barn" }))
        store.saveCalendarItem(
            id: nil, title: "Födelsedag", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .birthday, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first)
        store.addGiftIdea(memberID: child.id, birthdayItemID: birthday.id,
                          title: "Bok", note: "Äventyr")
        let idea = try XCTUnwrap(store.giftIdeas.first)
        let recordName = "GiftIdea-\(idea.id.uuidString.lowercased())"
        var entry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordName == recordName }))
        XCTAssertEqual(entry.operation, .upsert)
        var payload = try XCTUnwrap(entry.payload)
        var mapped = try JSONDecoder().decode(GiftIdea.self, from: payload)
        XCTAssertEqual(mapped.title, "Bok")

        var updated = idea
        updated.title = "Cykel"
        store.updateGiftIdea(updated)
        entry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordName == recordName }))
        payload = try XCTUnwrap(entry.payload)
        mapped = try JSONDecoder().decode(GiftIdea.self, from: payload)
        XCTAssertEqual(mapped.title, "Cykel")

        store.deleteGiftIdea(idea.id)
        entry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordName == recordName }))
        XCTAssertEqual(entry.operation, .delete)
        XCTAssertNil(entry.payload)
    }

    func testDeletingBirthdayTombstonesItsGiftIdeasInSameJournalMutation() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addChild(name: "Barn")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Barn" }))
        store.saveCalendarItem(
            id: nil, title: "Födelsedag", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .birthday, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first)
        store.addGiftIdea(memberID: child.id, birthdayItemID: birthday.id, title: "Bok", note: nil)
        let idea = try XCTUnwrap(store.giftIdeas.first)

        store.deleteItem(birthday)

        XCTAssertTrue(store.giftIdeas.isEmpty)
        let ideaEntry = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordName == "GiftIdea-\(idea.id.uuidString.lowercased())"
        }))
        XCTAssertEqual(ideaEntry.operation, .delete)
        XCTAssertNil(ideaEntry.payload)
        let birthdayEntry = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordName == "CalendarItem-\(birthday.id.uuidString.lowercased())"
        }))
        XCTAssertEqual(birthdayEntry.operation, .delete)
    }

    func testChangingBirthdayToEventTombstonesItsGiftIdeas() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addChild(name: "Barn")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Barn" }))
        store.saveCalendarItem(
            id: nil, title: "Födelsedag", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .birthday, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first)
        store.addGiftIdea(memberID: child.id, birthdayItemID: birthday.id, title: "Bok", note: nil)
        let idea = try XCTUnwrap(store.giftIdeas.first)

        store.saveCalendarItem(
            id: birthday.id, title: "Evenemang", details: nil,
            startsAt: birthday.startsAt, kind: .event, memberIDs: [],
            isForEveryone: false, responsibleMemberID: nil,
            recurring: false, reminderOffsets: []
        )

        XCTAssertTrue(store.giftIdeas.isEmpty)
        let tombstone = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordName == "GiftIdea-\(idea.id.uuidString.lowercased())"
        }))
        XCTAssertEqual(tombstone.operation, .delete)
        XCTAssertNil(tombstone.payload)
    }

    func testRemovingBirthdayMemberAssignmentTombstonesGiftIdeas() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addChild(name: "Barn")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Barn" }))
        store.saveCalendarItem(
            id: nil, title: "Födelsedag", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .birthday, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first)
        store.addGiftIdea(memberID: child.id, birthdayItemID: birthday.id, title: "Bok", note: nil)
        let idea = try XCTUnwrap(store.giftIdeas.first)

        store.saveCalendarItem(
            id: birthday.id, title: "Födelsedag", details: nil,
            startsAt: birthday.startsAt, kind: .birthday, memberIDs: [],
            isForEveryone: false, responsibleMemberID: nil,
            recurring: false, reminderOffsets: []
        )

        XCTAssertTrue(store.giftIdeas.isEmpty)
        let tombstone = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordName == "GiftIdea-\(idea.id.uuidString.lowercased())"
        }))
        XCTAssertEqual(tombstone.operation, .delete)
        XCTAssertNil(tombstone.payload)
    }

    func testFailedBirthdayEditRestoresGiftIdeasAndJournal() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addChild(name: "Barn")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Barn" }))
        store.saveCalendarItem(
            id: nil, title: "Födelsedag", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .birthday, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first)
        store.addGiftIdea(memberID: child.id, birthdayItemID: birthday.id, title: "Bok", note: nil)
        let previousGiftIdeas = store.giftIdeas
        let previousJournal = store.syncJournal

        let fileURL = directory.appendingPathComponent("family.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.saveCalendarItem(
            id: birthday.id, title: "Evenemang", details: nil,
            startsAt: birthday.startsAt, kind: .event, memberIDs: [],
            isForEveryone: false, responsibleMemberID: nil,
            recurring: false, reminderOffsets: []
        )

        XCTAssertEqual(store.giftIdeas, previousGiftIdeas)
        XCTAssertEqual(store.items.first?.kind, .birthday)
        XCTAssertEqual(store.syncJournal, previousJournal)
        XCTAssertNotNil(store.persistenceError)
    }

    func testFailedGiftIdeaWriteRestoresIdeaAndJournal() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addChild(name: "Barn")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Barn" }))
        store.saveCalendarItem(
            id: nil, title: "Födelsedag", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .birthday, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first)
        let previousJournal = store.syncJournal

        let fileURL = directory.appendingPathComponent("family.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.addGiftIdea(memberID: child.id, birthdayItemID: birthday.id, title: "Bok", note: nil)

        XCTAssertTrue(store.giftIdeas.isEmpty)
        XCTAssertEqual(store.syncJournal, previousJournal)
        XCTAssertNotNil(store.persistenceError)
    }

    func testChristmasGiftCreateUpdateAndDeleteAreJournaled() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addChild(name: "Barn")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Barn" }))

        store.addChristmasGift(recipient: "Barn", title: "Bok", note: "Fantasy",
                               responsibleMemberID: child.id)
        let gift = try XCTUnwrap(store.christmasGifts.first)
        let recordName = "ChristmasGift-\(gift.id.uuidString.lowercased())"
        var entry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordName == recordName }))
        XCTAssertEqual(entry.operation, .upsert)
        var payload = try XCTUnwrap(entry.payload)
        var mapped = try JSONDecoder().decode(ChristmasGift.self, from: payload)
        XCTAssertEqual(mapped.title, "Bok")
        XCTAssertEqual(mapped.responsibleMemberID, child.id)

        var updated = gift
        updated.title = "Cykel"
        store.updateChristmasGift(updated)
        entry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordName == recordName }))
        payload = try XCTUnwrap(entry.payload)
        mapped = try JSONDecoder().decode(ChristmasGift.self, from: payload)
        XCTAssertEqual(mapped.title, "Cykel")

        store.deleteChristmasGift(gift.id)
        entry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordName == recordName }))
        XCTAssertEqual(entry.operation, .delete)
        XCTAssertNil(entry.payload)
    }

    func testDeletingResponsibleMemberJournalsChristmasGiftReferenceUpdateAtomically() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addChild(name: "Barn")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Barn" }))
        store.addChristmasGift(recipient: "Barn", title: "Bok", note: nil,
                               responsibleMemberID: child.id)
        let gift = try XCTUnwrap(store.christmasGifts.first)

        store.deleteMember(id: child.id)

        XCTAssertNil(store.christmasGifts.first?.responsibleMemberID)
        let giftEntry = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordName == "ChristmasGift-\(gift.id.uuidString.lowercased())"
        }))
        XCTAssertEqual(giftEntry.operation, .upsert)
        let payload = try XCTUnwrap(giftEntry.payload)
        let updatedGift = try JSONDecoder().decode(ChristmasGift.self, from: payload)
        XCTAssertNil(updatedGift.responsibleMemberID)
        let memberEntry = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordName == "FamilyMember-\(child.id.uuidString.lowercased())"
        }))
        XCTAssertEqual(memberEntry.operation, .delete)
    }

    func testFailedChristmasGiftWriteRestoresGiftAndJournal() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let previousJournal = store.syncJournal
        let fileURL = directory.appendingPathComponent("family.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.addChristmasGift(recipient: "Barn", title: "Bok", note: nil, responsibleMemberID: nil)

        XCTAssertTrue(store.christmasGifts.isEmpty)
        XCTAssertEqual(store.syncJournal, previousJournal)
        XCTAssertNotNil(store.persistenceError)
    }


    func testHealthPrescriptionsPickupsAndRemindersStayOutOfSyncJournal() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let family = try XCTUnwrap(store.family)
        let member = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let initialJournal = store.syncJournal

        let prescription = HealthPrescription(
            familyID: family.id,
            memberID: member.id,
            medicationName: "Privat läkemedel",
            renewalDueAt: .now.addingTimeInterval(86_400),
            renewalStatus: .due,
            notes: "Privat receptinformation"
        )
        store.saveHealthPrescription(prescription)

        let pickup = MedicationPickup(
            familyID: family.id,
            memberID: member.id,
            prescriptionID: prescription.id,
            medicationName: "Privat läkemedel",
            dueAt: .now.addingTimeInterval(172_800),
            status: .planned
        )
        store.saveMedicationPickup(pickup)

        XCTAssertEqual(store.healthPrescriptions.map(\.id), [prescription.id])
        XCTAssertEqual(store.healthPrescriptions.first?.medicationName, "Privat läkemedel")
        XCTAssertEqual(store.medicationPickups.map(\.id), [pickup.id])
        XCTAssertEqual(store.healthReminders.count, 2)
        XCTAssertEqual(store.syncJournal, initialJournal)
        XCTAssertTrue(store.syncJournal.entries.allSatisfy {
            !["HealthRecord", "HealthPrescription", "MedicationPickup", "HealthReminder"].contains($0.recordType)
        })

        let reopened = LocalFamilyStore(fileURL: directory.appendingPathComponent("family.json"))
        XCTAssertEqual(reopened.healthPrescriptions.map(\.id), [prescription.id])
        XCTAssertEqual(reopened.medicationPickups.map(\.id), [pickup.id])
        XCTAssertEqual(reopened.healthReminders.count, 2)
        XCTAssertEqual(reopened.syncJournal, initialJournal)
    }


    func testFailedHealthOnlyWritesRestoreRecordsRemindersAndJournal() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let family = try XCTUnwrap(store.family)
        let member = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let fileURL = directory.appendingPathComponent("family.json")
        let originalJournal = store.syncJournal

        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        let prescription = HealthPrescription(
            familyID: family.id,
            memberID: member.id,
            medicationName: "Privat recept",
            renewalDueAt: .now.addingTimeInterval(86_400),
            renewalStatus: .due
        )
        store.saveHealthPrescription(prescription)

        XCTAssertTrue(store.healthPrescriptions.isEmpty)
        XCTAssertTrue(store.healthReminders.isEmpty)
        XCTAssertEqual(store.syncJournal, originalJournal)
        XCTAssertNotNil(store.persistenceError)

        let pickup = MedicationPickup(
            familyID: family.id,
            memberID: member.id,
            medicationName: "Privat hämtning",
            dueAt: .now.addingTimeInterval(172_800),
            status: .planned
        )
        store.saveMedicationPickup(pickup)

        XCTAssertTrue(store.medicationPickups.isEmpty)
        XCTAssertTrue(store.healthReminders.isEmpty)
        XCTAssertEqual(store.syncJournal, originalJournal)
        XCTAssertNotNil(store.persistenceError)
    }

}
