import Foundation

enum FamilyInvitationValidationError: Error, Equatable {
    case familyMismatch
    case inviteeMissing
    case inviterMissing
    case childCannotInvite
    case invalidExpiration
    case invitationNotPending
}

/// Validates invitation metadata before it is stored. The accepted participant
/// identity and share URL must still come from CloudKit's share acceptance flow.
enum FamilyInvitationPolicy {
    static func validate(
        _ invitation: FamilyInvitation,
        familyID: UUID,
        members: [FamilyMember],
        now: Date = .now
    ) -> FamilyInvitationValidationError? {
        guard invitation.familyID == familyID,
              members.allSatisfy({ $0.familyID == familyID }) else {
            return .familyMismatch
        }
        guard members.contains(where: { $0.id == invitation.memberID }) else {
            return .inviteeMissing
        }
        guard let inviter = members.first(where: { $0.id == invitation.createdByMemberID }) else {
            return .inviterMissing
        }
        guard inviter.role != .child else {
            return .childCannotInvite
        }
        guard invitation.expiresAt > invitation.createdAt,
              invitation.expiresAt > now else {
            return .invalidExpiration
        }
        guard invitation.status == .pending else {
            return .invitationNotPending
        }
        return nil
    }
}
