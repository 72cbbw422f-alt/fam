import XCTest
@testable import Familjen

final class FamilyCollaborationModelTests: XCTestCase {
    func testInvitationCanOnlyBeAcceptedWhilePendingAndUnexpired() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var invitation = FamilyInvitation(
            familyID: UUID(),
            memberID: UUID(),
            createdByMemberID: UUID(),
            createdAt: now,
            expiresAt: now.addingTimeInterval(60)
        )

        XCTAssertTrue(invitation.canBeAccepted(at: now))
        XCTAssertTrue(invitation.accept(at: now))
        XCTAssertEqual(invitation.status, .accepted)
        XCTAssertFalse(invitation.accept(at: now))
    }

    func testExpiredOrInvalidWindowInvitationCannotBeAccepted() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let expired = FamilyInvitation(
            familyID: UUID(),
            memberID: UUID(),
            createdByMemberID: UUID(),
            createdAt: now.addingTimeInterval(-120),
            expiresAt: now.addingTimeInterval(-1)
        )
        let invalidWindow = FamilyInvitation(
            familyID: UUID(),
            memberID: UUID(),
            createdByMemberID: UUID(),
            createdAt: now,
            expiresAt: now
        )

        XCTAssertFalse(expired.canBeAccepted(at: now))
        XCTAssertFalse(invalidWindow.canBeAccepted(at: now))
    }

    func testRevokedInvitationCannotBeAcceptedOrReopened() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var invitation = FamilyInvitation(
            familyID: UUID(),
            memberID: UUID(),
            createdByMemberID: UUID(),
            createdAt: now,
            expiresAt: now.addingTimeInterval(60)
        )

        invitation.revoke()
        XCTAssertEqual(invitation.status, .revoked)
        XCTAssertFalse(invitation.accept(at: now))
        invitation.revoke()
        XCTAssertEqual(invitation.status, .revoked)
    }

    func testHealthAccessRequiresExactFamilySubjectAndRecipientAndActiveGrant() {
        let familyID = UUID()
        let subjectID = UUID()
        let recipientID = UUID()
        var grant = FamilyHealthAccessGrant(
            familyID: familyID,
            subjectMemberID: subjectID,
            grantedToMemberID: recipientID,
            grantedByMemberID: subjectID
        )

        XCTAssertTrue(grant.allowsAccess(
            familyID: familyID,
            subjectMemberID: subjectID,
            requestingMemberID: recipientID
        ))
        XCTAssertFalse(grant.allowsAccess(
            familyID: UUID(),
            subjectMemberID: subjectID,
            requestingMemberID: recipientID
        ))
        XCTAssertFalse(grant.allowsAccess(
            familyID: familyID,
            subjectMemberID: subjectID,
            requestingMemberID: UUID()
        ))

        grant.revoke()
        XCTAssertFalse(grant.allowsAccess(
            familyID: familyID,
            subjectMemberID: subjectID,
            requestingMemberID: recipientID
        ))
    }

    func testAccountLinkRejectsEmptyCloudIdentity() {
        let link = FamilyAccountLink(
            familyID: UUID(),
            memberID: UUID(),
            cloudKitUserRecordName: "  "
        )
        XCTAssertFalse(link.hasValidIdentity)
    }
}
