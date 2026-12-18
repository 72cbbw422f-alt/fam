import XCTest
@testable import Familjen

final class FamilyHealthAccessPolicyTests: XCTestCase {
    private let familyID = UUID()

    private func member(_ role: MemberRole, name: String) -> FamilyMember {
        FamilyMember(id: UUID(), familyID: familyID, displayName: name,
                     role: role, linkedUserID: nil)
    }

    private func grant(subject: FamilyMember, recipient: FamilyMember,
                       grantor: FamilyMember) -> FamilyHealthAccessGrant {
        FamilyHealthAccessGrant(
            familyID: familyID,
            subjectMemberID: subject.id,
            grantedToMemberID: recipient.id,
            grantedByMemberID: grantor.id
        )
    }

    func testAdultCanGrantTheirOwnHealthDataToAnotherAdult() {
        let subject = member(.member, name: "Vuxen A")
        let recipient = member(.owner, name: "Vuxen B")
        XCTAssertNil(FamilyHealthAccessPolicy.validate(
            grant(subject: subject, recipient: recipient, grantor: subject),
            familyID: familyID, members: [subject, recipient]
        ))
    }

    func testAnotherAdultCannotGrantHealthDataOnBehalfOfAnAdultSubject() {
        let subject = member(.member, name: "Vuxen A")
        let recipient = member(.owner, name: "Vuxen B")
        XCTAssertEqual(
            FamilyHealthAccessPolicy.validate(
                grant(subject: subject, recipient: recipient, grantor: recipient),
                familyID: familyID, members: [subject, recipient]
            ),
            .adultSubjectMustGrantPersonally
        )
    }

    func testOwnerCanGrantChildHealthDataToAnAdultRecipient() {
        let child = member(.child, name: "Barn")
        let owner = member(.owner, name: "Vårdnadshavare")
        let recipient = member(.member, name: "Vuxen")
        XCTAssertNil(FamilyHealthAccessPolicy.validate(
            grant(subject: child, recipient: recipient, grantor: owner),
            familyID: familyID, members: [child, owner, recipient]
        ))
    }

    func testChildCannotReceiveAnotherMembersHealthData() {
        let subject = member(.member, name: "Vuxen")
        let child = member(.child, name: "Barn")
        XCTAssertEqual(
            FamilyHealthAccessPolicy.validate(
                grant(subject: subject, recipient: child, grantor: subject),
                familyID: familyID, members: [subject, child]
            ),
            .recipientMustBeAdult
        )
    }

    func testCrossFamilyGrantIsRejected() {
        let subject = member(.member, name: "Vuxen A")
        let recipient = member(.owner, name: "Vuxen B")
        XCTAssertEqual(
            FamilyHealthAccessPolicy.validate(
                grant(subject: subject, recipient: recipient, grantor: subject),
                familyID: UUID(), members: [subject, recipient]
            ),
            .familyMismatch
        )
    }

    func testAdultCannotGrantTheirHealthDataThroughAnotherMemberProfile() {
        let subject = member(.member, name: "Vuxen A")
        let recipient = member(.owner, name: "Vuxen B")
        let outsider = member(.member, name: "Annan")
        XCTAssertEqual(
            FamilyHealthAccessPolicy.validate(
                grant(subject: subject, recipient: recipient, grantor: outsider),
                familyID: familyID, members: [subject, recipient, outsider]
            ),
            .adultSubjectMustGrantPersonally
        )
    }
}
