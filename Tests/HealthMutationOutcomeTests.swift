import XCTest
@testable import Familjen

@MainActor
final class HealthMutationOutcomeTests: XCTestCase {
    private func makeStore() throws -> (LocalFamilyStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenHealthOutcomeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json")), directory)
    }

    func testInvalidHealthRecordReturnsValidationFailure() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let invalid = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Ogiltig plats", startsAt: .now, latitude: 120, longitude: 17
        )

        let result = store.saveHealthRecord(invalid)

        guard case .failure(.validation) = result else {
            return XCTFail("Invalid coordinates must return a validation failure.")
        }
        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertTrue(store.items.isEmpty)
    }

    func testFailedHealthRecordSaveRollsBackRecordAndLinkedCalendarItem() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let fileURL = directory.appendingPathComponent("snapshot.json")
        try FileManager.default.removeItem(at: fileURL)
        try FileManager.default.createDirectory(at: fileURL, withIntermediateDirectories: false)
        let record = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "Besök", startsAt: .now
        )

        let result = store.saveHealthRecord(record)

        guard case .failure(.persistence) = result else {
            return XCTFail("A failed disk write must return a persistence failure.")
        }
        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertTrue(store.items.isEmpty)
    }

    func testMissingHealthRecordDeleteIsSuccessfulNoOp() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Ägare")

        let result = store.deleteHealthRecord(UUID())

        guard case .success(let changed) = result else {
            return XCTFail("Deleting a missing record should be a successful no-op.")
        }
        XCTAssertFalse(changed)
        XCTAssertNil(store.persistenceError)
    }

    func testFamilyStoreSurfacesHealthValidationFailure() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        let member = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family?.id)
        let facade = FamilyStore(repository: store)
        let invalid = HealthRecord(
            familyID: familyID, memberID: member.id, type: .appointment,
            title: "   ", startsAt: .now
        )

        let result = facade.saveHealthRecord(invalid)

        guard case .failure(.validation) = result else {
            return XCTFail("The facade must preserve the operation-specific failure.")
        }
        XCTAssertEqual(facade.lastMutationError, "Ange en rubrik på 1–160 tecken.")
        XCTAssertTrue(facade.healthRecords.isEmpty)
    }
}
