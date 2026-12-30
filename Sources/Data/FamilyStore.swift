import Combine
import Foundation

/// Observable UI-facing facade. Views depend on this stable type while the
/// underlying repository can change from local persistence to CloudKit later.
@MainActor
final class FamilyStore: ObservableObject {
    static let shared = FamilyStore(repository: FamilyRepositoryFactory.makeDefault())

    @Published private(set) var family: Family?
    @Published private(set) var members: [FamilyMember] = []
    @Published private(set) var items: [FamilyItem] = []
    @Published private(set) var skippedOccurrences: [FamilyOccurrenceException] = []
    @Published private(set) var occurrenceOverrides: [FamilyOccurrenceOverride] = []
    @Published private(set) var shoppingItems: [ShoppingItem] = []
    @Published private(set) var giftIdeas: [GiftIdea] = []
    @Published private(set) var christmasGifts: [ChristmasGift] = []
    @Published private(set) var notifications: [FamilyNotification] = []
    @Published private(set) var healthRecords: [HealthRecord] = []
    @Published private(set) var healthPrescriptions: [HealthPrescription] = []
    @Published private(set) var medicationPickups: [MedicationPickup] = []
    @Published private(set) var healthProfileInformation: [HealthProfileInformation] = []
    @Published private(set) var healthReminders: [HealthReminder] = []
    @Published private(set) var messages: [FamilyMessage] = []
    @Published private(set) var persistenceError: String?
    @Published private(set) var lastMutationError: String?

    private let repository: any FamilyRepository
    private var cancellable: AnyCancellable?

    init(repository: any FamilyRepository) {
        self.repository = repository
        refresh()
        cancellable = repository.changePublisher
            .sink { [weak self] in
                Task { @MainActor [weak self] in self?.refresh() }
            }
    }

    func makeMessagingRepository() -> any FamilyMessagingRepository {
        LocalFamilyMessagingRepositoryAdapter(store: repository)
    }

    func refresh() {
        family = repository.family
        members = repository.members
        items = repository.items
        skippedOccurrences = repository.skippedOccurrences
        occurrenceOverrides = repository.occurrenceOverrides
        shoppingItems = repository.shoppingItems
        giftIdeas = repository.giftIdeas
        christmasGifts = repository.christmasGifts
        notifications = repository.notifications
        healthRecords = repository.healthRecords
        healthPrescriptions = repository.healthPrescriptions
        medicationPickups = repository.medicationPickups
        healthProfileInformation = repository.healthProfileInformation
        healthReminders = repository.healthReminders
        messages = repository.messages
        persistenceError = repository.persistenceError
        CalendarWidgetSnapshotWriter.publish(
            familyID: family?.id,
            familyName: family?.name,
            members: members,
            items: items,
            skipping: skippedOccurrences,
            overrides: occurrenceOverrides,
            healthRecords: healthRecords
        )
    }

    func createFamily(name: String, ownerName: String) { repository.createFamily(name: name, ownerName: ownerName); refresh() }
    func renameFamily(name: String) { repository.renameFamily(name: name); refresh() }
    func addChild(name: String) { repository.addChild(name: name); refresh() }
    func addMember(name: String, role: MemberRole = .member) { repository.addMember(name: name, role: role); refresh() }
    func renameMember(id: UUID, name: String) { repository.renameMember(id: id, name: name); refresh() }
    func updateMemberSymbol(id: UUID, symbolName: String?) { repository.updateMemberSymbol(id: id, symbolName: symbolName); refresh() }
    func deleteMember(id: UUID) { repository.deleteMember(id: id); refresh() }
    func renameChild(id: UUID, name: String) { repository.renameChild(id: id, name: name); refresh() }
    func deleteChild(id: UUID) { repository.deleteChild(id: id); refresh() }
    func saveItem(id: UUID?, title: String, details: String?, startsAt: Date, kind: FamilyItemKind,
                  memberID: UUID?, recurring: Bool, reminderOffsets: [Int]) {
        repository.saveItem(id: id, title: title, details: details, startsAt: startsAt,
                            kind: kind, memberID: memberID, recurring: recurring,
                            reminderOffsets: reminderOffsets)
        refresh()
        rescheduleHealthReminders()
    }
    func saveCalendarItem(id: UUID?, title: String, details: String?, startsAt: Date,
                          kind: FamilyItemKind, memberIDs: [UUID], isForEveryone: Bool,
                          responsibleMemberID: UUID?, recurring: Bool, reminderOffsets: [Int],
                          location: String? = nil, latitude: Double? = nil, longitude: Double? = nil, recurrenceFrequency: FamilyRecurrenceFrequency = .none) {
        repository.saveCalendarItem(id: id, title: title, details: details, startsAt: startsAt,
                                    kind: kind, memberIDs: memberIDs, isForEveryone: isForEveryone,
                                    responsibleMemberID: responsibleMemberID, recurring: recurring,
                                    reminderOffsets: reminderOffsets, location: location, latitude: latitude, longitude: longitude, recurrenceFrequency: recurrenceFrequency)
        refresh()
        rescheduleHealthReminders()
    }
    func deleteItem(_ item: FamilyItem) {
        repository.deleteItem(item)
        refresh()
        rescheduleHealthReminders()
    }
    func addShoppingItem(_ title: String) { repository.addShoppingItem(title); refresh() }
    @discardableResult
    func addShoppingItem(_ title: String, category: ShoppingCategory) -> Result<Bool, RepositoryFailure> {
        performShoppingMutation { repository.addShoppingItem(title, category: category) }
    }
    @discardableResult
    func setShoppingItem(_ id: UUID, checked: Bool) -> Result<Bool, RepositoryFailure> {
        performShoppingMutation { repository.setShoppingItem(id, checked: checked) }
    }
    @discardableResult
    func deleteShoppingItem(_ id: UUID) -> Result<Bool, RepositoryFailure> {
        performShoppingMutation { repository.deleteShoppingItem(id) }
    }
    @discardableResult
    func clearCompletedShoppingItems() -> Result<Bool, RepositoryFailure> {
        performShoppingMutation { repository.clearCompletedShoppingItems() }
    }
    @discardableResult
    func clearAllShoppingItems() -> Result<Bool, RepositoryFailure> {
        performShoppingMutation { repository.clearAllShoppingItems() }
    }
    @discardableResult
    func setShoppingItemFavorite(_ title: String, isFavorite: Bool) -> Result<Bool, RepositoryFailure> {
        performShoppingMutation { repository.setShoppingItemFavorite(title, isFavorite: isFavorite) }
    }

