import CryptoKit
import Foundation

/// A failure returned by one repository command. Unlike the legacy shared
/// persistenceError property, this value belongs to the operation that failed.
enum RepositoryFailure: Error, Equatable, Sendable {
    case notConfigured
    case permissionDenied
    case unavailable
    case conflict
    case validation(String)
    case persistence(String)
    case unknown(String)
}

/// Describes how far a locally accepted mutation has progressed.
enum RepositorySyncDisposition: Equatable, Sendable {
    /// The repository is intentionally operating without a remote provider.
    case localOnly
    /// The mutation is persisted locally and waiting for remote delivery.
    case queued
    /// The remote provider has confirmed the mutation.
    case synchronized
}

/// Receipt for a single successful repository mutation.
struct RepositoryMutationReceipt: Equatable, Sendable {
    /// Created once for a logical mutation and reused for all delivery retries.
    let operationID: UUID
    /// Monotonically increasing local revision assigned after local persistence.
    let localRevision: Int64
    let syncDisposition: RepositorySyncDisposition

    init(
        operationID: UUID = UUID(),
        localRevision: Int64,
        syncDisposition: RepositorySyncDisposition
    ) {
        self.operationID = operationID
        self.localRevision = localRevision
        self.syncDisposition = syncDisposition
    }
}

/// User-visible synchronization state for the current repository snapshot.
enum RepositorySyncState: Equatable, Sendable {
    case localOnly
    case pending
    case syncing
    case synchronized(lastSuccessfulSync: Date)
    case failed(RepositoryFailure)
}


/// The operation's intended storage boundary. Unknown data must never be
/// promoted to shared-family scope by a default value.
enum RepositoryDataScope: String, Codable, Equatable, Sendable {
    case sharedFamily
    case participantPrivate
    case deviceLocal
}

/// A durable operation kind. Deletes remain explicit operations until acked.
enum RepositoryOperationKind: String, Codable, Equatable, Sendable {
    case create
    case update
    case delete
}

/// Persisted delivery lifecycle for a single logical mutation.
enum RepositoryOutboxStatus: String, Codable, Equatable, Sendable {
    case pending
    case inFlight
    case acknowledged
    case retryScheduled
    case terminalFailure
}

/// Invalid lifecycle transitions are rejected rather than silently rewritten.
enum RepositoryOutboxTransitionFailure: Error, Equatable, Sendable {
    case invalidTransition(from: RepositoryOutboxStatus, to: RepositoryOutboxStatus)
}

/// Immutable pointer and integrity metadata for an opaque locally stored payload.
/// The payload itself remains in a separate scope-aware store.
struct RepositoryPayloadReference: Codable, Equatable, Sendable {
    let storageKey: String
    let scope: RepositoryDataScope
    let schemaVersion: Int
    let byteCount: Int
    let sha256: String

