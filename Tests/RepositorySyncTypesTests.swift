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
}
