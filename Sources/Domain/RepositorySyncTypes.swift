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
        self.baseChangeTag = baseChangeTag
        self.createdAt = createdAt
        self.attemptCount = attemptCount
        self.nextAttemptAt = nextAttemptAt
        self.status = status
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