    init(storageKey: String, scope: RepositoryDataScope, schemaVersion: Int, data: Data) {
        self.storageKey = storageKey
        self.scope = scope
        self.schemaVersion = schemaVersion
        self.byteCount = data.count
        self.sha256 = SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    var hasValidMetadata: Bool {
        !storageKey.isEmpty &&
        schemaVersion > 0 &&
        byteCount >= 0 &&
        sha256.count == 64 &&
        sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func verifies(_ data: Data) -> Bool {
        guard data.count == byteCount else { return false }
        let digest = SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
        return digest == sha256
    }
}

/// Metadata-only envelope for a queued command. Payload bytes are deliberately
/// excluded: a storage adapter must resolve and validate a payload in the
/// envelope's declared privacy scope before delivery.
struct RepositoryOperationEnvelope: Codable, Equatable, Sendable {
    let operationID: UUID
    let familyID: UUID
    let participantID: String
    let entityID: UUID
    let entityType: String
    let kind: RepositoryOperationKind
    let schemaVersion: Int
    let scope: RepositoryDataScope
    let payloadReference: RepositoryPayloadReference?
    let baseChangeTag: String?
    let createdAt: Date
    var attemptCount: Int
    var nextAttemptAt: Date?
    var status: RepositoryOutboxStatus

    init(
        operationID: UUID,
        familyID: UUID,
        participantID: String,
        entityID: UUID,
        entityType: String,
        kind: RepositoryOperationKind,
        schemaVersion: Int,
        scope: RepositoryDataScope,
        payloadReference: RepositoryPayloadReference? = nil,
        baseChangeTag: String? = nil,
        createdAt: Date,
        attemptCount: Int = 0,
        nextAttemptAt: Date? = nil,
        status: RepositoryOutboxStatus = .pending
    ) {
        self.operationID = operationID
        self.familyID = familyID
        self.participantID = participantID
        self.entityID = entityID
        self.entityType = entityType
        self.kind = kind
        self.schemaVersion = schemaVersion
        self.scope = scope
        self.payloadReference = payloadReference
        self.baseChangeTag = baseChangeTag
        self.createdAt = createdAt
        self.attemptCount = attemptCount
        self.nextAttemptAt = nextAttemptAt
        self.status = status
    }

    /// Rejects envelopes that cannot be safely routed or versioned.
    var hasValidMetadata: Bool {
        !participantID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !entityType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        schemaVersion > 0
    }

    /// Compares immutable operation identity and routing metadata while
    /// deliberately ignoring delivery lifecycle fields.
    func hasSameIdentityAndContent(as other: RepositoryOperationEnvelope) -> Bool {
        operationID == other.operationID &&
        familyID == other.familyID &&
        participantID == other.participantID &&
        entityID == other.entityID &&
        entityType == other.entityType &&
        kind == other.kind &&
        schemaVersion == other.schemaVersion &&
        scope == other.scope &&
        payloadReference == other.payloadReference &&
        baseChangeTag == other.baseChangeTag &&
        createdAt == other.createdAt
    }

    /// Claims an eligible operation for delivery. Repeated claims while
    /// in-flight are rejected; a store must serialize competing claimers.
    mutating func markInFlight() throws {
        guard status == .pending || status == .retryScheduled else {
            throw RepositoryOutboxTransitionFailure.invalidTransition(
                from: status,
                to: .inFlight
            )
        }
        status = .inFlight
        nextAttemptAt = nil
    }

    /// Records a transient failure. The caller supplies a bounded retry date
    /// calculated by the sync engine's backoff policy.
    mutating func scheduleRetry(at date: Date) throws {
        guard status == .inFlight else {
            throw RepositoryOutboxTransitionFailure.invalidTransition(
                from: status,
                to: .retryScheduled
            )
        }
        attemptCount += 1
        nextAttemptAt = date
        status = .retryScheduled
    }

    mutating func acknowledge() throws {
        guard status == .inFlight else {
            throw RepositoryOutboxTransitionFailure.invalidTransition(
                from: status,
                to: .acknowledged
            )
        }
        nextAttemptAt = nil
        status = .acknowledged
    }

    mutating func failPermanently() throws {
        guard status == .inFlight else {
            throw RepositoryOutboxTransitionFailure.invalidTransition(
                from: status,
                to: .terminalFailure
            )
        }
        nextAttemptAt = nil
        status = .terminalFailure
    }
}

/// Opaque server cursor. Its contents are provider-owned and must be persisted
/// only in device-local sync metadata, never in a shared family record.
struct RepositoryRemoteChangeCursor: Codable, Equatable, Sendable {
    let value: String
    let savedAt: Date
}

/// Identifies the two revisions involved in a stale-write conflict without
/// embedding either record's potentially private field values.
struct RepositoryConflictMetadata: Codable, Equatable, Sendable {
    let entityID: UUID
    let baseChangeTag: String?
    let currentServerChangeTag: String
    let detectedAt: Date
}


enum RepositoryOutboxStoreFailure: Error, Equatable, Sendable {
    case invalidOperation
    case operationIDCollision
    case operationNotFound
    case invalidPayloadReference
    case persistence(String)
}

/// File-backed outbox with actor isolation. Every state transition is written
/// atomically before it becomes visible to callers.
actor RepositoryOutboxStore {
    private struct Snapshot: Codable {
        var operations: [RepositoryOperationEnvelope] = []
    }

    private let fileURL: URL
    private var snapshot: Snapshot

    init(fileURL: URL) throws {
        self.fileURL = fileURL
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if FileManager.default.fileExists(atPath: fileURL.path) {
                let data = try Data(contentsOf: fileURL)
                snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
            } else {
                snapshot = Snapshot()
            }
        } catch {
            throw RepositoryOutboxStoreFailure.persistence(error.localizedDescription)
        }

        // An in-flight operation may have been interrupted by process death.
        // Return it to pending so the same operation ID can be retried safely.
        var recovered = snapshot
        for index in recovered.operations.indices where recovered.operations[index].status == .inFlight {
            recovered.operations[index].status = .pending
        }
        if recovered.operations != snapshot.operations {
            do {
                try Self.persist(recovered, to: fileURL)
                snapshot = recovered
            } catch {
                throw RepositoryOutboxStoreFailure.persistence(error.localizedDescription)
            }
        }
    }

    /// Enqueue is idempotent for an identical operation ID and envelope.
    /// Reusing an ID for different content is treated as a programming error.
    func enqueue(_ operation: RepositoryOperationEnvelope) throws {
        guard operation.hasValidMetadata else {
            throw RepositoryOutboxStoreFailure.invalidOperation
        }
        if let reference = operation.payloadReference,
           (reference.scope != operation.scope ||
            reference.schemaVersion != operation.schemaVersion ||
            !reference.hasValidMetadata) {
            throw RepositoryOutboxStoreFailure.invalidPayloadReference
        }
        if let existing = snapshot.operations.first(where: { $0.operationID == operation.operationID }) {
            // Delivery state is mutable. Re-enqueueing the same logical
            // operation after a retry or claim must remain idempotent.
            guard existing.hasSameIdentityAndContent(as: operation) else {
                throw RepositoryOutboxStoreFailure.operationIDCollision
            }
            return
        }
        var candidate = snapshot
        candidate.operations.append(operation)
        try commit(candidate)
    }

    /// Claims the oldest eligible operation for the active identity.
    /// Actor isolation ensures two callers cannot claim the same row.
    func claimNext(
        familyID: UUID,
        participantID: String,
        at date: Date
    ) throws -> RepositoryOperationEnvelope? {
        guard let index = snapshot.operations.indices
            .filter({
                let operation = snapshot.operations[$0]
                guard operation.familyID == familyID,
                      operation.participantID == participantID else { return false }
                switch operation.status {
                case .pending: return true
                case .retryScheduled: return operation.nextAttemptAt.map { $0 <= date } ?? false
                case .inFlight, .acknowledged, .terminalFailure: return false
                }
            })
            .min(by: { snapshot.operations[$0].createdAt < snapshot.operations[$1].createdAt })
        else { return nil }

        var candidate = snapshot
        try candidate.operations[index].markInFlight()
        try commit(candidate)
        return snapshot.operations[index]
    }

    func scheduleRetry(operationID: UUID, at date: Date) throws {
        try update(operationID) { try $0.scheduleRetry(at: date) }
    }

    func acknowledge(operationID: UUID) throws {
        try update(operationID) { try $0.acknowledge() }
    }

    func failPermanently(operationID: UUID) throws {
        try update(operationID) { try $0.failPermanently() }
    }

    func allOperations() -> [RepositoryOperationEnvelope] {
        snapshot.operations
    }

    private func update(
        _ operationID: UUID,
        mutation: (inout RepositoryOperationEnvelope) throws -> Void
    ) throws {
        guard let index = snapshot.operations.firstIndex(where: { $0.operationID == operationID }) else {
            throw RepositoryOutboxStoreFailure.operationNotFound
        }
        var candidate = snapshot
        try mutation(&candidate.operations[index])
        try commit(candidate)
    }

    private func commit(_ candidate: Snapshot) throws {
        do {
            try Self.persist(candidate, to: fileURL)
            snapshot = candidate
        } catch {
            throw RepositoryOutboxStoreFailure.persistence(error.localizedDescription)
        }
    }

    private static func persist(_ snapshot: Snapshot, to fileURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: fileURL, options: .atomic)
    }
}

