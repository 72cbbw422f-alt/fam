import Foundation

/// A link between a family profile and an authenticated CloudKit participant.
/// The CloudKit record name is an opaque platform identifier, never an email address.
struct FamilyAccountLink: Codable, Equatable, Identifiable {
    let id: UUID
    let familyID: UUID
    let memberID: UUID
    let cloudKitUserRecordName: String
    let linkedAt: Date

    init(
        id: UUID = UUID(),
        familyID: UUID,
        memberID: UUID,
        cloudKitUserRecordName: String,
        linkedAt: Date = .now
    ) {
        self.id = id
        self.familyID = familyID
        self.memberID = memberID
        self.cloudKitUserRecordName = cloudKitUserRecordName
        self.linkedAt = linkedAt
    }

    var hasValidIdentity: Bool {
        !cloudKitUserRecordName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Invitation metadata only. The actual invitation URL/token must be issued and
/// validated by the sharing provider (CloudKit), not generated or trusted locally.
struct FamilyInvitation: Codable, Equatable, Identifiable {
    enum Status: String, Codable {
        case pending
        case accepted
        case revoked
    }

    let id: UUID
    let familyID: UUID
    let memberID: UUID
    let createdByMemberID: UUID
    let createdAt: Date
    let expiresAt: Date
    var status: Status

    init(
        id: UUID = UUID(),
        familyID: UUID,
        memberID: UUID,
        createdByMemberID: UUID,
        createdAt: Date = .now,
        expiresAt: Date,
        status: Status = .pending
    ) {
        self.id = id
        self.familyID = familyID
        self.memberID = memberID
        self.createdByMemberID = createdByMemberID
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.status = status
    }

    func canBeAccepted(at date: Date = .now) -> Bool {
        status == .pending && expiresAt > date && expiresAt > createdAt
    }

    mutating func accept(at date: Date = .now) -> Bool {
        guard canBeAccepted(at: date) else { return false }
        status = .accepted
        return true
    }

    mutating func revoke() {
        guard status == .pending else { return }
        status = .revoked
    }
}

/// Explicit consent record for sharing one member's health information with
/// another adult profile. A family share alone must not imply this grant.
struct FamilyHealthAccessGrant: Codable, Equatable, Identifiable {
    let id: UUID
    let familyID: UUID
    let subjectMemberID: UUID
    let grantedToMemberID: UUID
    let grantedByMemberID: UUID
    let createdAt: Date
    var revokedAt: Date?

    init(
        id: UUID = UUID(),
        familyID: UUID,
        subjectMemberID: UUID,
        grantedToMemberID: UUID,
        grantedByMemberID: UUID,
        createdAt: Date = .now,
        revokedAt: Date? = nil
    ) {
        self.id = id
        self.familyID = familyID
        self.subjectMemberID = subjectMemberID
        self.grantedToMemberID = grantedToMemberID
        self.grantedByMemberID = grantedByMemberID
        self.createdAt = createdAt
        self.revokedAt = revokedAt
    }

    func allowsAccess(
        familyID: UUID,
        subjectMemberID: UUID,
        requestingMemberID: UUID
    ) -> Bool {
        self.familyID == familyID
            && self.subjectMemberID == subjectMemberID
            && self.grantedToMemberID == requestingMemberID
            && revokedAt == nil
    }

    mutating func revoke(at date: Date = .now) {
        guard revokedAt == nil else { return }
        revokedAt = date
    }
}
