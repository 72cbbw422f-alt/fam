import Combine
import Foundation

/// Storage boundary for family data. UI and feature logic depend on this
/// contract rather than on a specific persistence or cloud provider.
@MainActor
protocol FamilyRepository: AnyObject {
    var changePublisher: AnyPublisher<Void, Never> { get }
    var family: Family? { get }
    var members: [FamilyMember] { get }
    var items: [FamilyItem] { get }
    var skippedOccurrences: [FamilyOccurrenceException] { get }
    var occurrenceOverrides: [FamilyOccurrenceOverride] { get }
    var shoppingItems: [ShoppingItem] { get }
    var favoriteShoppingItemTitles: [String] { get }
    var giftIdeas: [GiftIdea] { get }
    var christmasGifts: [ChristmasGift] { get }
    var notifications: [FamilyNotification] { get }
    var healthRecords: [HealthRecord] { get }
    var healthPrescriptions: [HealthPrescription] { get }
    var medicationPickups: [MedicationPickup] { get }
    var healthProfileInformation: [HealthProfileInformation] { get }
    var healthReminders: [HealthReminder] { get }
    var messages: [FamilyMessage] { get }
    var persistenceError: String? { get }

    func createFamily(name: String, ownerName: String)
    func renameFamily(name: String)
    func addChild(name: String)
    func addMember(name: String, role: MemberRole)
    func renameMember(id: UUID, name: String)
    func updateMemberSymbol(id: UUID, symbolName: String?)
    func deleteMember(id: UUID)
    func renameChild(id: UUID, name: String)
    func deleteChild(id: UUID)
    func saveItem(id: UUID?, title: String, details: String?, startsAt: Date,
                  kind: FamilyItemKind, memberID: UUID?, recurring: Bool, reminderOffsets: [Int])
    func saveCalendarItem(id: UUID?, title: String, details: String?, startsAt: Date,
                         kind: FamilyItemKind, memberIDs: [UUID], isForEveryone: Bool,
                         responsibleMemberID: UUID?, recurring: Bool, reminderOffsets: [Int],
                         location: String?, latitude: Double?, longitude: Double?, recurrenceFrequency: FamilyRecurrenceFrequency) -> Result<Bool, RepositoryFailure>
    func deleteItem(_ item: FamilyItem) -> Result<Bool, RepositoryFailure>
    func saveOccurrenceOverride(seriesID: UUID, occurrenceDate: Date, item: FamilyItem) -> Result<Bool, RepositoryFailure>
    func skipOccurrence(of item: FamilyItem) -> Result<Bool, RepositoryFailure>
    func addShoppingItem(_ title: String)
    func addShoppingItem(_ title: String, category: ShoppingCategory) -> Result<Bool, RepositoryFailure>
    func setShoppingItem(_ id: UUID, checked: Bool) -> Result<Bool, RepositoryFailure>
    func deleteShoppingItem(_ id: UUID) -> Result<Bool, RepositoryFailure>
    func clearCompletedShoppingItems() -> Result<Bool, RepositoryFailure>
    func clearAllShoppingItems() -> Result<Bool, RepositoryFailure>
    func setShoppingItemFavorite(_ title: String, isFavorite: Bool) -> Result<Bool, RepositoryFailure>
    func addGiftIdea(memberID: UUID, birthdayItemID: UUID, title: String, note: String?)
    func updateGiftIdea(_ idea: GiftIdea)
    func addChristmasGift(recipient: String, title: String, note: String?, responsibleMemberID: UUID?)
    func updateChristmasGift(_ gift: ChristmasGift)
    func deleteChristmasGift(_ id: UUID)
    func deleteGiftIdea(_ id: UUID)
    func sendMessage(_ text: String, conversationID: String, kind: FamilyConversationKind) -> Result<Bool, RepositoryFailure>
    func markConversationRead(_ conversationID: String) -> Result<Bool, RepositoryFailure>
    func saveHealthRecord(_ record: HealthRecord) -> Result<Bool, RepositoryFailure>
    func deleteHealthRecord(_ id: UUID) -> Result<Bool, RepositoryFailure>
    func saveHealthPrescription(_ prescription: HealthPrescription) -> Result<Bool, RepositoryFailure>
    func deleteHealthPrescription(_ id: UUID) -> Result<Bool, RepositoryFailure>
    func saveMedicationPickup(_ pickup: MedicationPickup) -> Result<Bool, RepositoryFailure>
    func deleteMedicationPickup(_ id: UUID) -> Result<Bool, RepositoryFailure>
    func saveHealthProfileInformation(_ information: HealthProfileInformation) -> Result<Bool, RepositoryFailure>
    func deleteHealthProfileInformation(_ id: UUID) -> Result<Bool, RepositoryFailure>
    func saveHealthReminder(_ reminder: HealthReminder) -> Result<Bool, RepositoryFailure>
    func deleteHealthReminder(_ id: UUID) -> Result<Bool, RepositoryFailure>
    func markNotificationRead(_ id: UUID)
}

