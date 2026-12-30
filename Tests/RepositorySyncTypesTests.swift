import XCTest
@testable import Familjen

final class RepositorySyncTypesTests: XCTestCase {
    func testMutationReceiptPreservesStableOperationIDAndRevision() {
        let operationID = UUID()
        let receipt = RepositoryMutationReceipt(
            operationID: operationID,
            localRevision: 42,
            syncDisposition: .queued
        )

        XCTAssertEqual(receipt.operationID, operationID)
        XCTAssertEqual(receipt.localRevision, 42)
        XCTAssertEqual(receipt.syncDisposition, .queued)
    }

    func testRepositoryFailuresAreComparablePerOperation() {
        XCTAssertEqual(RepositoryFailure.permissionDenied, .permissionDenied)
        XCTAssertEqual(RepositoryFailure.validation("Title required"), .validation("Title required"))
        XCTAssertNotEqual(RepositoryFailure.unavailable, .conflict)
    }

    func testSyncStateDistinguishesLocalPendingAndRemoteConfirmation() {
        let syncDate = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertNotEqual(RepositorySyncState.localOnly, .pending)
        XCTAssertNotEqual(.pending, .syncing)
        XCTAssertEqual(.synchronized(lastSuccessfulSync: syncDate),
                       .synchronized(lastSuccessfulSync: syncDate))
        XCTAssertEqual(.failed(.unavailable), .failed(.unavailable))
    }

    func testOperationEnvelopeRoundTripsAndRetainsStableIdentity() throws {
        let operationID = UUID()
        let createdAt = Date(timeIntervalSince1970: 1_800_000_000)
        let envelope = RepositoryOperationEnvelope(
            operationID: operationID,
            familyID: UUID(),
            participantID: "cloudkit-participant-1",
            entityID: UUID(),
            entityType: "ShoppingItem",
            kind: .update,
            schemaVersion: 2,
            scope: .sharedFamily,
            baseChangeTag: "tag-17",
            createdAt: createdAt,
            attemptCount: 2,
            nextAttemptAt: createdAt.addingTimeInterval(30),
            status: .retryScheduled
        )

        let decoded = try JSONDecoder().decode(
            RepositoryOperationEnvelope.self,
            from: JSONEncoder().encode(envelope)
        )

        XCTAssertEqual(decoded, envelope)
        XCTAssertEqual(decoded.operationID, operationID)
        XCTAssertEqual(decoded.status, .retryScheduled)
    }

    func testPrivateAndDeviceLocalScopesRemainExplicit() {
        XCTAssertNotEqual(RepositoryDataScope.participantPrivate, .sharedFamily)
        XCTAssertNotEqual(RepositoryDataScope.deviceLocal, .sharedFamily)
    }

