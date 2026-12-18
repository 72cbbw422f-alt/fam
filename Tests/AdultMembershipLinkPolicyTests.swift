import XCTest
@testable import Familjen

final class AdultMembershipLinkPolicyTests: XCTestCase {
    private let familyID = UUID()

    private func member(role: MemberRole = .member, familyID: UUID? = nil) -> FamilyMember {
        FamilyMember(
            id: UUID(),
            familyID: familyID ?? self.familyID,
            displayName: "Testprofil",
            role: role,
            linkedUserID: nil
        )
    }

    private func link(
        member: FamilyMember,
        participant: String = "cloudkit-participant-A",
        state: AdultMembershipLinkState = .accepted
    ) -> AdultMembershipLink {
        AdultMembershipLink(
            familyID: member.familyID,
            memberID: member.id,
            participantIdentity: participant,
            state: state
        )
    }

    func testAcceptedAdultParticipantCanBeLinked() {
        let adult = member()
        XCTAssertNil(AdultMembershipLinkPolicy.validate(
            link(member: adult), member: adult, existingLinks: []
        ))
    }

    func testChildProfileCannotBeLinkedToAppleAccount() {
        let child = member(role: .child)
        XCTAssertEqual(
            AdultMembershipLinkPolicy.validate(
                link(member: child), member: child, existingLinks: []
            ),
            .childCannotBeLinked
        )
    }

    func testLinkMustBelongToSameFamilyAsMember() {
        let adult = member()
        let proposed = AdultMembershipLink(
            familyID: UUID(),
            memberID: adult.id,
            participantIdentity: "cloudkit-participant-A",
            state: .accepted
        )
        XCTAssertEqual(
            AdultMembershipLinkPolicy.validate(
                proposed, member: adult, existingLinks: []
            ),
            .familyMismatch
        )
    }

    func testLinkMustReferenceTheExactMemberProfile() {
        let adult = member()
        let otherAdult = member()
        let proposed = AdultMembershipLink(
            familyID: adult.familyID,
            memberID: otherAdult.id,
            participantIdentity: "cloudkit-participant-A",
            state: .accepted
        )
        XCTAssertEqual(
            AdultMembershipLinkPolicy.validate(
                proposed, member: adult, existingLinks: []
            ),
            .memberMismatch
        )
    }

    func testParticipantIdentityCannotBeEmpty() {
        let adult = member()
        XCTAssertEqual(
            AdultMembershipLinkPolicy.validate(
                link(member: adult, participant: "  "), member: adult, existingLinks: []
            ),
            .participantIdentityMissing
        )
    }

    func testOneAdultProfileCannotHaveTwoActiveParticipantLinks() {
        let adult = member()
        let existing = link(member: adult, participant: "cloudkit-participant-old")
        XCTAssertEqual(
            AdultMembershipLinkPolicy.validate(
                link(member: adult, participant: "cloudkit-participant-new"),
                member: adult,
                existingLinks: [existing]
            ),
            .memberAlreadyHasActiveLink
        )
    }

    func testOneParticipantCannotBeLinkedToTwoAdultProfilesInSameFamily() {
        let first = member()
        let second = member()
        let existing = link(member: first)
        XCTAssertEqual(
            AdultMembershipLinkPolicy.validate(
                link(member: second), member: second, existingLinks: [existing]
            ),
            .participantAlreadyLinked
        )
    }

    func testRevokedLinkDoesNotBlockReinvitation() {
        let adult = member()
        let revoked = link(member: adult, state: .revoked)
        XCTAssertNil(AdultMembershipLinkPolicy.validate(
            link(member: adult, participant: "cloudkit-participant-new"),
            member: adult,
            existingLinks: [revoked]
        ))
    }
}
