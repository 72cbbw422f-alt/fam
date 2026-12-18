import Foundation

enum FamilyHealthAccessValidationError: Error, Equatable {
    case familyMismatch
    case subjectMissing
    case recipientMissing
    case recipientMustBeAdult
    case grantorMissing
    case adultSubjectMustGrantPersonally
    case childRequiresOwnerOrAdultGrantor
    case selfGrantNotRequired
    case invalidGrantDates
}

/// Validates consent boundaries before a health access grant is persisted.
/// This is application policy, not a replacement for CloudKit authorization.
enum FamilyHealthAccessPolicy {
    static func validate(
        _ grant: FamilyHealthAccessGrant,
        familyID: UUID,
        members: [FamilyMember],
        now: Date = .now
    ) -> FamilyHealthAccessValidationError? {
        guard grant.familyID == familyID,
              members.allSatisfy({ $0.familyID == familyID }) else {
            return .familyMismatch
        }
        guard grant.createdAt <= now,
              grant.revokedAt.map({ $0 >= grant.createdAt }) ?? true else {
            return .invalidGrantDates
        }
        guard let subject = members.first(where: { $0.id == grant.subjectMemberID }) else {
            return .subjectMissing
        }
        guard let recipient = members.first(where: { $0.id == grant.grantedToMemberID }) else {
            return .recipientMissing
        }
        guard recipient.role != .child else {
            return .recipientMustBeAdult
        }
        guard let grantor = members.first(where: { $0.id == grant.grantedByMemberID }) else {
            return .grantorMissing
        }
        guard grant.subjectMemberID != grant.grantedToMemberID else {
            return .selfGrantNotRequired
        }

        if subject.role == .child {
            guard grantor.role == .owner || grantor.role == .member else {
                return .childRequiresOwnerOrAdultGrantor
            }
        } else {
            guard grantor.id == subject.id else {
                return .adultSubjectMustGrantPersonally
            }
        }
        return nil
    }
}
