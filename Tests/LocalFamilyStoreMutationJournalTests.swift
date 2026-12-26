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

    func testFailedFamilyCreationRollsBackRootAndOwnerJournalTogether() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("family.json")
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.createFamily(name: "Familjen", ownerName: "Ägare")

        XCTAssertNil(store.family)
        XCTAssertTrue(store.members.isEmpty)
        XCTAssertTrue(store.syncJournal.entries.isEmpty)
        XCTAssertNotNil(store.persistenceError)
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
        let journalBeforeDelete = store.syncJournal

        store.deleteHealthRecord(record.id)

        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertFalse(store.items.contains { $0.id == calendarID })
        XCTAssertNotEqual(store.syncJournal, journalBeforeDelete)
        let tombstone = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordName == "CalendarItem-\(calendarID.uuidString.lowercased())"
        }))
        XCTAssertEqual(tombstone.operation, .delete)
        XCTAssertNil(tombstone.payload)
        XCTAssertFalse(store.syncJournal.entries.contains {
            $0.recordType == "HealthRecord"
                || $0.recordName.contains(record.id.uuidString.lowercased())
        })
    }

    func testDeletingHealthRecordTombstonesLegacyRecurringCalendarExceptions() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        let start = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2027, month: 1, day: 4, hour: 10, minute: 0
        )))
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Privat återkommande vårdbesök", startsAt: start
        )
        store.saveHealthRecord(record)
        let calendarID = try XCTUnwrap(store.healthRecords.first?.calendarItemID)
        store.saveCalendarItem(
            id: calendarID, title: "Privat återkommande vårdbesök", details: nil,
            startsAt: start, kind: .healthVisit, memberIDs: [member.id],
            isForEveryone: false, responsibleMemberID: nil, recurring: false,
            reminderOffsets: [], recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first(where: { $0.id == calendarID }))
        store.skipOccurrence(of: series)
        XCTAssertEqual(store.skippedOccurrences.count, 1)
        let nextDate = try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: start))
        var overrideItem = series
        overrideItem.title = "Flyttat privat vårdbesök"
        overrideItem.startsAt = nextDate.addingTimeInterval(3_600)
        overrideItem.recurrenceFrequency = .none
        overrideItem.isRecurringYearly = false
        store.saveOccurrenceOverride(
            seriesID: calendarID, occurrenceDate: nextDate, item: overrideItem
        )
        XCTAssertEqual(store.occurrenceOverrides.count, 1)

        store.deleteHealthRecord(record.id)

        let entries = store.syncJournal.entries
        XCTAssertTrue(entries.contains {
            $0.recordName == "CalendarItem-\(calendarID.uuidString.lowercased())"
                && $0.operation == .delete && $0.payload == nil
        })
        XCTAssertTrue(entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.occurrenceException
                && $0.operation == .delete && $0.payload == nil
        })
        XCTAssertEqual(entries.filter {
            $0.recordType == CloudKitRecordIdentity.RecordType.occurrenceException
                && $0.operation == .delete && $0.payload == nil
        }.count, 1)
        XCTAssertEqual(entries.filter {
            $0.recordType == CloudKitRecordIdentity.RecordType.occurrenceOverride
                && $0.operation == .delete && $0.payload == nil
        }.count, 1)
        XCTAssertFalse(entries.contains {
            $0.recordName.contains(record.id.uuidString.lowercased())
        })
    }

    func testConvertingHealthAppointmentToPrivateNoteTombstonesLegacyCalendarState() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        let start = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2027, month: 1, day: 4, hour: 10, minute: 0
        )))
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Privat vårdbesök", startsAt: start
        )
        store.saveHealthRecord(record)
        let calendarID = try XCTUnwrap(store.healthRecords.first?.calendarItemID)
        store.saveCalendarItem(
            id: calendarID, title: "Privat återkommande vårdbesök", details: nil,
            startsAt: start, kind: .healthVisit, memberIDs: [member.id],
            isForEveryone: false, responsibleMemberID: nil, recurring: false,
            reminderOffsets: [], recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first(where: { $0.id == calendarID }))
        store.skipOccurrence(of: series)
        let nextDate = try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: start))
        var overrideItem = series
        overrideItem.title = "Flyttat privat vårdbesök"
        overrideItem.startsAt = nextDate.addingTimeInterval(3_600)
        overrideItem.recurrenceFrequency = .none
        overrideItem.isRecurringYearly = false
        store.saveOccurrenceOverride(
            seriesID: calendarID, occurrenceDate: nextDate, item: overrideItem
        )
        XCTAssertEqual(store.skippedOccurrences.count, 1)
        XCTAssertEqual(store.occurrenceOverrides.count, 1)
        var privateNote = try XCTUnwrap(store.healthRecords.first)
        privateNote.type = .note
        privateNote.title = "Privat anteckning"

        store.saveHealthRecord(privateNote)

        XCTAssertNil(store.healthRecords.first?.calendarItemID)
        XCTAssertFalse(store.items.contains { $0.id == calendarID })
        XCTAssertFalse(store.skippedOccurrences.contains { $0.seriesID == calendarID })
        XCTAssertFalse(store.occurrenceOverrides.contains { $0.seriesID == calendarID })
        let entries = store.syncJournal.entries
        XCTAssertTrue(entries.contains {
            $0.recordName == "CalendarItem-\(calendarID.uuidString.lowercased())"
                && $0.operation == .delete && $0.payload == nil
        })
        XCTAssertEqual(entries.filter {
            $0.recordType == CloudKitRecordIdentity.RecordType.occurrenceException
                && $0.operation == .delete && $0.payload == nil
        }.count, 1)
        XCTAssertEqual(entries.filter {
            $0.recordType == CloudKitRecordIdentity.RecordType.occurrenceOverride
                && $0.operation == .delete && $0.payload == nil
        }.count, 1)
        XCTAssertFalse(entries.contains {
            $0.recordName.contains(record.id.uuidString.lowercased())
        })
    }

    func testFailedHealthAppointmentConversionRestoresCalendarAndJournal() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdbesök", startsAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        store.saveHealthRecord(record)
        let previousRecords = store.healthRecords
        let previousItems = store.items
        let previousSkipped = store.skippedOccurrences
        let previousOverrides = store.occurrenceOverrides
        let previousJournal = store.syncJournal
        let fileURL = directory.appendingPathComponent("family.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)
        var privateNote = try XCTUnwrap(store.healthRecords.first)
        privateNote.type = .note
        privateNote.title = "Privat anteckning"

        store.saveHealthRecord(privateNote)

        XCTAssertEqual(store.healthRecords, previousRecords)
        XCTAssertEqual(store.items, previousItems)
        XCTAssertEqual(store.skippedOccurrences, previousSkipped)
        XCTAssertEqual(store.occurrenceOverrides, previousOverrides)
        XCTAssertEqual(store.syncJournal, previousJournal)
        XCTAssertNotNil(store.persistenceError)
    }

    func testEditingLinkedHealthAppointmentTombstonesLegacyCopyWithoutUpsert() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Första vårdbesöket", startsAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        store.saveHealthRecord(record)
        let calendarID = try XCTUnwrap(store.healthRecords.first?.calendarItemID)
        var editedRecord = try XCTUnwrap(store.healthRecords.first)
        editedRecord.title = "Uppdaterat privat vårdbesök"
        editedRecord.notes = "Privat anteckning får inte delas"

        store.saveHealthRecord(editedRecord)

        XCTAssertEqual(store.items.first(where: { $0.id == calendarID })?.title,
                       "Uppdaterat privat vårdbesök")
        let entries = store.syncJournal.entries.filter {
            $0.recordName == "CalendarItem-\(calendarID.uuidString.lowercased())"
        }
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.operation, .delete)
        XCTAssertNil(entries.first?.payload)
        XCTAssertFalse(store.syncJournal.entries.contains {
            $0.recordType == "HealthRecord"
                || $0.recordName.contains(record.id.uuidString.lowercased())
        })
    }

    func testDeletingLinkedHealthAppointmentTombstonesOnlyLegacyCalendarCopy() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Privat vårdbesök", startsAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        store.saveHealthRecord(record)
        let calendarID = try XCTUnwrap(store.healthRecords.first?.calendarItemID)
        let calendarItem = try XCTUnwrap(store.items.first(where: { $0.id == calendarID }))

        store.deleteItem(calendarItem)

        XCTAssertFalse(store.items.contains { $0.id == calendarID })
        XCTAssertEqual(store.healthRecords.first?.status, .cancelled)
        XCTAssertEqual(store.healthRecords.first?.calendarItemID, nil)
        let tombstone = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordName == "CalendarItem-\(calendarID.uuidString.lowercased())"
        }))
        XCTAssertEqual(tombstone.operation, .delete)
        XCTAssertNil(tombstone.payload)
        XCTAssertFalse(store.syncJournal.entries.contains {
            $0.recordName.contains(record.id.uuidString.lowercased())
                || $0.recordType == "HealthRecord"
        })
    }

    func testFailedLinkedHealthAppointmentDeletionRestoresRecordAndJournal() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Privat vårdbesök", startsAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        store.saveHealthRecord(record)
        let calendarID = try XCTUnwrap(store.healthRecords.first?.calendarItemID)
        let calendarItem = try XCTUnwrap(store.items.first(where: { $0.id == calendarID }))
        let previousRecords = store.healthRecords
        let previousItems = store.items
        let previousJournal = store.syncJournal
        let fileURL = directory.appendingPathComponent("family.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.deleteItem(calendarItem)

        XCTAssertEqual(store.healthRecords, previousRecords)
        XCTAssertEqual(store.items, previousItems)
        XCTAssertEqual(store.syncJournal, previousJournal)
        XCTAssertNotNil(store.persistenceError)
    }

    func testFailedHealthRecordDeletionRestoresCalendarAndJournal() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Vårdbesök", startsAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        store.saveHealthRecord(record)
        let previousRecords = store.healthRecords
        let previousItems = store.items
        let previousJournal = store.syncJournal
        let fileURL = directory.appendingPathComponent("family.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.deleteHealthRecord(record.id)

        XCTAssertEqual(store.healthRecords, previousRecords)
        XCTAssertEqual(store.items, previousItems)
        XCTAssertEqual(store.syncJournal, previousJournal)
        XCTAssertNotNil(store.persistenceError)
    }

    func testRecurringSeriesAndSkippedOccurrenceAreJournaledAtomically() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)

        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        store.skipOccurrence(of: FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: anchor, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        ))

        XCTAssertEqual(store.skippedOccurrences.count, 1)
        XCTAssertTrue(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem
                && $0.recordName == "CalendarItem-\(series.id.uuidString.lowercased())"
                && $0.operation == .upsert
        })
        XCTAssertTrue(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.occurrenceException
                && $0.operation == .upsert
        })
    }




    func testHealthRelatedRecurringCalendarItemNeverEnqueuesPayload() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")

        store.saveCalendarItem(
            id: nil, title: "Vårdbesök", details: "Privat information",
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .healthVisit, memberIDs: [], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )

        XCTAssertEqual(store.items.count, 1)
        XCTAssertFalse(store.syncJournal.entries.contains {
            $0.operation == .upsert && $0.payload != nil
        })
    }

    func testFailedOccurrenceJournalWriteRollsBackSkipAndJournalTogether() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let previousJournal = store.syncJournal
        let fileURL = directory.appendingPathComponent("family.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.skipOccurrence(of: FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: anchor, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        ))

        XCTAssertTrue(store.skippedOccurrences.isEmpty)
        XCTAssertEqual(store.syncJournal, previousJournal)
        XCTAssertNotNil(store.persistenceError)
    }

    func testMovedOccurrenceOverrideIsJournaledWithSeriesAtomically() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        var moved = series
        moved.title = "Veckomöte flyttat"
        moved.startsAt = anchor.addingTimeInterval(86_400)
        moved.recurrenceFrequency = .none
        moved.isRecurringYearly = false

        store.saveOccurrenceOverride(seriesID: series.id, occurrenceDate: anchor, item: moved)

        XCTAssertEqual(store.occurrenceOverrides.count, 1)
        XCTAssertTrue(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem
                && $0.operation == .upsert
        })
        XCTAssertTrue(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.occurrenceOverride
                && $0.operation == .upsert
        })
        XCTAssertFalse(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.occurrenceException
                && $0.operation == .upsert
        })
    }

    func testDeletingRecurringSeriesTombstonesSeriesAndItsExceptions() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        store.skipOccurrence(of: FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: anchor, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        ))

        store.deleteItem(series)

        XCTAssertFalse(store.items.contains { $0.id == series.id })
        XCTAssertTrue(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem
                && $0.operation == .delete && $0.payload == nil
        })
        XCTAssertTrue(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.occurrenceException
                && $0.operation == .delete && $0.payload == nil
        })
    }

    func testDeletingRecurringSeriesRollsBackWhenLegacyExceptionTombstoneCannotBeMapped() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Återkommande aktivitet", details: nil, startsAt: start,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        store.skipOccurrence(of: series)
        XCTAssertEqual(store.skippedOccurrences.count, 1)

        let fileURL = directory.appendingPathComponent("family.json")
        let snapshotData = try Data(contentsOf: fileURL)
        var snapshot = try XCTUnwrap(
            JSONSerialization.jsonObject(with: snapshotData) as? [String: Any]
        )
        var storedItems = try XCTUnwrap(snapshot["items"] as? [[String: Any]])
        let itemIndex = try XCTUnwrap(storedItems.firstIndex {
            ($0["id"] as? String)?.lowercased() == series.id.uuidString.lowercased()
        })
        storedItems[itemIndex]["recurrence_time_zone_identifier"] = "Invalid/Legacy-Time-Zone"
        snapshot["items"] = storedItems
        try JSONSerialization.data(withJSONObject: snapshot).write(to: fileURL, options: .atomic)

        let reopened = LocalFamilyStore(fileURL: fileURL)
        let journalBeforeDelete = reopened.syncJournal
        let storedBeforeDelete = try XCTUnwrap(reopened.items.first(where: { $0.id == series.id }))
        let exceptionBeforeDelete = reopened.skippedOccurrences

        reopened.deleteItem(storedBeforeDelete)

        XCTAssertEqual(reopened.items.first(where: { $0.id == series.id }), storedBeforeDelete)
        XCTAssertEqual(reopened.skippedOccurrences, exceptionBeforeDelete)
        XCTAssertEqual(reopened.syncJournal, journalBeforeDelete)
        XCTAssertNotNil(reopened.persistenceError)
    }

    func testDeletingMemberJournalsRecurringSeriesAndExistingExceptionsAtomically() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addChild(name: "Barn")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Barn" }))
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)

        store.saveCalendarItem(
            id: nil, title: "Barnets aktivitet", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: child.id, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        store.skipOccurrence(of: FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: anchor, endsAt: nil, kind: .event,
            memberID: child.id, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        ))

        store.deleteMember(id: child.id)

        let updatedSeries = try XCTUnwrap(store.items.first(where: { $0.id == series.id }))
        XCTAssertTrue(updatedSeries.memberIDs.isEmpty)
        XCTAssertNil(updatedSeries.responsibleMemberID)
        let seriesEntry = try XCTUnwrap(store.syncJournal.entries.first(where: {
            $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem
                && $0.recordName == "CalendarItem-\(series.id.uuidString.lowercased())"
        }))
        XCTAssertEqual(seriesEntry.operation, .upsert)
        let seriesPayload = try XCTUnwrap(seriesEntry.payload)
        let mappedSeries = try JSONDecoder().decode(FamilyItem.self, from: seriesPayload)
        XCTAssertTrue(mappedSeries.memberIDs.isEmpty)
        XCTAssertNil(mappedSeries.responsibleMemberID)
        XCTAssertTrue(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.occurrenceException
                && $0.operation == .upsert
        })
        XCTAssertTrue(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.member
                && $0.operation == .delete
        })
    }

    func testFailedMemberDeletionRestoresRecurringCalendarAndJournal() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addChild(name: "Barn")
        let child = try XCTUnwrap(store.members.first(where: { $0.displayName == "Barn" }))
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Barnets aktivitet", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: child.id, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        store.skipOccurrence(of: FamilyItem(
            id: series.id, familyID: series.familyID, title: series.title,
            details: nil, startsAt: anchor, endsAt: nil, kind: .event,
            memberID: child.id, isRecurringYearly: false, reminderOffsets: [],
            recurrenceFrequency: .none
        ))
        let originalMembers = store.members
        let originalItems = store.items
        let originalSkipped = store.skippedOccurrences
        let originalJournal = store.syncJournal

        let fileURL = directory.appendingPathComponent("family.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.deleteMember(id: child.id)

        XCTAssertEqual(store.members, originalMembers)
        XCTAssertEqual(store.items, originalItems)
        XCTAssertEqual(store.skippedOccurrences, originalSkipped)
        XCTAssertEqual(store.syncJournal, originalJournal)
        XCTAssertNotNil(store.persistenceError)
    }

    func testDeletingSharedCalendarItemCreatesTombstone() throws {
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

        store.deleteItem(item)

        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(store.syncJournal.pendingCount, 3)
        let deletedCalendarEntry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem }))
        XCTAssertEqual(deletedCalendarEntry.operation, .delete)
        XCTAssertNil(deletedCalendarEntry.payload)
        XCTAssertEqual(deletedCalendarEntry.recordName,
                       "CalendarItem-\(item.id.uuidString.lowercased())")
    }

    func testFailedCalendarSnapshotWriteRestoresItemAndJournal() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let fileURL = directory.appendingPathComponent("family.json")
        let originalItems = store.items

        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: true)

        store.saveCalendarItem(
            id: nil, title: "Ska rullas tillbaka", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )

        XCTAssertEqual(store.items, originalItems)
        XCTAssertTrue(store.syncJournal.entries.allSatisfy { $0.recordType == CloudKitRecordIdentity.RecordType.family })
    }

    func testEditingCalendarItemCoalescesPendingUpsert() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Middag", details: nil, startsAt: start,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let item = try XCTUnwrap(store.items.first)

        store.saveCalendarItem(
            id: item.id, title: "Middag – uppdaterad", details: "Hos oss",
            startsAt: start.addingTimeInterval(3600),
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )

        let calendarEntry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem }))
        XCTAssertEqual(calendarEntry.operation, .upsert)
        let payload = try XCTUnwrap(calendarEntry.payload)
        let mapped = try JSONDecoder().decode(FamilyItem.self, from: payload)
        XCTAssertEqual(mapped.title, "Middag – uppdaterad")
        XCTAssertEqual(mapped.details, "Hos oss")
    }

    func testConvertingRecurringSeriesToHealthKindTombstonesLegacyExceptionsOnly() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Återkommande aktivitet", details: nil, startsAt: start,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        store.skipOccurrence(of: series)
        let nextDate = Calendar.current.date(byAdding: .day, value: 7, to: start)!
        var overrideItem = series
        overrideItem.title = "Flyttad aktivitet"
        overrideItem.startsAt = nextDate.addingTimeInterval(3600)
        overrideItem.recurrenceFrequency = .none
        overrideItem.isRecurringYearly = false
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: nextDate, item: overrideItem
        )
        XCTAssertEqual(store.skippedOccurrences.count, 1)
        XCTAssertEqual(store.occurrenceOverrides.count, 1)

        store.saveCalendarItem(
            id: series.id, title: "Privat vårdbesök", details: nil,
            startsAt: start, kind: .healthVisit, memberIDs: [], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )

        XCTAssertEqual(store.items.first(where: { $0.id == series.id })?.kind, .healthVisit)
        XCTAssertTrue(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem
                && $0.recordName == "CalendarItem-\(series.id.uuidString.lowercased())"
                && $0.operation == .delete && $0.payload == nil
        })
        XCTAssertTrue(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.occurrenceException
                && $0.operation == .delete && $0.payload == nil
        })
        XCTAssertTrue(store.syncJournal.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.occurrenceOverride
                && $0.operation == .delete && $0.payload == nil
        })
        XCTAssertFalse(store.syncJournal.entries.contains {
            $0.recordType == "HealthRecord" || $0.recordType == "HealthReminder"
        })
    }

    func testChangingSharedCalendarItemToHealthKindReplacesUpsertWithTombstone() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Bokning", details: nil, startsAt: start,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )
        let item = try XCTUnwrap(store.items.first)
        XCTAssertEqual(store.syncJournal.entries.first(where: { $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem })?.operation, .upsert)

        store.saveCalendarItem(
            id: item.id, title: "Läkarbesök", details: "Privat",
            startsAt: start, kind: .healthVisit, memberIDs: [], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )

        XCTAssertEqual(store.syncJournal.pendingCount, 3)
        let protectedCalendarEntry = try XCTUnwrap(store.syncJournal.entries.first(where: { $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem }))
        XCTAssertEqual(protectedCalendarEntry.operation, .delete)
        XCTAssertNil(protectedCalendarEntry.payload)
    }

    func testConvertingLinkedHealthAppointmentToEventTombstonesLegacyCalendarCopy() throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let familyID = try XCTUnwrap(store.family?.id)
        let member = try XCTUnwrap(store.members.first)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Privat vårdbesök", startsAt: start, notes: "Privat information"
        )
        store.saveHealthRecord(record)
        let calendarID = try XCTUnwrap(store.healthRecords.first?.calendarItemID)
        let legacyEntry = FamilySyncJournalEntry(
            recordType: CloudKitRecordIdentity.RecordType.calendarItem,
            recordName: "CalendarItem-\(calendarID.uuidString.lowercased())",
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
