import CloudKit
import Foundation

/// A versioned, family-scoped envelope for Codable domain records.
///
/// The envelope stores the domain payload as data while retaining the logical
/// entity type as a queryable field. This separates the stable CloudKit
/// envelope type from the app's domain record types.
enum CloudKitPayloadCodec {
    static let recordType = "FamilyPayload"
    static let entityTypeField = "entityType"
    static let payloadField = "payload"
    static let familyScopeField = "familyScope"
    static let schemaVersionField = "schemaVersion"
    static let updatedAtField = "updatedAt"
    static let currentSchemaVersion = 1

    enum CodecError: Error, Equatable {
        case invalidRecordIdentity
        case entityTypeMismatch
        case familyScopeMismatch
        case missingUpdatedAt
        case missingPayload
        case unsupportedSchemaVersion(Int)
        case malformedPayload
    }

    static func makeRecord<Value: Encodable>(
        value: Value,
        identity: CloudKitRecordKey,
        updatedAt: Date = .now,
        encoder: JSONEncoder = JSONEncoder()
    ) throws -> CKRecord {
        guard isValidRecordName(identity.recordName, entityType: identity.recordType) else {
            throw CodecError.invalidRecordIdentity
        }
        guard let familyID = UUID(uuidString: identity.familyScope),
              identity.familyScope == familyID.uuidString.lowercased() else {
            throw CodecError.familyScopeMismatch
        }
        guard updatedAt.timeIntervalSince1970.isFinite else {
            throw CodecError.missingUpdatedAt
        }

        let recordID = CKRecord.ID(recordName: identity.recordName)
        let record = CKRecord(recordType: recordType, recordID: recordID)
        record[entityTypeField] = identity.recordType as CKRecordValue
        record[familyScopeField] = identity.familyScope as CKRecordValue
        record[schemaVersionField] = currentSchemaVersion as CKRecordValue
        record[updatedAtField] = updatedAt as CKRecordValue
        record[payloadField] = try encoder.encode(value) as CKRecordValue
        return record
    }

    static func decode<Value: Decodable>(
        _ type: Value.Type,
        from record: CKRecord,
        expectedFamilyScope: String,
        expectedEntityType: String? = nil,
        decoder: JSONDecoder = JSONDecoder()
    ) throws -> Value {
        guard record.recordType == recordType,
              !record.recordID.recordName.isEmpty else {
            throw CodecError.invalidRecordIdentity
        }

        guard let entityType = record[entityTypeField] as? String,
              !entityType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CodecError.invalidRecordIdentity
        }
        guard isValidRecordName(record.recordID.recordName, entityType: entityType) else {
            throw CodecError.invalidRecordIdentity
        }
        if let expectedEntityType, entityType != expectedEntityType {
            throw CodecError.entityTypeMismatch
        }

        guard let expectedFamilyID = UUID(uuidString: expectedFamilyScope),
              expectedFamilyScope == expectedFamilyID.uuidString.lowercased(),
              let familyScope = record[familyScopeField] as? String,
              let storedFamilyID = UUID(uuidString: familyScope),
              familyScope == storedFamilyID.uuidString.lowercased(),
              familyScope == expectedFamilyScope else {
            throw CodecError.familyScopeMismatch
        }

        guard let updatedAt = record[updatedAtField] as? Date,
              updatedAt.timeIntervalSince1970.isFinite else {
            throw CodecError.missingUpdatedAt
        }

        guard let version = record[schemaVersionField] as? Int else {
            throw CodecError.unsupportedSchemaVersion(0)
        }
        guard version == currentSchemaVersion else {
            throw CodecError.unsupportedSchemaVersion(version)
        }

        guard let payload = record[payloadField] as? Data else {
            throw CodecError.missingPayload
        }

        do {
            return try decoder.decode(type, from: payload)
        } catch {
            throw CodecError.malformedPayload
        }
    }

    /// UUID-backed domain records must use the exact canonical identity format.
    /// This prevents accepting a correctly prefixed but malformed or unstable ID.
    private static func isValidRecordName(_ recordName: String, entityType: String) -> Bool {
        guard !entityType.isEmpty,
              recordName.hasPrefix("\(entityType)-") else { return false }
        let identifier = String(recordName.dropFirst(entityType.count + 1))
        guard let uuid = UUID(uuidString: identifier) else { return false }
        return uuid.uuidString.lowercased() == identifier
    }
}
