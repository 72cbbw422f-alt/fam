import CloudKit
import XCTest
@testable import Familjen

final class CloudKitPayloadCodecTests: XCTestCase {
    private struct SamplePayload: Codable, Equatable {
        let title: String
        let isComplete: Bool
    }

    func testPayloadRoundTripsWithFamilyScopeAndEntityType() throws {
        let familyID = UUID()
        let key = CloudKitRecordIdentity.identity(
            type: CloudKitRecordIdentity.RecordType.message,
            id: UUID(),
            familyID: familyID
        )
        let original = SamplePayload(title: "Handla mjölk", isComplete: false)
        let record = try CloudKitPayloadCodec.makeRecord(value: original, identity: key)

        let decoded = try CloudKitPayloadCodec.decode(
            SamplePayload.self,
            from: record,
            expectedFamilyScope: CloudKitRecordIdentity.familyScope(familyID),
            expectedEntityType: CloudKitRecordIdentity.RecordType.message
        )

        XCTAssertEqual(decoded, original)
        XCTAssertEqual(record.recordID.recordName, key.recordName)
        XCTAssertEqual(
            record[CloudKitPayloadCodec.entityTypeField] as? String,
            CloudKitRecordIdentity.RecordType.message
        )
    }

    func testDecodeRejectsNonCanonicalUUIDRecordName() throws {
        let key = CloudKitRecordIdentity.identity(
            type: CloudKitRecordIdentity.RecordType.message,
            id: UUID(),
            familyID: UUID()
        )
        let record = try CloudKitPayloadCodec.makeRecord(
            value: SamplePayload(title: "Ogiltigt ID", isComplete: false),
            identity: key
        )
        record[CloudKitPayloadCodec.entityTypeField] =
            CloudKitRecordIdentity.RecordType.message as CKRecordValue
        let malformedID = CKRecord.ID(recordName: "FamilyMessage-not-a-uuid")
        let malformedRecord = CKRecord(recordType: CloudKitPayloadCodec.recordType, recordID: malformedID)
        for key in record.allKeys() {
            malformedRecord[key] = record[key]
        }

        XCTAssertThrowsError(
            try CloudKitPayloadCodec.decode(
                SamplePayload.self,
                from: malformedRecord,
                expectedFamilyScope: key.familyScope
            )
        ) { error in
            XCTAssertEqual(error as? CloudKitPayloadCodec.CodecError, .invalidRecordIdentity)
        }
    }

    func testDecodeRejectsEntityTypeThatDoesNotMatchRecordName() throws {
        let key = CloudKitRecordIdentity.identity(
            type: CloudKitRecordIdentity.RecordType.message,
            id: UUID(),
            familyID: UUID()
        )
        let record = try CloudKitPayloadCodec.makeRecord(
            value: SamplePayload(title: "Manipulerad identitet", isComplete: false),
            identity: key
        )
        record[CloudKitPayloadCodec.entityTypeField] =
            CloudKitRecordIdentity.RecordType.calendarItem as CKRecordValue

        XCTAssertThrowsError(
            try CloudKitPayloadCodec.decode(
                SamplePayload.self,
                from: record,
                expectedFamilyScope: key.familyScope
            )
        ) { error in
            XCTAssertEqual(error as? CloudKitPayloadCodec.CodecError, .invalidRecordIdentity)
        }
    }

    func testDecodeRejectsWhitespaceOnlyEntityType() throws {
        let identifier = UUID()
        let recordName = "   -\(identifier.uuidString.lowercased())"
        let record = CKRecord(
            recordType: CloudKitPayloadCodec.recordType,
            recordID: CKRecord.ID(recordName: recordName)
        )
        record[CloudKitPayloadCodec.entityTypeField] = "   " as CKRecordValue
        record[CloudKitPayloadCodec.familyScopeField] = UUID().uuidString.lowercased() as CKRecordValue
        record[CloudKitPayloadCodec.schemaVersionField] = CloudKitPayloadCodec.currentSchemaVersion as CKRecordValue
        record[CloudKitPayloadCodec.updatedAtField] = Date() as CKRecordValue
        record[CloudKitPayloadCodec.payloadField] = Data("{}".utf8) as CKRecordValue

        XCTAssertThrowsError(
            try CloudKitPayloadCodec.decode(
                SamplePayload.self,
                from: record,
                expectedFamilyScope: record[CloudKitPayloadCodec.familyScopeField] as! String
            )
        ) { error in
            XCTAssertEqual(error as? CloudKitPayloadCodec.CodecError, .invalidRecordIdentity)
        }
    }

    func testDecodeRejectsDifferentEntityType() throws {
        let key = CloudKitRecordIdentity.identity(
            type: CloudKitRecordIdentity.RecordType.message,
            id: UUID(),
            familyID: UUID()
        )
        let record = try CloudKitPayloadCodec.makeRecord(
            value: SamplePayload(title: "Fel typ", isComplete: false),
            identity: key
        )

        XCTAssertThrowsError(
            try CloudKitPayloadCodec.decode(
                SamplePayload.self,
                from: record,
                expectedFamilyScope: key.familyScope,
                expectedEntityType: CloudKitRecordIdentity.RecordType.calendarItem
            )
        ) { error in
            XCTAssertEqual(error as? CloudKitPayloadCodec.CodecError, .entityTypeMismatch)
        }
    }

