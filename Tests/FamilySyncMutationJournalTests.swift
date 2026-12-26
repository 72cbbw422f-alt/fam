import XCTest
@testable import Familjen

final class FamilySyncMutationJournalTests: XCTestCase {
    private func entry(
        mutation: UUID = UUID(),
        record: String = "FamilyMessage-00000000-0000-0000-0000-000000000001",
        operation: FamilySyncJournalEntry.Operation = .upsert,
        payload: Data? = Data("{\"id\":\"00000000-0000-0000-0000-000000000001\",\"kind\":\"family\"}".utf8),
        scope: String = "00000000-0000-0000-0000-000000000001"
    ) -> FamilySyncJournalEntry {
        FamilySyncJournalEntry(
            mutationID: mutation,
            recordType: "FamilyMessage",
            recordName: record,
            familyScope: scope,
            operation: operation,
            payload: payload,
            enqueuedAt: Date(timeIntervalSince1970: 100)
        )
    }

    func testEnqueuePreservesDistinctRecordsInOrder() throws {
        var journal = FamilySyncMutationJournal()
        let first = entry()
        let second = entry(record: "FamilyMessage-00000000-0000-0000-0000-000000000002")

        try journal.enqueue(first)
        try journal.enqueue(second)

        XCTAssertEqual(journal.entries, [first, second])
    }

    func testNewPendingMutationCoalescesSameRecord() throws {
        var journal = FamilySyncMutationJournal()
        let old = entry()
        let newest = entry(operation: .upsert, payload: Data("new".utf8))

        try journal.enqueue(old)
        try journal.enqueue(newest)

        XCTAssertEqual(journal.entries, [newest])
    }

    func testCoalescedMutationMovesToTailToPreserveMutationOrder() throws {
        var journal = FamilySyncMutationJournal()
        let first = entry(record: "FamilyMessage-00000000-0000-0000-0000-000000000001")
        let middle = entry(record: "FamilyMessage-00000000-0000-0000-0000-000000000002")
        let newestFirst = entry(
            record: first.recordName,
            payload: Data("newest".utf8)
        )

        try journal.enqueue(first)
        try journal.enqueue(middle)
        try journal.enqueue(newestFirst)

        XCTAssertEqual(journal.entries, [middle, newestFirst])
    }

    func testDeleteCanBeQueuedWithoutPayload() throws {
        var journal = FamilySyncMutationJournal()
        let deletion = entry(operation: .delete, payload: nil)

        XCTAssertNoThrow(try journal.enqueue(deletion))
        XCTAssertEqual(journal.entries.first?.operation, .delete)
    }

    func testUpsertWithoutPayloadIsRejected() {
        var journal = FamilySyncMutationJournal()
        XCTAssertThrowsError(try journal.enqueue(entry(payload: nil)))
        XCTAssertEqual(journal.pendingCount, 0)
    }

    func testAcknowledgementRemovesOnlyMatchingMutation() throws {
        var journal = FamilySyncMutationJournal()
        let first = entry()
        let second = entry(record: "FamilyMessage-00000000-0000-0000-0000-000000000002")
        try journal.enqueue(first)
        try journal.enqueue(second)

        journal.acknowledge(mutationID: first.mutationID)

        XCTAssertEqual(journal.entries, [second])
    }

    func testFailureIncrementsAttemptAndBoundsErrorText() throws {
        var journal = FamilySyncMutationJournal()
        let pending = entry()
        try journal.enqueue(pending)

        journal.recordFailure(mutationID: pending.mutationID, message: String(repeating: "x", count: 600))

        XCTAssertEqual(journal.entries.first?.attemptCount, 1)
        XCTAssertEqual(journal.entries.first?.lastError?.count, 500)
    }

    func testEnqueueRejectsInvalidRetryMetadata() {
        var journal = FamilySyncMutationJournal()
        var negativeAttempts = entry()
        negativeAttempts.attemptCount = -1
        XCTAssertThrowsError(try journal.enqueue(negativeAttempts))

        var oversizedError = entry()
        oversizedError.lastError = String(repeating: "x", count: 501)
        XCTAssertThrowsError(try journal.enqueue(oversizedError))
        XCTAssertEqual(journal.pendingCount, 0)
    }