    func testCursorAndConflictMetadataRoundTripWithoutRecordPayload() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_100)
        let cursor = RepositoryRemoteChangeCursor(value: "opaque-token", savedAt: date)
        let conflict = RepositoryConflictMetadata(
            entityID: UUID(),
            baseChangeTag: "old-tag",
            currentServerChangeTag: "new-tag",
            detectedAt: date
        )

        XCTAssertEqual(
            try JSONDecoder().decode(RepositoryRemoteChangeCursor.self,
                                     from: JSONEncoder().encode(cursor)),
            cursor
        )
        XCTAssertEqual(
            try JSONDecoder().decode(RepositoryConflictMetadata.self,
                                     from: JSONEncoder().encode(conflict)),
            conflict
        )
    }

    func testOutboxLifecycleTracksRetryAndAcknowledgement() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var envelope = RepositoryOperationEnvelope(
            operationID: UUID(),
            familyID: UUID(),
            participantID: "participant",
            entityID: UUID(),
            entityType: "ShoppingItem",
            kind: .update,
            schemaVersion: 1,
            scope: .sharedFamily,
            createdAt: now
        )

        try envelope.markInFlight()
        XCTAssertEqual(envelope.status, .inFlight)
        try envelope.scheduleRetry(at: now.addingTimeInterval(60))
        XCTAssertEqual(envelope.status, .retryScheduled)
        XCTAssertEqual(envelope.attemptCount, 1)
        XCTAssertEqual(envelope.nextAttemptAt, now.addingTimeInterval(60))

        try envelope.markInFlight()
        try envelope.acknowledge()
        XCTAssertEqual(envelope.status, .acknowledged)
        XCTAssertNil(envelope.nextAttemptAt)
    }

    func testOutboxRejectsAcknowledgementBeforeDelivery() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var envelope = RepositoryOperationEnvelope(
            operationID: UUID(),
            familyID: UUID(),
            participantID: "participant",
            entityID: UUID(),
            entityType: "ShoppingItem",
            kind: .delete,
            schemaVersion: 1,
            scope: .sharedFamily,
            createdAt: now
        )

        XCTAssertThrowsError(try envelope.acknowledge()) { error in
            XCTAssertEqual(
                error as? RepositoryOutboxTransitionFailure,
                .invalidTransition(from: .pending, to: .acknowledged)
            )
        }
        XCTAssertEqual(envelope.status, .pending)
    }

    func testOutboxStorePersistsAndDeduplicatesStableOperationID() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("outbox.json")
        let operation = RepositoryOperationEnvelope(
            operationID: UUID(),
            familyID: UUID(),
            participantID: "participant-a",
            entityID: UUID(),
            entityType: "ShoppingItem",
            kind: .create,
            schemaVersion: 1,
            scope: .sharedFamily,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        let store = try RepositoryOutboxStore(fileURL: fileURL)
        try await store.enqueue(operation)
        try await store.enqueue(operation)

        _ = try await store.claimNext(
            familyID: operation.familyID,
            participantID: operation.participantID,
            at: operation.createdAt
        )
        // A retry/replay of the original enqueue must not collide merely
        // because the stored delivery status has advanced to in-flight.
        try await store.enqueue(operation)

        let reloaded = try RepositoryOutboxStore(fileURL: fileURL)
        let operations = await reloaded.allOperations()
        XCTAssertEqual(operations.count, 1)
        XCTAssertEqual(operations.first?.operationID, operation.operationID)
        XCTAssertEqual(operations.first?.status, .inFlight)
    }

    func testOutboxStoreClaimsOnlyForMatchingParticipantAndFamily() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("outbox.json")
        let familyID = UUID()
        let createdAt = Date(timeIntervalSince1970: 1_800_000_000)
        let operation = RepositoryOperationEnvelope(
            operationID: UUID(),
            familyID: familyID,
            participantID: "participant-a",
            entityID: UUID(),
            entityType: "ShoppingItem",
            kind: .update,
            schemaVersion: 1,
            scope: .sharedFamily,
            createdAt: createdAt
        )
        let store = try RepositoryOutboxStore(fileURL: fileURL)
        try await store.enqueue(operation)

        let wrongParticipant = try await store.claimNext(
            familyID: familyID,
            participantID: "participant-b",
            at: createdAt
        )
        XCTAssertNil(wrongParticipant)

        let claimed = try await store.claimNext(
            familyID: familyID,
            participantID: "participant-a",
            at: createdAt
        )
        XCTAssertEqual(claimed?.operationID, operation.operationID)
        XCTAssertEqual(claimed?.status, .inFlight)
        let secondClaim = try await store.claimNext(
            familyID: familyID,
            participantID: "participant-a",
            at: createdAt
        )
        XCTAssertNil(secondClaim)
    }

    func testOutboxStoreRecoversInterruptedInFlightOperationAfterRestart() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("outbox.json")
        let familyID = UUID()
        let createdAt = Date(timeIntervalSince1970: 1_800_000_000)
        let operation = RepositoryOperationEnvelope(
            operationID: UUID(),
            familyID: familyID,
            participantID: "participant-a",
            entityID: UUID(),
            entityType: "ShoppingItem",
            kind: .delete,
            schemaVersion: 1,
            scope: .sharedFamily,
            createdAt: createdAt
        )
        let store = try RepositoryOutboxStore(fileURL: fileURL)
        try await store.enqueue(operation)
        _ = try await store.claimNext(
            familyID: familyID,
            participantID: "participant-a",
            at: createdAt
        )

        let restarted = try RepositoryOutboxStore(fileURL: fileURL)
        let recovered = try await restarted.claimNext(
            familyID: familyID,
            participantID: "participant-a",
            at: createdAt
        )
        XCTAssertEqual(recovered?.operationID, operation.operationID)
        XCTAssertEqual(recovered?.status, .inFlight)
    }

    func testPayloadReferenceVerifiesExactBytesAndRetainsPrivacyScope() throws {
        let payload = Data("{\"title\":\"Milk\"}".utf8)
        let reference = RepositoryPayloadReference(
            storageKey: "payload/shopping-item-1",
            scope: .sharedFamily,
            schemaVersion: 1,
            data: payload
        )
        XCTAssertTrue(reference.hasValidMetadata)
        XCTAssertTrue(reference.verifies(payload))
        XCTAssertFalse(reference.verifies(Data("{\"title\":\"Bread\"}".utf8)))

        let decoded = try JSONDecoder().decode(
            RepositoryPayloadReference.self,
            from: JSONEncoder().encode(reference)
        )
        XCTAssertEqual(decoded, reference)
        XCTAssertEqual(decoded.scope, .sharedFamily)
    }

    func testOutboxRejectsPayloadReferenceWithDifferentPrivacyScope() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let payload = Data("private health content".utf8)
        let reference = RepositoryPayloadReference(
            storageKey: "payload/private-record",
            scope: .participantPrivate,
            schemaVersion: 1,
            data: payload
        )
        let operation = RepositoryOperationEnvelope(
            operationID: UUID(),
            familyID: UUID(),
            participantID: "participant-a",
            entityID: UUID(),
            entityType: "HealthRecord",
            kind: .create,
            schemaVersion: 1,
            scope: .sharedFamily,
            payloadReference: reference,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let store = try RepositoryOutboxStore(
            fileURL: directory.appendingPathComponent("outbox.json")
        )

        do {
            try await store.enqueue(operation)
            XCTFail("Expected mismatched payload scope to be rejected")
        } catch {
            XCTAssertEqual(error as? RepositoryOutboxStoreFailure, .invalidPayloadReference)
        }
        let storedOperations = await store.allOperations()
        XCTAssertTrue(storedOperations.isEmpty)
    }
}
