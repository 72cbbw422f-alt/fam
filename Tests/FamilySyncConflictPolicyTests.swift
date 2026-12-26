import XCTest
@testable import Familjen

final class FamilySyncConflictPolicyTests: XCTestCase {
    private func version(
        at seconds: TimeInterval,
        mutation: String = "00000000-0000-0000-0000-000000000001",
        family: String = "00000000-0000-0000-0000-000000000001",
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

    func testSameMutationIDWithDifferentOperationIsRejected() {
        let existing = version(at: 10, operation: .delete)
        let incoming = version(at: 10, operation: .upsert)
        XCTAssertEqual(
            FamilySyncConflictPolicy.compare(existing: existing, incoming: incoming),
            .identityMismatch
        )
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
                incoming: version(at: 11, family: "00000000-0000-0000-0000-000000000002")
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

    func testNonCanonicalFamilyScopeIsRejected() {
        XCTAssertEqual(
            FamilySyncConflictPolicy.compare(
                existing: version(at: 10, family: "family-a"),
                incoming: version(at: 11, family: "family-a")
            ),
            .identityMismatch
        )
    }

    func testNonFiniteServerTimestampIsRejected() {
        let existing = version(at: 10)
        let incoming = FamilySyncVersion(
            recordType: existing.recordType,
            recordName: existing.recordName,
            familyScope: existing.familyScope,
            serverModifiedAt: Date(timeIntervalSince1970: .infinity),
            mutationID: UUID(),
            operation: .upsert
        )
        XCTAssertEqual(
            FamilySyncConflictPolicy.compare(existing: existing, incoming: incoming),
            .identityMismatch
        )
    }

    func testNonFiniteExistingServerTimestampIsRejected() {
        let incoming = version(at: 11)
        let existing = FamilySyncVersion(
            recordType: incoming.recordType,
            recordName: incoming.recordName,
            familyScope: incoming.familyScope,
            serverModifiedAt: Date(timeIntervalSince1970: .infinity),
            mutationID: UUID(),
            operation: .upsert
        )
        XCTAssertEqual(
            FamilySyncConflictPolicy.compare(existing: existing, incoming: incoming),
            .identityMismatch
        )
    }

    func testEmptyFamilyScopeIsRejected() {
        XCTAssertEqual(
            FamilySyncConflictPolicy.compare(
                existing: version(at: 10, family: "not-a-family-uuid"),
                incoming: version(at: 11, family: "")
            ),
            .identityMismatch
        )
    }
}
