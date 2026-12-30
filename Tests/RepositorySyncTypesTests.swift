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
}
