import Foundation

/// CloudKit-independent representation of a verified adult account association.
/// The participant identifier must come from an accepted CloudKit share, never
/// from FamilyMember.linkedUserID, a display name, or user-entered text.
enum AdultMembershipLinkState: String, Codable, Equatable {
    case invitationPending
    case accepted
    case revoked
}

struct AdultMembershipLink: Codable, Equatable, Identifiable {
    let id: UUID
    let familyID: UUID
    let memberID: UUID
    let participantIdentity: String
    var state: AdultMembershipLinkState
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        familyID: UUID,
        memberID: UUID,
        participantIdentity: String,
        state: AdultMembershipLinkState,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.familyID = familyID
        self.memberID = memberID
        self.participantIdentity = participantIdentity
        self.state = state
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

enum AdultMembershipLinkValidationError: Error, Equatable {
    case familyMismatch
    case memberMismatch
    case childCannotBeLinked
    case participantIdentityMissing
    case memberAlreadyHasActiveLink
    case participantAlreadyLinked
}

/// Validates the local invariants before a verified CloudKit participant
/// association is persisted. This type performs no authentication or networking.
enum AdultMembershipLinkPolicy {
    static func validate(
        _ proposed: AdultMembershipLink,
        member: FamilyMember,
        existingLinks: [AdultMembershipLink]
    ) -> AdultMembershipLinkValidationError? {
        guard proposed.familyID == member.familyID else {
            return .familyMismatch
        }
        guard proposed.memberID == member.id else {
            return .memberMismatch
        }
        guard member.role != .child else {
            return .childCannotBeLinked
        }
        let participant = proposed.participantIdentity.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !participant.isEmpty else {
            return .participantIdentityMissing
        }
        guard !existingLinks.contains(where: {
            $0.id != proposed.id &&
            $0.familyID == proposed.familyID &&
            $0.memberID == proposed.memberID &&
            $0.state != .revoked
        }) else {
            return .memberAlreadyHasActiveLink
        }
        guard !existingLinks.contains(where: {
            $0.id != proposed.id &&
            $0.familyID == proposed.familyID &&
            $0.participantIdentity.trimmingCharacters(in: .whitespacesAndNewlines) == participant &&
            $0.state != .revoked
        }) else {
            return .participantAlreadyLinked
        }
        return nil
    }
}
