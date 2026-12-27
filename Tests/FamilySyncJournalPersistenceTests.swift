import XCTest
@testable import Familjen

@MainActor
final class FamilySyncJournalPersistenceTests: XCTestCase {
    private func temporaryStoreURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenSyncJournalTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("familjen-local-data.json")
    }

    private func validMessageEntry(
        familyID: UUID,
        id: UUID = UUID(),
        text: String = "Hej"
    ) throws -> FamilySyncJournalEntry {
        let message = FamilyMessage(
            id: id, conversationID: "family", kind: .family,
            senderID: UUID(), text: text, sentAt: .now, readAt: nil
        )
        return try FamilySyncRecordMapper.message(message, familyID: familyID)
    }

    func testDeletionMapperCannotEnqueueNonShareableRecordTypes() throws {
        let familyID = UUID()
        let nonShareableTypes = [
            CloudKitRecordIdentity.RecordType.healthRecord,
            CloudKitRecordIdentity.RecordType.healthPrescription,
            CloudKitRecordIdentity.RecordType.medicationPickup,
            CloudKitRecordIdentity.RecordType.healthReminder,
            CloudKitRecordIdentity.RecordType.notification,
            "Invitation",
            "AdultMembershipLink",
            "HealthAccessGrant"
        ]

        for recordType in nonShareableTypes {
            let entry = FamilySyncRecordMapper.deletion(
                recordType: recordType,
                id: UUID(),
                familyID: familyID
            )
            var journal = FamilySyncMutationJournal()

            XCTAssertThrowsError(
                try journal.enqueue(entry),
                "Non-shareable record type must be rejected: \(recordType)"
            )
            XCTAssertEqual(journal.pendingCount, 0, recordType)
        }
    }

    func testOccurrenceDeletionRejectsImpossibleGregorianDateKeys() throws {
        let familyID = UUID()
        let seriesID = UUID()
        let invalidDateKeys = ["00000101", "20261399", "20260230", "20260431"]

        for dateKey in invalidDateKeys {
            let entry = FamilySyncJournalEntry(
                recordType: CloudKitRecordIdentity.RecordType.occurrenceException,
                recordName: "OccurrenceException-\(seriesID.uuidString.lowercased())-\(dateKey)",
                familyScope: CloudKitRecordIdentity.familyScope(familyID),
                operation: .delete
            )
            var journal = FamilySyncMutationJournal()

            XCTAssertThrowsError(try journal.enqueue(entry), dateKey)
            XCTAssertEqual(journal.pendingCount, 0, dateKey)
        }
    }

    func testOccurrenceDeletionAcceptsValidLeapDayKeysForBothRecordTypes() throws {
        let familyID = UUID()
        let seriesID = UUID()
        let recordTypes = [
            CloudKitRecordIdentity.RecordType.occurrenceException,
            CloudKitRecordIdentity.RecordType.occurrenceOverride
        ]

        for recordType in recordTypes {
            let entry = FamilySyncJournalEntry(
                recordType: recordType,
                recordName: "\(recordType)-\(seriesID.uuidString.lowercased())-20280229",
                familyScope: CloudKitRecordIdentity.familyScope(familyID),
                operation: .delete
            )
            var journal = FamilySyncMutationJournal()

            XCTAssertNoThrow(try journal.enqueue(entry), recordType)
            XCTAssertEqual(journal.pendingCount, 1, recordType)
        }
    }

    func testMalformedPayloadIsRejectedWithoutMutatingJournal() throws {
        let familyID = UUID()
        let valid = try validMessageEntry(familyID: familyID)
        let malformed = FamilySyncJournalEntry(
            recordType: valid.recordType,
            recordName: valid.recordName,
            familyScope: valid.familyScope,
            operation: .upsert,
            payload: Data("{\"text\":\"missing identity\"}".utf8)
        )
        var journal = FamilySyncMutationJournal()

        XCTAssertThrowsError(try journal.enqueue(malformed))
        XCTAssertEqual(journal.pendingCount, 0)
    }

    func testRejectedEnqueueLeavesEarlierPendingMutationsUntouched() throws {
        let familyID = UUID()
        let valid = try validMessageEntry(familyID: familyID, text: "Keep me")
        let malformed = FamilySyncJournalEntry(
            recordType: valid.recordType,
            recordName: valid.recordName,
            familyScope: valid.familyScope,
            operation: .upsert,
            payload: Data("{\"text\":\"missing identity\"}".utf8)
        )
        var journal = FamilySyncMutationJournal()
        try journal.enqueue(valid)
        let beforeRejectedMutation = journal

        XCTAssertThrowsError(try journal.enqueue(malformed))
        XCTAssertEqual(journal, beforeRejectedMutation)
        XCTAssertEqual(journal.entries, [valid])
    }

    func testMessagePayloadRequiresFamilyConversationMetadata() throws {
        let familyID = UUID()
        let valid = try validMessageEntry(familyID: familyID)
        let payload = try XCTUnwrap(valid.payload)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        object.removeValue(forKey: "conversation_id")
        let malformed = FamilySyncJournalEntry(
            recordType: valid.recordType,
            recordName: valid.recordName,
            familyScope: valid.familyScope,
            operation: .upsert,
            payload: try JSONSerialization.data(withJSONObject: object)
        )
        var journal = FamilySyncMutationJournal()

        XCTAssertThrowsError(try journal.enqueue(malformed))
        XCTAssertEqual(journal.pendingCount, 0)
    }

    func testMessagePayloadRequiresValidSenderUUID() throws {
        let familyID = UUID()
        let valid = try validMessageEntry(familyID: familyID)
        let payload = try XCTUnwrap(valid.payload)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        object["sender_id"] = "not-a-uuid"
        let malformed = FamilySyncJournalEntry(
            recordType: valid.recordType,
            recordName: valid.recordName,
            familyScope: valid.familyScope,
            operation: .upsert,
            payload: try JSONSerialization.data(withJSONObject: object)
        )
        var journal = FamilySyncMutationJournal()

        XCTAssertThrowsError(try journal.enqueue(malformed))
        XCTAssertEqual(journal.pendingCount, 0)
    }

    func testWhitespaceOnlyFailureMetadataIsRejectedWithoutMutatingJournal() throws {
        let familyID = UUID()
        let mapped = try validMessageEntry(familyID: familyID)
        let malformed = FamilySyncJournalEntry(
            mutationID: mapped.mutationID,
            recordType: mapped.recordType,
            recordName: mapped.recordName,
            familyScope: mapped.familyScope,
            operation: mapped.operation,
            payload: mapped.payload,
            lastError: "   \n  "
        )
        var journal = FamilySyncMutationJournal()

        XCTAssertThrowsError(try journal.enqueue(malformed))
        XCTAssertEqual(journal.pendingCount, 0)
    }

    func testNonFiniteEnqueueTimestampIsRejectedWithoutMutatingJournal() throws {
        let familyID = UUID()
        let mapped = try validMessageEntry(familyID: familyID)
        let malformed = FamilySyncJournalEntry(
            mutationID: mapped.mutationID,
            recordType: mapped.recordType,
            recordName: mapped.recordName,
            familyScope: mapped.familyScope,
            operation: mapped.operation,
            payload: mapped.payload,
            enqueuedAt: Date(timeIntervalSince1970: .infinity)
        )
        var journal = FamilySyncMutationJournal()

        XCTAssertThrowsError(try journal.enqueue(malformed))
        XCTAssertEqual(journal.pendingCount, 0)
    }

    func testJournalSurvivesStoreRecreation() throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let firstStore = LocalFamilyStore(fileURL: url)
        firstStore.createFamily(name: "Familjen", ownerName: "Vuxen")
        let familyID = try XCTUnwrap(firstStore.family?.id)
        let entry = try validMessageEntry(familyID: familyID)

        try firstStore.enqueueSyncMutation(entry)
        XCTAssertTrue(firstStore.syncJournal.entries.contains(entry))

        let reopenedStore = LocalFamilyStore(fileURL: url)
        XCTAssertEqual(reopenedStore.syncJournal.entries, firstStore.syncJournal.entries)
    }

    func testDeleteSupersedesPendingUpsertAndLaterUpsertSupersedesDelete() throws {
        let familyID = UUID()
        let messageID = UUID()
        let original = try validMessageEntry(familyID: familyID, id: messageID, text: "Original")
        let tombstone = FamilySyncRecordMapper.deletion(
            recordType: CloudKitRecordIdentity.RecordType.message,
            id: messageID,
            familyID: familyID
        )
        let restored = try validMessageEntry(familyID: familyID, id: messageID, text: "Restored")
        var journal = FamilySyncMutationJournal()

        try journal.enqueue(original)
        try journal.enqueue(tombstone)
        XCTAssertEqual(journal.pendingCount, 1)
        XCTAssertEqual(journal.entries.first?.operation, .delete)
        XCTAssertNil(journal.entries.first?.payload)

        try journal.enqueue(restored)
        XCTAssertEqual(journal.pendingCount, 1)
        XCTAssertEqual(journal.entries.first?.operation, .upsert)
        XCTAssertEqual(journal.entries.first?.payload, restored.payload)
        XCTAssertEqual(journal.entries.first?.recordName, original.recordName)
    }

    func testFailureMetadataSaturatesAndTruncatesSafely() throws {
        let familyID = UUID()
        let mapped = try validMessageEntry(familyID: familyID)
        let maxedEntry = FamilySyncJournalEntry(
            mutationID: mapped.mutationID,
            recordType: mapped.recordType,
            recordName: mapped.recordName,
            familyScope: mapped.familyScope,
            operation: mapped.operation,
            payload: mapped.payload,
            attemptCount: Int.max
        )
        var journal = FamilySyncMutationJournal()
        try journal.enqueue(maxedEntry)

        journal.recordFailure(
            mutationID: maxedEntry.mutationID,
            message: String(repeating: "x", count: 600)
        )

        let failedEntry = try XCTUnwrap(journal.entries.first)
        XCTAssertEqual(failedEntry.attemptCount, Int.max)
        XCTAssertEqual(failedEntry.lastError?.count, 500)
        XCTAssertEqual(failedEntry.lastError, String(repeating: "x", count: 500))
    }

    func testFailureForSupersededMutationDoesNotAffectCurrentEntry() throws {
        let familyID = UUID()
        let messageID = UUID()
        let original = try validMessageEntry(familyID: familyID, id: messageID, text: "Original")
        let current = try validMessageEntry(familyID: familyID, id: messageID, text: "Updated")
        var journal = FamilySyncMutationJournal()

        try journal.enqueue(original)
        try journal.enqueue(current)
        let beforeStaleFailure = journal

        journal.recordFailure(mutationID: original.mutationID, message: "Late network error")

        XCTAssertEqual(journal, beforeStaleFailure)
        XCTAssertEqual(journal.entries, [current])
        XCTAssertEqual(journal.entries.first?.attemptCount, 0)
        XCTAssertNil(journal.entries.first?.lastError)
    }

    func testCoalescedMutationMovesBehindInterveningRecords() throws {
        let familyID = UUID()
        let firstID = UUID()
        let secondID = UUID()
        let firstOriginal = try validMessageEntry(familyID: familyID, id: firstID, text: "First")
        let second = try validMessageEntry(familyID: familyID, id: secondID, text: "Second")
        let firstUpdated = try validMessageEntry(familyID: familyID, id: firstID, text: "First updated")
        var journal = FamilySyncMutationJournal()

        try journal.enqueue(firstOriginal)
        try journal.enqueue(second)
        try journal.enqueue(firstUpdated)

        XCTAssertEqual(journal.entries.map(\.recordName), [
            second.recordName,
            firstUpdated.recordName
        ])
        XCTAssertEqual(journal.entries.map(\.mutationID), [
            second.mutationID,
            firstUpdated.mutationID
        ])
    }

    func testAcknowledgementIsPersisted() throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = LocalFamilyStore(fileURL: url)
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let familyID = try XCTUnwrap(store.family?.id)
        let entry = try validMessageEntry(familyID: familyID)

        try store.enqueueSyncMutation(entry)
        try store.acknowledgeSyncMutation(entry.mutationID)

        let reopenedStore = LocalFamilyStore(fileURL: url)
        XCTAssertFalse(reopenedStore.syncJournal.entries.contains { $0.recordName == entry.recordName })
        XCTAssertEqual(reopenedStore.syncJournal.entries, store.syncJournal.entries)
    }


    func testAcknowledgingOneMutationPreservesOtherPendingEntries() throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = LocalFamilyStore(fileURL: url)
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let familyID = try XCTUnwrap(store.family?.id)
        let first = try validMessageEntry(familyID: familyID, id: UUID(), text: "First")
        let second = try validMessageEntry(familyID: familyID, id: UUID(), text: "Second")

        try store.enqueueSyncMutation(first)
        try store.enqueueSyncMutation(second)
        try store.acknowledgeSyncMutation(first.mutationID)

        let reopenedStore = LocalFamilyStore(fileURL: url)
        XCTAssertEqual(reopenedStore.syncJournal.entries, [second])
        XCTAssertFalse(reopenedStore.syncJournal.entries.contains {
            $0.mutationID == first.mutationID
        })
    }

    func testStaleAcknowledgementAndFailureCannotTouchSupersedingMutation() throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = LocalFamilyStore(fileURL: url)
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let familyID = try XCTUnwrap(store.family?.id)
        let messageID = UUID()
        let oldMutation = try validMessageEntry(familyID: familyID, id: messageID, text: "old")
        let newerMutation = try validMessageEntry(familyID: familyID, id: messageID, text: "new")
        let recordName = oldMutation.recordName

        try store.enqueueSyncMutation(oldMutation)
        try store.enqueueSyncMutation(newerMutation)
        XCTAssertEqual(store.syncJournal.entries.filter { $0.recordName == recordName }, [newerMutation])

        // A late response for the superseded request must not acknowledge or
        // attach retry metadata to the newer pending payload.
        try store.acknowledgeSyncMutation(oldMutation.mutationID)
        try store.recordSyncMutationFailure(oldMutation.mutationID, message: "Late failure")

        let reopenedStore = LocalFamilyStore(fileURL: url)
        let pending = try XCTUnwrap(reopenedStore.syncJournal.entries.first {
            $0.recordName == recordName
        })
        XCTAssertEqual(pending, newerMutation)
        XCTAssertEqual(pending.attemptCount, 0)
        XCTAssertNil(pending.lastError)
    }

    func testFailureMetadataIsPersisted() throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = LocalFamilyStore(fileURL: url)
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let familyID = try XCTUnwrap(store.family?.id)
        let entry = try validMessageEntry(familyID: familyID)

        try store.enqueueSyncMutation(entry)
        try store.recordSyncMutationFailure(entry.mutationID, message: "Temporary network failure")

        let reopenedStore = LocalFamilyStore(fileURL: url)
        let restoredEntry = try XCTUnwrap(reopenedStore.syncJournal.entries.first {
            $0.recordName == entry.recordName
        })
        XCTAssertEqual(restoredEntry.attemptCount, 1)
        XCTAssertEqual(restoredEntry.lastError, "Temporary network failure")
    }

    func testFailureMetadataTrimsAndBoundsPersistedErrorMessages() throws {
        let url = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = LocalFamilyStore(fileURL: url)
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        let familyID = try XCTUnwrap(store.family?.id)
        let entry = try validMessageEntry(familyID: familyID)
        try store.enqueueSyncMutation(entry)

        let oversizedMessage = "  " + String(repeating: "x", count: 600) + "  "
        try store.recordSyncMutationFailure(entry.mutationID, message: oversizedMessage)

        let reopenedStore = LocalFamilyStore(fileURL: url)
        let failedEntry = try XCTUnwrap(reopenedStore.syncJournal.entries.first {
            $0.mutationID == entry.mutationID
        })
        XCTAssertEqual(failedEntry.attemptCount, 1)
        XCTAssertEqual(failedEntry.lastError?.count, 500)
        XCTAssertEqual(failedEntry.lastError, String(repeating: "x", count: 500))

        try reopenedStore.recordSyncMutationFailure(entry.mutationID, message: "   ")
        let clearedStore = LocalFamilyStore(fileURL: url)
        let clearedEntry = try XCTUnwrap(clearedStore.syncJournal.entries.first {
            $0.mutationID == entry.mutationID
        })
        XCTAssertEqual(clearedEntry.attemptCount, 2)
        XCTAssertNil(clearedEntry.lastError)
    }

    func testFailureRetryCountSaturatesAtIntegerMaximum() throws {
        let familyID = UUID()
        let mapped = try validMessageEntry(familyID: familyID)
        let entry = FamilySyncJournalEntry(
            mutationID: mapped.mutationID,
            recordType: mapped.recordType,
            recordName: mapped.recordName,
            familyScope: mapped.familyScope,
            operation: mapped.operation,
            payload: mapped.payload,
            attemptCount: Int.max
        )
        var journal = FamilySyncMutationJournal()
        try journal.enqueue(entry)

        journal.recordFailure(mutationID: entry.mutationID, message: "Retry")

        let retained = try XCTUnwrap(journal.entries.first)
        XCTAssertEqual(retained.attemptCount, Int.max)
        XCTAssertEqual(retained.lastError, "Retry")
        XCTAssertNoThrow(try journal.validate(for: familyID))
    }

}