extension FamilyRepository {
    var healthRecords: [HealthRecord] { [] }
    var healthPrescriptions: [HealthPrescription] { [] }
    var medicationPickups: [MedicationPickup] { [] }
    var healthProfileInformation: [HealthProfileInformation] { [] }
    var healthReminders: [HealthReminder] { [] }
    func saveHealthRecord(_ record: HealthRecord) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func deleteHealthRecord(_ id: UUID) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func saveHealthPrescription(_ prescription: HealthPrescription) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func deleteHealthPrescription(_ id: UUID) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func saveMedicationPickup(_ pickup: MedicationPickup) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func deleteMedicationPickup(_ id: UUID) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func saveHealthProfileInformation(_ information: HealthProfileInformation) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func deleteHealthProfileInformation(_ id: UUID) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func saveHealthReminder(_ reminder: HealthReminder) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func deleteHealthReminder(_ id: UUID) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    var skippedOccurrences: [FamilyOccurrenceException] { [] }
    var giftIdeas: [GiftIdea] { [] }
    var christmasGifts: [ChristmasGift] { [] }
    func addGiftIdea(memberID: UUID, birthdayItemID: UUID, title: String, note: String?) { }
    func updateGiftIdea(_ idea: GiftIdea) { }
    func deleteGiftIdea(_ id: UUID) { }
    func addChristmasGift(recipient: String, title: String, note: String?, responsibleMemberID: UUID?) { }
    func updateChristmasGift(_ gift: ChristmasGift) { }
    func deleteChristmasGift(_ id: UUID) { }
    var occurrenceOverrides: [FamilyOccurrenceOverride] { [] }
    func saveOccurrenceOverride(seriesID: UUID, occurrenceDate: Date, item: FamilyItem) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func skipOccurrence(of item: FamilyItem) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func deleteItem(_ item: FamilyItem) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    var persistenceError: String? { nil }
    func updateMemberSymbol(id: UUID, symbolName: String?) { }

    func addShoppingItem(_ title: String, category: ShoppingCategory) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func setShoppingItem(_ id: UUID, checked: Bool) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func deleteShoppingItem(_ id: UUID) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func clearCompletedShoppingItems() -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    func clearAllShoppingItems() -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }
    var favoriteShoppingItemTitles: [String] { [] }
    func setShoppingItemFavorite(_ title: String, isFavorite: Bool) -> Result<Bool, RepositoryFailure> { .failure(.unavailable) }

    func addMember(name: String) { addMember(name: name, role: .member) }

    /// Compatibility default for repositories not yet supporting the richer calendar assignment.
    func saveCalendarItem(id: UUID?, title: String, details: String?, startsAt: Date,
                          kind: FamilyItemKind, memberIDs: [UUID], isForEveryone: Bool,
                          responsibleMemberID: UUID?, recurring: Bool, reminderOffsets: [Int],
                          location: String?, recurrenceFrequency: FamilyRecurrenceFrequency) -> Result<Bool, RepositoryFailure> {
        saveItem(id: id, title: title, details: details, startsAt: startsAt, kind: kind,
                 memberID: memberIDs.first, recurring: recurring, reminderOffsets: reminderOffsets)
        return .failure(.unavailable)
    }
}

/// Provider selection stays centralized; CloudKit can replace the local adapter.
@MainActor
enum FamilyRepositoryFactory {
    static func makeDefault() -> any FamilyRepository {
        LocalFamilyStore.shared
    }
}
