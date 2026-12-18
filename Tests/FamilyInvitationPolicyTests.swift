import XCTest
@testable import Familjen

final class FamilyInvitationPolicyTests: XCTestCase {
    private let familyID = UUID()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func member(_ role: MemberRole) -> FamilyMember {
        FamilyMember(id: UUID(), familyID: familyID, displayName: "Profil",
                     role: role, linkedUserID: nil)
    }

    private func invitation(invitee: FamilyMember, inviter: FamilyMember,
                            expiresAt: Date? = nil,
                            status: FamilyInvitation.Status = .pending) -> FamilyInvitation {
        FamilyInvitation(
            familyID: familyID,
            memberID: invitee.id,
            createdByMemberID: inviter.id,
            createdAt: now,
            expiresAt: expiresAt ?? now.addingTimeInterval(3_600),
            status: status
        )
    }

    func testAdultCanCreatePendingInvitationForFamilyMember() {
        let owner = member(.owner)
        let invitee = member(.member)
        XCTAssertNil(FamilyInvitationPolicy.validate(
            invitation(invitee: invitee, inviter: owner),
            familyID: familyID, members: [owner, invitee], now: now
        ))
    }

    func testChildCannotCreateInvitation() {
        let child = member(.child)
        let invitee = member(.member)
        XCTAssertEqual(
            FamilyInvitationPolicy.validate(
                invitation(invitee: invitee, inviter: child),
                familyID: familyID, members: [child, invitee], now: now
            ),
            .childCannotInvite
        )
    }

    func testInvitationCannotReferenceMissingInviteeOrInviter() {
        let owner = member(.owner)
        let invitee = member(.member)
        let missingInvitee = FamilyMember(id: UUID(), familyID: familyID,
            displayName: "Saknas", role: .member, linkedUserID: nil)
        XCTAssertEqual(
            FamilyInvitationPolicy.validate(
                invitation(invitee: missingInvitee, inviter: owner),
                familyID: familyID, members: [owner], now: now
            ),
            .inviteeMissing
        )
        let missingInviter = FamilyMember(id: UUID(), familyID: familyID,
            displayName: "Saknas", role: .owner, linkedUserID: nil)
        XCTAssertEqual(
            FamilyInvitationPolicy.validate(
                invitation(invitee: invitee, inviter: missingInviter),
                familyID: familyID, members: [invitee], now: now
            ),
            .inviterMissing
        )
    }

    func testExpiredOrNonForwardExpirationIsRejected() {
        let owner = member(.owner)
        let invitee = member(.member)
        XCTAssertEqual(
            FamilyInvitationPolicy.validate(
                invitation(invitee: invitee, inviter: owner, expiresAt: now),
                familyID: familyID, members: [owner, invitee], now: now
            ),
            .invalidExpiration
        )
    }

    func testAcceptedInvitationCannotBeSubmittedAsNewPendingInvitation() {
        let owner = member(.owner)
        let invitee = member(.member)
        XCTAssertEqual(
            FamilyInvitationPolicy.validate(
                invitation(invitee: invitee, inviter: owner, status: .accepted),
                familyID: familyID, members: [owner, invitee], now: now
            ),
            .invitationNotPending
        )
    }

    func testCrossFamilyMemberInInputIsRejected() {
        let owner = member(.owner)
        let invitee = FamilyMember(id: UUID(), familyID: UUID(),
            displayName: "Annan familj", role: .member, linkedUserID: nil)
        XCTAssertEqual(
            FamilyInvitationPolicy.validate(
                invitation(invitee: invitee, inviter: owner),
                familyID: familyID, members: [owner, invitee], now: now
            ),
            .familyMismatch
        )
    }
}