    func testPersistedJournalRejectsInvalidRetryMetadata() throws {
        var journal = FamilySyncMutationJournal()
        try journal.enqueue(entry())
        let validData = try JSONEncoder().encode(journal)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: validData) as? [String: Any]
        )
        var storedEntries = try XCTUnwrap(object["entries"] as? [[String: Any]])

        storedEntries[0]["attemptCount"] = -1
        object["entries"] = storedEntries
        let negativeAttemptsData = try JSONSerialization.data(withJSONObject: object)
        let negativeAttemptsJournal = try JSONDecoder().decode(
            FamilySyncMutationJournal.self, from: negativeAttemptsData
        )
        XCTAssertThrowsError(try negativeAttemptsJournal.validate(for: UUID()))

        storedEntries[0]["attemptCount"] = 0
        storedEntries[0]["lastError"] = String(repeating: "x", count: 501)
        object["entries"] = storedEntries
        let oversizedErrorData = try JSONSerialization.data(withJSONObject: object)
        let oversizedErrorJournal = try JSONDecoder().decode(
            FamilySyncMutationJournal.self, from: oversizedErrorData
        )
        XCTAssertThrowsError(try oversizedErrorJournal.validate(for: UUID()))
    }

    func testJournalRoundTripsThroughCodable() throws {
        var journal = FamilySyncMutationJournal()
        try journal.enqueue(entry())
        let data = try JSONEncoder().encode(journal)
        let decoded = try JSONDecoder().decode(FamilySyncMutationJournal.self, from: data)

        XCTAssertEqual(decoded, journal)
    }
    func testDeleteWithPayloadIsRejected() {
        var journal = FamilySyncMutationJournal()
        let invalidDelete = entry(operation: .delete, payload: Data("unexpected".utf8))

        XCTAssertThrowsError(try journal.enqueue(invalidDelete))
        XCTAssertEqual(journal.pendingCount, 0)
    }

    func testSameRecordIdentityCannotCrossFamilyScopes() throws {
        var journal = FamilySyncMutationJournal()
        let first = entry()
        let conflicting = entry(scope: "00000000-0000-0000-0000-000000000002")

        try journal.enqueue(first)

        XCTAssertThrowsError(try journal.enqueue(conflicting)) { error in
            XCTAssertEqual(error as? FamilySyncMutationJournal.JournalError, .recordIdentityScopeConflict)
        }
        XCTAssertEqual(journal.entries, [first])
    }

    func testDuplicateMutationIDCannotIdentifyTwoRecords() throws {
        var journal = FamilySyncMutationJournal()
        let sharedID = UUID()
        let first = entry(mutation: sharedID)
        let second = entry(
            mutation: sharedID,
            record: "FamilyMessage-00000000-0000-0000-0000-000000000002"
        )

        try journal.enqueue(first)

        XCTAssertThrowsError(try journal.enqueue(second)) { error in
            XCTAssertEqual(error as? FamilySyncMutationJournal.JournalError, .duplicateMutationID)
        }
        XCTAssertEqual(journal.entries, [first])
    }

    func testRecreatedRecordSupersedesPendingTombstone() throws {
        var journal = FamilySyncMutationJournal()
        let deletion = entry(operation: .delete, payload: nil)
        let recreation = entry(operation: .upsert, payload: Data("recreated".utf8))

        try journal.enqueue(deletion)
        try journal.enqueue(recreation)

        XCTAssertEqual(journal.entries, [recreation])
    }

    func testAcknowledgingSupersededMutationDoesNotRemoveNewerEntry() throws {
        var journal = FamilySyncMutationJournal()
        let inFlight = entry()
        let newer = entry(operation: .upsert, payload: Data("newer".utf8))

        try journal.enqueue(inFlight)
        try journal.enqueue(newer)
        journal.acknowledge(mutationID: inFlight.mutationID)

        XCTAssertEqual(journal.entries, [newer])
    }


    func testHealthRecordCannotBeEnqueuedInFamilyJournal() {
        let familyID = UUID()
        let healthRecordID = UUID()
        let healthEntry = FamilySyncJournalEntry(
            recordType: CloudKitRecordIdentity.RecordType.healthRecord,
            recordName: CloudKitRecordIdentity.recordName(
                type: CloudKitRecordIdentity.RecordType.healthRecord, id: healthRecordID
            ),
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .upsert,
            payload: Data("private health payload".utf8)
        )
        var journal = FamilySyncMutationJournal()

        XCTAssertThrowsError(try journal.enqueue(healthEntry)) { error in
            XCTAssertEqual(error as? FamilySyncMutationJournal.JournalError, .nonShareableRecordType)
        }
        XCTAssertEqual(journal.pendingCount, 0)
    }

    func testPersistedHealthRecordIsRejectedDuringJournalValidation() throws {
        let familyID = UUID()
        let validEntry = entry(scope: CloudKitRecordIdentity.familyScope(familyID))
        var journal = FamilySyncMutationJournal()
        try journal.enqueue(validEntry)
        let encoded = try JSONEncoder().encode(journal)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var storedEntries = try XCTUnwrap(object["entries"] as? [[String: Any]])
        storedEntries[0]["recordType"] = CloudKitRecordIdentity.RecordType.healthRecord
        storedEntries[0]["recordName"] = CloudKitRecordIdentity.recordName(
            type: CloudKitRecordIdentity.RecordType.healthRecord, id: UUID()
        )
        object["entries"] = storedEntries

        let tamperedData = try JSONSerialization.data(withJSONObject: object)
        let tamperedJournal = try JSONDecoder().decode(FamilySyncMutationJournal.self, from: tamperedData)

        XCTAssertThrowsError(try tamperedJournal.validate(for: familyID)) { error in
            XCTAssertEqual(error as? FamilySyncMutationJournal.JournalError, .nonShareableRecordType)
        }
    }

    func testJournalRejectsNonCanonicalFamilyScope() {
        let invalidEntry = FamilySyncJournalEntry(
            recordType: CloudKitRecordIdentity.RecordType.message,
            recordName: CloudKitRecordIdentity.recordName(
                type: CloudKitRecordIdentity.RecordType.message, id: UUID()
            ),
            familyScope: "family-a",
            operation: .upsert,
            payload: Data("{}".utf8)
        )
        var journal = FamilySyncMutationJournal()

        XCTAssertThrowsError(try journal.enqueue(invalidEntry)) { error in
            XCTAssertEqual(error as? FamilySyncMutationJournal.JournalError, .nonShareableRecordType)
        }
    }

    func testFamilyRecordIdentityMustMatchItsFamilyScope() throws {
        let familyID = UUID()
        let validEntry = FamilySyncJournalEntry(
            recordType: CloudKitRecordIdentity.RecordType.family,
            recordName: CloudKitRecordIdentity.recordName(
                type: CloudKitRecordIdentity.RecordType.family, id: familyID
            ),
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .upsert,
            payload: Data("{\"id\":\"\(familyID.uuidString)\"}".utf8)
        )
        var journal = FamilySyncMutationJournal()

        try journal.enqueue(validEntry)
        XCTAssertNoThrow(try journal.validate(for: familyID))

        let mismatched = FamilySyncJournalEntry(
            mutationID: UUID(),
            recordType: validEntry.recordType,
            recordName: CloudKitRecordIdentity.recordName(
                type: CloudKitRecordIdentity.RecordType.family, id: UUID()
            ),
            familyScope: validEntry.familyScope,
            operation: .upsert,
            payload: Data("{}".utf8)
        )
        XCTAssertThrowsError(try journal.enqueue(mismatched)) { error in
            XCTAssertEqual(error as? FamilySyncMutationJournal.JournalError, .nonShareableRecordType)
        }
    }

    func testPersistedUpsertPayloadMustMatchItsRecordID() throws {
        let familyID = UUID()
        let recordID = UUID()
        let entry = FamilySyncJournalEntry(
            recordType: CloudKitRecordIdentity.RecordType.message,
            recordName: CloudKitRecordIdentity.recordName(
                type: CloudKitRecordIdentity.RecordType.message, id: recordID
            ),
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .upsert,
            payload: Data("{\"id\":\"\(UUID().uuidString)\",\"kind\":\"family\"}".utf8)
        )
        var journal = FamilySyncMutationJournal()
        try journal.enqueue(entry)

        XCTAssertThrowsError(try journal.validate(for: familyID)) { error in
            XCTAssertEqual(error as? FamilySyncMutationJournal.JournalError, .payloadIdentityMismatch)
        }
    }

    func testPersistedMemberPayloadMustBelongToJournalFamily() throws {
        let familyID = UUID()
        let memberID = UUID()
        let otherFamilyID = UUID()
        let payload = Data("{\"id\":\"\(memberID.uuidString)\",\"family_id\":\"\(otherFamilyID.uuidString)\"}".utf8)
        let entry = FamilySyncJournalEntry(
            recordType: CloudKitRecordIdentity.RecordType.member,
            recordName: CloudKitRecordIdentity.recordName(
                type: CloudKitRecordIdentity.RecordType.member, id: memberID
            ),
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .upsert,
            payload: payload
        )
        var journal = FamilySyncMutationJournal()
        try journal.enqueue(entry)

        XCTAssertThrowsError(try journal.validate(for: familyID)) { error in
            XCTAssertEqual(error as? FamilySyncMutationJournal.JournalError, .payloadIdentityMismatch)
        }
    }

    func testOccurrencePayloadMustMatchSeriesIdentity() throws {
        let familyID = UUID()
        let seriesID = UUID()
        let occurrenceDate = Date(timeIntervalSince1970: 1_800_000_000)
        let recordName = CloudKitRecordIdentity.occurrenceRecordName(
            seriesID: seriesID,
            occurrenceDate: occurrenceDate,
            timeZoneIdentifier: "Europe/Stockholm"
        )
        let validPayload = Data("{\"seriesID\":\"\(seriesID.uuidString)\",\"occurrenceDate\":1800000000}".utf8)
        let validEntry = FamilySyncJournalEntry(
            recordType: CloudKitRecordIdentity.RecordType.occurrenceException,
            recordName: recordName,
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .upsert,
            payload: validPayload
        )
        var validJournal = FamilySyncMutationJournal()
        try validJournal.enqueue(validEntry)
        XCTAssertNoThrow(try validJournal.validate(for: familyID))

        let mismatchedPayload = Data("{\"seriesID\":\"\(UUID().uuidString)\",\"occurrenceDate\":1800000000}".utf8)
        let mismatchedEntry = FamilySyncJournalEntry(
            recordType: CloudKitRecordIdentity.RecordType.occurrenceException,
            recordName: recordName,
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .upsert,
            payload: mismatchedPayload
        )
        var mismatchedJournal = FamilySyncMutationJournal()
        try mismatchedJournal.enqueue(mismatchedEntry)
        XCTAssertThrowsError(try mismatchedJournal.validate(for: familyID)) { error in
            XCTAssertEqual(error as? FamilySyncMutationJournal.JournalError, .payloadIdentityMismatch)
        }
    }

    func testUUIDBackedRecordRejectsMismatchedRecordNamePrefix() {
        let familyID = UUID()
        let invalidEntry = FamilySyncJournalEntry(
            recordType: CloudKitRecordIdentity.RecordType.message,
            recordName: CloudKitRecordIdentity.recordName(
                type: CloudKitRecordIdentity.RecordType.healthRecord, id: UUID()
            ),
            familyScope: CloudKitRecordIdentity.familyScope(familyID),
            operation: .upsert,
            payload: Data("{}".utf8)
        )
        var journal = FamilySyncMutationJournal()

        XCTAssertThrowsError(try journal.enqueue(invalidEntry)) { error in
            XCTAssertEqual(error as? FamilySyncMutationJournal.JournalError, .nonShareableRecordType)
        }
    }

    func testFailureAtMaximumAttemptCountDoesNotOverflow() throws {
        var journal = FamilySyncMutationJournal()
        var pending = entry()
        pending.attemptCount = Int.max
        try journal.enqueue(pending)

        journal.recordFailure(mutationID: pending.mutationID, message: "retry failed")

        XCTAssertEqual(journal.entries.first?.attemptCount, Int.max)
        XCTAssertEqual(journal.entries.first?.lastError, "retry failed")
    }

    func testFailureForSupersededMutationDoesNotAlterNewerEntry() throws {
        var journal = FamilySyncMutationJournal()
        let old = entry()
        let newer = entry(payload: Data("newer".utf8))

        try journal.enqueue(old)
        try journal.enqueue(newer)
        journal.recordFailure(mutationID: old.mutationID, message: "late failure")

        XCTAssertEqual(journal.entries, [newer])
        XCTAssertEqual(journal.entries.first?.attemptCount, 0)
        XCTAssertNil(journal.entries.first?.lastError)
    }

    func testFailureForUnknownMutationIsANoOp() throws {
        var journal = FamilySyncMutationJournal()
        let pending = entry()
        try journal.enqueue(pending)

        journal.recordFailure(mutationID: UUID(), message: "unrelated failure")

        XCTAssertEqual(journal.entries, [pending])
    }
}
