import XCTest
@testable import Familjen

final class ShoppingCloudSharingPolicyTests: XCTestCase {
    func testCurrentFamilyShoppingItemCanBeShared() {
        let familyID = UUID()
        let item = ShoppingItem(
            id: UUID(), listID: familyID, title: "Mjölk",
            isChecked: false, createdAt: .now, category: .dairy
        )

        XCTAssertEqual(
            ShoppingCloudSharingPolicy.decision(for: item, activeFamilyID: familyID),
            .share
        )
    }

    func testShoppingItemFromAnotherFamilyIsRejected() {
        let item = ShoppingItem(
            id: UUID(), listID: UUID(), title: "Mjölk",
            isChecked: false, createdAt: .now, category: .dairy
        )

        XCTAssertEqual(
            ShoppingCloudSharingPolicy.decision(for: item, activeFamilyID: UUID()),
            .rejectFamilyScopeMismatch
        )
    }

    func testFavoriteTitlesRemainLocalOnly() {
        XCTAssertEqual(ShoppingCloudSharingPolicy.favoriteTitlesDecision, .keepLocalOnly)
    }
}