enum RepositoryPayloadStoreFailure: Error, Equatable, Sendable {
    case invalidReference
    case keyCollision
    case missingPayload
    case integrityFailure
    case persistence(String)
}

/// Scope-partitioned local payload storage. Keys are hashed before becoming
/// filenames; caller-controlled strings are never used as filesystem paths.
actor RepositoryPayloadStore {
    private let rootURL: URL

    init(rootURL: URL) throws {
        self.rootURL = rootURL
        do {
            try FileManager.default.createDirectory(
                at: rootURL,
                withIntermediateDirectories: true
            )
        } catch {
            throw RepositoryPayloadStoreFailure.persistence(error.localizedDescription)
        }
    }

    func put(
        _ data: Data,
        storageKey: String,
        scope: RepositoryDataScope,
        schemaVersion: Int
    ) throws -> RepositoryPayloadReference {
        let reference = RepositoryPayloadReference(
            storageKey: storageKey,
            scope: scope,
            schemaVersion: schemaVersion,
            data: data
        )
        guard reference.hasValidMetadata else {
            throw RepositoryPayloadStoreFailure.invalidReference
        }

        let destination = fileURL(for: reference)
        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if FileManager.default.fileExists(atPath: destination.path) {
                let existing = try Data(contentsOf: destination)
                guard existing == data else {
                    throw RepositoryPayloadStoreFailure.keyCollision
                }
                return reference
            }
            try data.write(to: destination, options: .atomic)
            return reference
        } catch let failure as RepositoryPayloadStoreFailure {
            throw failure
        } catch {
            throw RepositoryPayloadStoreFailure.persistence(error.localizedDescription)
        }
    }

    func read(_ reference: RepositoryPayloadReference) throws -> Data {
        guard reference.hasValidMetadata else {
            throw RepositoryPayloadStoreFailure.invalidReference
        }
        let url = fileURL(for: reference)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw RepositoryPayloadStoreFailure.missingPayload
        }
        do {
            let data = try Data(contentsOf: url)
            guard reference.verifies(data) else {
                throw RepositoryPayloadStoreFailure.integrityFailure
            }
            return data
        } catch let failure as RepositoryPayloadStoreFailure {
            throw failure
        } catch {
            throw RepositoryPayloadStoreFailure.persistence(error.localizedDescription)
        }
    }

    func delete(_ reference: RepositoryPayloadReference) throws {
        guard reference.hasValidMetadata else {
            throw RepositoryPayloadStoreFailure.invalidReference
        }
        let url = fileURL(for: reference)
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        } catch {
            throw RepositoryPayloadStoreFailure.persistence(error.localizedDescription)
        }
    }

    private func fileURL(for reference: RepositoryPayloadReference) -> URL {
        let keyDigest = SHA256.hash(data: Data(reference.storageKey.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return rootURL
            .appendingPathComponent(reference.scope.rawValue, isDirectory: true)
            .appendingPathComponent(String(keyDigest.prefix(2)), isDirectory: true)
            .appendingPathComponent(keyDigest + ".payload", isDirectory: false)
    }
}


struct RepositoryPayloadWrite: Codable, Equatable, Sendable {
    let reference: RepositoryPayloadReference
    let data: Data
}

enum RepositoryLocalTransactionFailure: Error, Equatable, Sendable {
    case invalidOperation
    case invalidPayload
    case operationPayloadMissing
    case operationIDCollision
    case persistence(String)
}

/// Single-file transaction boundary for a local family snapshot, payload bytes
/// and outbox metadata. Keep this file in participant-private app storage.
actor RepositoryLocalTransactionStore {
    private struct Snapshot: Codable {
        var revision: Int64 = 0
        var familySnapshot: Data = Data()
        var payloads: [RepositoryPayloadWrite] = []
        var operations: [RepositoryOperationEnvelope] = []
    }

    private let fileURL: URL
    private var state: Snapshot

    init(fileURL: URL) throws {
        self.fileURL = fileURL
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if FileManager.default.fileExists(atPath: fileURL.path) {
                state = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fileURL))
            } else {
                state = Snapshot()
            }
        } catch {
            throw RepositoryLocalTransactionFailure.persistence(error.localizedDescription)
        }
    }

    /// Persists all three parts through one atomic file replacement. A failure
    /// leaves the previous complete snapshot visible to subsequent reads.
    @discardableResult
    func commit(
        familySnapshot: Data,
        payloadWrites: [RepositoryPayloadWrite],
        operation: RepositoryOperationEnvelope
    ) throws -> Int64 {
        guard operation.hasValidMetadata else {
            throw RepositoryLocalTransactionFailure.invalidOperation
        }
        for write in payloadWrites {
            guard write.reference.hasValidMetadata,
                  write.reference.verifies(write.data),
                  write.reference.scope == operation.scope else {
                throw RepositoryLocalTransactionFailure.invalidPayload
            }
        }

        if let reference = operation.payloadReference {
            guard reference.scope == operation.scope,
                  reference.schemaVersion == operation.schemaVersion,
                  reference.hasValidMetadata,
                  (payloadWrites.contains(where: { $0.reference == reference }) ||
                   state.payloads.contains(where: { $0.reference == reference })) else {
                throw RepositoryLocalTransactionFailure.operationPayloadMissing
            }
        }

        if let existing = state.operations.first(where: { $0.operationID == operation.operationID }) {
            guard existing.hasSameIdentityAndContent(as: operation) else {
                throw RepositoryLocalTransactionFailure.operationIDCollision
            }
            // An identical replay is a no-op; it must not replace the current
            // family snapshot or reset the delivery state.
            return state.revision
        }

        var candidate = state
        for write in payloadWrites {
            if let existing = candidate.payloads.first(where: {
                $0.reference.storageKey == write.reference.storageKey &&
                $0.reference.scope == write.reference.scope
            }) {
                guard existing == write else {
                    throw RepositoryLocalTransactionFailure.invalidPayload
                }
            } else {
                candidate.payloads.append(write)
            }
        }
        guard candidate.revision < Int64.max else {
            throw RepositoryLocalTransactionFailure.persistence("Local revision exhausted")
        }
        candidate.familySnapshot = familySnapshot
        candidate.operations.append(operation)
        candidate.revision += 1
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(candidate).write(to: fileURL, options: .atomic)
            state = candidate
            return candidate.revision
        } catch {
            throw RepositoryLocalTransactionFailure.persistence(error.localizedDescription)
        }
    }

    func currentRevision() -> Int64 { state.revision }
    func currentFamilySnapshot() -> Data { state.familySnapshot }
    func storedPayloads() -> [RepositoryPayloadWrite] { state.payloads }
    func operations() -> [RepositoryOperationEnvelope] { state.operations }
}
