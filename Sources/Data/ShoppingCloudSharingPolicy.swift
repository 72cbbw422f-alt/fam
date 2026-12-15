import Foundation

/// Cloud-sharing gate for shopping data. The current app uses the active
/// family UUID as ShoppingItem.listID for its single default list.
enum ShoppingCloudSharingPolicy {
    enum Decision: Equatable {
        case share
        case rejectFamilyScopeMismatch
        case keepLocalOnly
    }

    static func decision(for item: ShoppingItem, activeFamilyID: UUID) -> Decision {
        item.listID == activeFamilyID ? .share : .rejectFamilyScopeMismatch
    }

    /// Favorites are title-based preference state without an account/member owner.
    /// They must not be copied to the family-shared database.
    static var favoriteTitlesDecision: Decision { .keepLocalOnly }
}
