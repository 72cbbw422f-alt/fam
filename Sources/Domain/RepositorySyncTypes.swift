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
