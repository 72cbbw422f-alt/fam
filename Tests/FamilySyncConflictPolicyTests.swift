import XCTest
@testable import Familjen

final class FamilySyncConflictPolicyTests: XCTestCase {
    private func version(
        at seconds: TimeInterval,
        mutation: String = "00000000-0000-0000-0000-000000000001",
        family: String = "family-a",
        record: String = "FamilyMessage-00000000-0000-0000-0000-000000000001",
        type: String = "FamilyMessage",
        operation: FamilySyncVersion.Operation = .upsert
    ) -> FamilySyncVersion {
        FamilySyncVersion(
            recordType: type,
            recordName: record,
            familyScope: family,
            serverModifiedAt: Date(timeIntervalSince1970: seconds),
            mutationID: UUID(uuidString: mutation)!,
            operation: operation
        )
    }

    func testNewerIncomingVersionIsAccepted() {
        XCTAssertEqual(
            FamilySyncConflictPolicy.compare(existing: version(at: 10), incoming: version(at: 11)),
            .acceptIncoming
        )
    }

    func testOlderIncomingVersionIsKeptOut() {
        XCTAssertEqual(
            FamilySyncConflictPolicy.compare(existing: version(at: 11), incoming: version(at: 10)),
            .keepExisting
        )
    }

    func testSameMutationIsIdempotent() {
        let same = version(at: 10)
        XCTAssertEqual(FamilySyncConflictPolicy.compare(existing: same, incoming: same), .alreadyApplied)
    }

    func testEqualTimestampDifferentMutationsRequireConflictResolution() {
        let existing = version(at: 10)
        let incoming = version(
            at: 10,
            mutation: "00000000-0000-0000-0000-000000000002"
        )
        XCTAssertEqual(
            FamilySyncConflictPolicy.compare(existing: existing, incoming: incoming),
            .concurrentConflict
        )
    }

    func testEqualTimestampDeleteVersusUpdateIsNotSilentlyResolved() {
        let existing = version(at: 10, operation: .delete)
        let incoming = version(
            at: 10,
            mutation: "00000000-0000-0000-0000-000000000002",
            operation: .upsert
        )
        XCTAssertEqual(
            FamilySyncConflictPolicy.compare(existing: existing, incoming: incoming),
            .concurrentConflict
        )
    }

    func testDifferentFamilyScopeIsRejected() {
        XCTAssertEqual(
            FamilySyncConflictPolicy.compare(
                existing: version(at: 10),
                incoming: version(at: 11, family: "family-b")
            ),
            .identityMismatch
        )
    }

    func testDifferentRecordIdentityIsRejected() {
        XCTAssertEqual(
            FamilySyncConflictPolicy.compare(
                existing: version(at: 10),
                incoming: version(
                    at: 11,
                    record: "FamilyMessage-00000000-0000-0000-0000-000000000002"
                )
            ),
            .identityMismatch
        )
    }

    func testEmptyFamilyScopeIsRejected() {
        XCTAssertEqual(
            FamilySyncConflictPolicy.compare(
                existing: version(at: 10, family: ""),
                incoming: version(at: 11, family: "")
            ),
            .identityMismatch
        )
    }
}