    func testDecodeRejectsDifferentFamilyScope() throws {
        let key = CloudKitRecordIdentity.identity(
            type: CloudKitRecordIdentity.RecordType.message,
            id: UUID(),
            familyID: UUID()
        )
        let record = try CloudKitPayloadCodec.makeRecord(
            value: SamplePayload(title: "Privat", isComplete: false),
            identity: key
        )

        XCTAssertThrowsError(
            try CloudKitPayloadCodec.decode(
                SamplePayload.self,
                from: record,
                expectedFamilyScope: UUID().uuidString.lowercased()
            )
        ) { error in
            XCTAssertEqual(error as? CloudKitPayloadCodec.CodecError, .familyScopeMismatch)
        }
    }

    func testDecodeRejectsNonCanonicalExpectedFamilyScope() throws {
        let key = CloudKitRecordIdentity.identity(
            type: CloudKitRecordIdentity.RecordType.message,
            id: UUID(),
            familyID: UUID()
        )
        let record = try CloudKitPayloadCodec.makeRecord(
            value: SamplePayload(title: "Invalid expected scope", isComplete: false),
            identity: key
        )

        XCTAssertThrowsError(
            try CloudKitPayloadCodec.decode(
                SamplePayload.self,
                from: record,
                expectedFamilyScope: "not-a-family-uuid"
            )
        ) { error in
            XCTAssertEqual(error as? CloudKitPayloadCodec.CodecError, .familyScopeMismatch)
        }
    }

    func testDecodeRejectsNonCanonicalStoredFamilyScope() throws {
        let key = CloudKitRecordIdentity.identity(
            type: CloudKitRecordIdentity.RecordType.message,
            id: UUID(),
            familyID: UUID()
        )
        let record = try CloudKitPayloadCodec.makeRecord(
            value: SamplePayload(title: "Invalid stored scope", isComplete: false),
            identity: key
        )
        record[CloudKitPayloadCodec.familyScopeField] = "not-a-family-uuid" as CKRecordValue

        XCTAssertThrowsError(
            try CloudKitPayloadCodec.decode(
                SamplePayload.self,
                from: record,
                expectedFamilyScope: key.familyScope
            )
        ) { error in
            XCTAssertEqual(error as? CloudKitPayloadCodec.CodecError, .familyScopeMismatch)
        }
    }

    func testDecodeRejectsMissingUpdateTimestamp() throws {
        let key = CloudKitRecordIdentity.identity(
            type: CloudKitRecordIdentity.RecordType.message,
            id: UUID(),
            familyID: UUID()
        )
        let record = try CloudKitPayloadCodec.makeRecord(
            value: SamplePayload(title: "Saknar tid", isComplete: false),
            identity: key
        )
        record[CloudKitPayloadCodec.updatedAtField] = nil

        XCTAssertThrowsError(
            try CloudKitPayloadCodec.decode(
                SamplePayload.self,
                from: record,
                expectedFamilyScope: key.familyScope
            )
        ) { error in
            XCTAssertEqual(error as? CloudKitPayloadCodec.CodecError, .missingUpdatedAt)
        }
    }

    func testMakeRecordRejectsNonFiniteUpdateTimestamp() throws {
        let key = CloudKitRecordIdentity.identity(
            type: CloudKitRecordIdentity.RecordType.message,
            id: UUID(),
            familyID: UUID()
        )

        XCTAssertThrowsError(
            try CloudKitPayloadCodec.makeRecord(
                value: SamplePayload(title: "Invalid timestamp", isComplete: false),
                identity: key,
                updatedAt: Date(timeIntervalSince1970: .infinity)
            )
        ) { error in
            XCTAssertEqual(error as? CloudKitPayloadCodec.CodecError, .missingUpdatedAt)
        }
    }

    func testMakeRecordRejectsNonCanonicalFamilyScope() throws {
        let key = CloudKitRecordKey(
            recordType: CloudKitRecordIdentity.RecordType.message,
            recordName: CloudKitRecordIdentity.recordName(
                type: CloudKitRecordIdentity.RecordType.message, id: UUID()
            ),
            familyScope: "not-a-family-uuid"
        )

        XCTAssertThrowsError(
            try CloudKitPayloadCodec.makeRecord(
                value: SamplePayload(title: "Invalid scope", isComplete: false),
                identity: key
            )
        ) { error in
            XCTAssertEqual(error as? CloudKitPayloadCodec.CodecError, .familyScopeMismatch)
        }
    }

    func testDecodeRejectsUnknownSchemaVersion() throws {
        let key = CloudKitRecordIdentity.identity(
            type: CloudKitRecordIdentity.RecordType.message,
            id: UUID(),
            familyID: UUID()
        )
        let record = try CloudKitPayloadCodec.makeRecord(
            value: SamplePayload(title: "Version", isComplete: true),
            identity: key
        )
        record[CloudKitPayloadCodec.schemaVersionField] = 99 as CKRecordValue

        XCTAssertThrowsError(
            try CloudKitPayloadCodec.decode(
                SamplePayload.self,
                from: record,
                expectedFamilyScope: key.familyScope
            )
        ) { error in
            XCTAssertEqual(error as? CloudKitPayloadCodec.CodecError, .unsupportedSchemaVersion(99))
        }
    }
}