    private func performShoppingMutation(
        _ operation: () -> Result<Bool, RepositoryFailure>
    ) -> Result<Bool, RepositoryFailure> {
        let result = operation()
        switch result {
        case .success:
            lastMutationError = nil
        case .failure(let failure):
            lastMutationError = Self.message(for: failure)
        }
        refresh()
        return result
    }
    func addGiftIdea(memberID: UUID, birthdayItemID: UUID, title: String, note: String?) {
        repository.addGiftIdea(memberID: memberID, birthdayItemID: birthdayItemID, title: title, note: note)
        refresh()
    }
    func updateGiftIdea(_ idea: GiftIdea) { repository.updateGiftIdea(idea); refresh() }
    func deleteGiftIdea(_ id: UUID) { repository.deleteGiftIdea(id); refresh() }
    func addChristmasGift(recipient: String, title: String, note: String?, responsibleMemberID: UUID?) { repository.addChristmasGift(recipient: recipient, title: title, note: note, responsibleMemberID: responsibleMemberID); refresh() }
    func updateChristmasGift(_ gift: ChristmasGift) { repository.updateChristmasGift(gift); refresh() }
    func deleteChristmasGift(_ id: UUID) { repository.deleteChristmasGift(id); refresh() }
    func sendMessage(_ text: String, conversationID: String, kind: FamilyConversationKind) {
        repository.sendMessage(text, conversationID: conversationID, kind: kind); refresh()
    }
    func markConversationRead(_ conversationID: String) { repository.markConversationRead(conversationID); refresh() }
    func saveHealthRecord(_ record: HealthRecord) -> Result<Bool, RepositoryFailure> {
        performHealthMutation { repository.saveHealthRecord(record) }
    }
    func deleteHealthRecord(_ id: UUID) -> Result<Bool, RepositoryFailure> {
        performHealthMutation { repository.deleteHealthRecord(id) }
    }
    func saveHealthPrescription(_ prescription: HealthPrescription) -> Result<Bool, RepositoryFailure> {
        performHealthMutation { repository.saveHealthPrescription(prescription) }
    }
    func deleteHealthPrescription(_ id: UUID) -> Result<Bool, RepositoryFailure> {
        performHealthMutation { repository.deleteHealthPrescription(id) }
    }
    func saveMedicationPickup(_ pickup: MedicationPickup) -> Result<Bool, RepositoryFailure> {
        performHealthMutation { repository.saveMedicationPickup(pickup) }
    }
    func deleteMedicationPickup(_ id: UUID) -> Result<Bool, RepositoryFailure> {
        performHealthMutation { repository.deleteMedicationPickup(id) }
    }
    func saveHealthProfileInformation(_ information: HealthProfileInformation) -> Result<Bool, RepositoryFailure> {
        performHealthMutation({ repository.saveHealthProfileInformation(information) }, rescheduleReminders: false)
    }
    func deleteHealthProfileInformation(_ id: UUID) -> Result<Bool, RepositoryFailure> {
        performHealthMutation({ repository.deleteHealthProfileInformation(id) }, rescheduleReminders: false)
    }
    func saveHealthReminder(_ reminder: HealthReminder) -> Result<Bool, RepositoryFailure> {
        performHealthMutation { repository.saveHealthReminder(reminder) }
    }
    func deleteHealthReminder(_ id: UUID) -> Result<Bool, RepositoryFailure> {
        performHealthMutation { repository.deleteHealthReminder(id) }
    }

    private func performHealthMutation(
        _ operation: () -> Result<Bool, RepositoryFailure>,
        rescheduleReminders: Bool = true
    ) -> Result<Bool, RepositoryFailure> {
        let result = operation()
        switch result {
        case .success:
            lastMutationError = nil
        case .failure(let failure):
            lastMutationError = Self.message(for: failure)
        }
        refresh()
        if case .success(true) = result, rescheduleReminders {
            rescheduleHealthReminders()
        }
        return result
    }

    private static func message(for failure: RepositoryFailure) -> String {
        switch failure {
        case .persistence(let message), .validation(let message), .unknown(let message):
            return message
        case .notConfigured:
            return "Familjen är inte konfigurerad."
        case .permissionDenied:
            return "Du saknar behörighet att ändra uppgiften."
        case .unavailable:
            return "Funktionen är tillfälligt otillgänglig."
        case .conflict:
            return "Uppgiften har ändrats på en annan enhet. Uppdatera och försök igen."
        }
    }

    private func rescheduleHealthReminders() {
        guard UserDefaults.standard.bool(forKey: "familjen.localRemindersEnabled") else { return }
        Task {
            await LocalReminderScheduler.schedule(
                for: items,
                skipping: skippedOccurrences,
                overrides: occurrenceOverrides,
                healthReminders: healthReminders
            )
        }
    }
    func markNotificationRead(_ id: UUID) { repository.markNotificationRead(id); refresh() }
}
