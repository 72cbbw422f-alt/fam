import Combine
import Foundation

@MainActor
final class LocalFamilyStore: ObservableObject, FamilyRepository {
    static let shared = LocalFamilyStore()

    @Published private(set) var family: Family?
    @Published private(set) var members: [FamilyMember] = []
    @Published private(set) var items: [FamilyItem] = []
    @Published private(set) var skippedOccurrences: [FamilyOccurrenceException] = []
    @Published private(set) var occurrenceOverrides: [FamilyOccurrenceOverride] = []
    @Published private(set) var shoppingItems: [ShoppingItem] = []
    @Published private(set) var favoriteShoppingItemTitles: [String] = []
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

    private let persistenceFailureMessage = "Ändringen kunde inte sparas. Den kan försvinna om appen stängs."

    var changePublisher: AnyPublisher<Void, Never> {
        objectWillChange.map { _ in () }.eraseToAnyPublisher()
    }

    private let fileURL: URL
    private var persistenceBlockedByCorruption = false

    private func isActiveFamilyMember(_ memberID: UUID?) -> Bool {
        guard let family, let memberID else { return false }
        return members.contains { $0.id == memberID && $0.familyID == family.id }
    }

    private convenience init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.init(fileURL: directory.appendingPathComponent("familjen-local-data.json"))
    }

    /// Injectable file location keeps persistence tests isolated from the user's real app data.
    init(fileURL: URL) {
        self.fileURL = fileURL
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } catch {
            persistenceError = persistenceFailureMessage
        }
        loadFromDisk()
    }

    func createFamily(name: String, ownerName: String) {
        let cleanFamilyName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOwnerName = ownerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard family == nil, !persistenceBlockedByCorruption,
              !cleanFamilyName.isEmpty, cleanFamilyName.count <= 80,
              !cleanOwnerName.isEmpty, cleanOwnerName.count <= 80 else { return }
        let family = Family(id: UUID(), name: cleanFamilyName)
        let owner = FamilyMember(id: UUID(), familyID: family.id,
                                 displayName: cleanOwnerName,
                                 role: .owner, linkedUserID: nil)
        self.family = family
        members = [owner]
        items = []
        skippedOccurrences = []
        occurrenceOverrides = []
        shoppingItems = []
        favoriteShoppingItemTitles = []
        giftIdeas = []
        christmasGifts = []
        notifications = []
        healthRecords = []
        healthPrescriptions = []
        medicationPickups = []
        healthProfileInformation = []
        healthReminders = []
        messages = []
        if !saveToDisk() {
            // Do not expose a newly created family as persisted when the first write failed.
            self.family = nil
            members = []
            items = []
            skippedOccurrences = []
            occurrenceOverrides = []
            shoppingItems = []
            favoriteShoppingItemTitles = []
            giftIdeas = []
            christmasGifts = []
            notifications = []
            healthRecords = []
            healthPrescriptions = []
            medicationPickups = []
            healthProfileInformation = []
            healthReminders = []
            messages = []
        }
    }

    func renameFamily(name: String) {
        guard let family else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80 else { return }
        self.family = Family(id: family.id, name: clean)
        if !saveToDisk() { self.family = family }
    }

    func addChild(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let family, !clean.isEmpty, clean.count <= 80 else { return }
        let previous = members
        members.append(FamilyMember(id: UUID(), familyID: family.id,
                                    displayName: clean,
                                    role: .child, linkedUserID: nil))
        if !saveToDisk() { members = previous }
    }

    func addMember(name: String, role: MemberRole = .member) {
        guard let family else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80, role != .owner else { return }
        let previous = members
        members.append(FamilyMember(id: UUID(), familyID: family.id,
                                    displayName: clean, role: role, linkedUserID: nil))
        if !saveToDisk() { members = previous }
    }

    func renameMember(id: UUID, name: String) {
        guard isActiveFamilyMember(id), let index = members.firstIndex(where: { $0.id == id && $0.role != .owner }) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80 else { return }
        let previous = members[index]
        members[index].displayName = clean
        if !saveToDisk() { members[index] = previous }
    }

    func updateMemberSymbol(id: UUID, symbolName: String?) {
        guard isActiveFamilyMember(id), let index = members.firstIndex(where: { $0.id == id }) else { return }
        let previous = members[index]
        members[index].symbolName = symbolName
        if !saveToDisk() { members[index] = previous }
    }

    func deleteMember(id: UUID) {
        guard let family, isActiveFamilyMember(id),
              members.contains(where: { $0.id == id && $0.role != .owner }) else { return }
        let previousMembers = members
        let previousItems = items
        let previousGiftIdeas = giftIdeas
        let previousChristmasGifts = christmasGifts
        let previousHealthRecords = healthRecords
        let previousPrescriptions = healthPrescriptions
        let previousPickups = medicationPickups
        let previousHealthProfile = healthProfileInformation
        let previousHealthReminders = healthReminders
        let previousMessages = messages

        members.removeAll { $0.id == id }
        // Preserve shared calendar history while removing the deleted member's assignment.
        for index in items.indices where items[index].familyID == family.id {
            items[index].memberIDs.removeAll { $0 == id }
            if items[index].responsibleMemberID == id {
                items[index].responsibleMemberID = nil
            }
        }
        // Health data is member-owned; remove it together with reminders that target it.
        let removedRecordIDs = Set(healthRecords.filter { $0.familyID == family.id && $0.memberID == id }.map(\\.id))
        let removedPrescriptionIDs = Set(healthPrescriptions.filter { $0.familyID == family.id && $0.memberID == id }.map(\\.id))
        let removedPickupIDs = Set(medicationPickups.filter { $0.familyID == family.id && $0.memberID == id }.map(\\.id))
        let removedCalendarIDs = Set(healthRecords.filter {
            $0.familyID == family.id && $0.memberID == id
        }.compactMap(\\.calendarItemID))
        healthRecords.removeAll { $0.familyID == family.id && $0.memberID == id }
        healthPrescriptions.removeAll { $0.familyID == family.id && $0.memberID == id }
        medicationPickups.removeAll { $0.familyID == family.id && $0.memberID == id }
        healthProfileInformation.removeAll { $0.familyID == family.id && $0.memberID == id }
        healthReminders.removeAll { reminder in
            guard reminder.familyID == family.id else { return false }
            if reminder.memberID == id { return true }
            switch reminder.targetType {
            case .record: return reminder.targetID.map { removedRecordIDs.contains($0) } ?? false
            case .prescriptionRenewal: return reminder.targetID.map { removedPrescriptionIDs.contains($0) } ?? false
            case .medicationPickup: return reminder.targetID.map { removedPickupIDs.contains($0) } ?? false
            case .custom: return false
            }
        }
        // A calendar item can be referenced by more than one health record.
        // Keep it while any surviving record still points to it.
        let stillReferencedCalendarIDs = Set(healthRecords
            .filter { $0.familyID == family.id }
            .compactMap(\.calendarItemID))
        items.removeAll {
            $0.familyID == family.id &&
            removedCalendarIDs.contains($0.id) &&
            !stillReferencedCalendarIDs.contains($0.id)
        }
        giftIdeas.removeAll { $0.memberID == id }
        for index in christmasGifts.indices where christmasGifts[index].responsibleMemberID == id {
            christmasGifts[index].responsibleMemberID = nil
        }
        messages.removeAll { $0.senderID == id }

        if !saveToDisk() {
            members = previousMembers
            items = previousItems
            giftIdeas = previousGiftIdeas
            christmasGifts = previousChristmasGifts
            healthRecords = previousHealthRecords
            healthPrescriptions = previousPrescriptions
            medicationPickups = previousPickups
            healthProfileInformation = previousHealthProfile
            healthReminders = previousHealthReminders
            messages = previousMessages
        }
    }

    func renameChild(id: UUID, name: String) { renameMember(id: id, name: name) }
    func deleteChild(id: UUID) { deleteMember(id: id) }

    func saveItem(id: UUID?, title: String, details: String?, startsAt: Date,
                  kind: FamilyItemKind, memberID: UUID?, recurring: Bool, reminderOffsets: [Int]) {
        saveCalendarItem(id: id, title: title, details: details, startsAt: startsAt,
                         kind: kind, memberIDs: memberID.map { [$0] } ?? [],
                         isForEveryone: false, responsibleMemberID: nil,
                         recurring: recurring, reminderOffsets: reminderOffsets, location: nil,
                         recurrenceFrequency: recurring ? .yearly : .none)
    }

    func saveCalendarItem(id: UUID?, title: String, details: String?, startsAt: Date,
                          kind: FamilyItemKind, memberIDs: [UUID], isForEveryone: Bool,
                          responsibleMemberID: UUID?, recurring: Bool, reminderOffsets: [Int],
                          location: String? = nil, latitude: Double? = nil, longitude: Double? = nil, recurrenceFrequency: FamilyRecurrenceFrequency = .none) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 160 else { return .failure(.validation("Ange en rubrik på 1–160 tecken.")) }
        guard Self.hasFiniteTimestamp(startsAt) else {
            return .failure(.validation("Aktivitetens datum är ogiltigt."))
        }
        guard Self.hasValidCoordinates(latitude: latitude, longitude: longitude) else {
            return .failure(.validation("Platsens koordinater är ogiltiga eller ofullständiga."))
        }

        var seenMemberIDs = Set<UUID>()
        let validMemberIDs = memberIDs.filter { memberID in
            isActiveFamilyMember(memberID) && seenMemberIDs.insert(memberID).inserted
        }
        let validResponsibleID = members.first(where: {
            $0.id == responsibleMemberID && $0.familyID == family.id && $0.role != .child
        })?.id

        let previousItems = items
        let previousSkippedOccurrences = skippedOccurrences
        let previousOccurrenceOverrides = occurrenceOverrides
        let previousHealthRecords = healthRecords
        if let id, let index = items.firstIndex(where: { $0.id == id && $0.familyID == family.id }) {
            let previousSeriesStart = items[index].startsAt
            let previousFrequency = items[index].recurrenceFrequency
            items[index].title = clean
            items[index].details = details
            items[index].location = location
            items[index].latitude = latitude
            items[index].longitude = longitude
            items[index].startsAt = startsAt
            items[index].kind = kind
            items[index].memberIDs = isForEveryone ? [] : validMemberIDs
            items[index].isForEveryone = isForEveryone
            items[index].responsibleMemberID = validResponsibleID
            items[index].recurrenceFrequency = recurrenceFrequency == .none && recurring ? .yearly : recurrenceFrequency
            items[index].isRecurringYearly = items[index].recurrenceFrequency == .yearly
            items[index].reminderOffsets = reminderOffsets
            if previousSeriesStart != startsAt || previousFrequency != items[index].recurrenceFrequency {
                skippedOccurrences.removeAll { $0.seriesID == id }
                occurrenceOverrides.removeAll { $0.seriesID == id }
            }
            if let healthIndex = healthRecords.firstIndex(where: { $0.calendarItemID == id && $0.familyID == family.id }) {
                if kind == .healthVisit, let memberID = validMemberIDs.first {
                    healthRecords[healthIndex].title = clean
                    healthRecords[healthIndex].startsAt = startsAt
                    healthRecords[healthIndex].memberID = memberID
                    healthRecords[healthIndex].notes = details
                    healthRecords[healthIndex].location = location
                    healthRecords[healthIndex].latitude = latitude
                    healthRecords[healthIndex].longitude = longitude
                    healthRecords[healthIndex].updatedAt = .now
                } else {
                    healthRecords[healthIndex].calendarItemID = nil
                    healthRecords[healthIndex].status = .cancelled
                    healthRecords[healthIndex].updatedAt = .now
                }
            }
        } else {
            items.append(FamilyItem(id: UUID(), familyID: family.id, title: clean,
                                    details: details, startsAt: startsAt, endsAt: nil,
                                    kind: kind, memberID: nil,
                                    isRecurringYearly: recurrenceFrequency == .yearly || (recurrenceFrequency == .none && recurring),
                                    reminderOffsets: reminderOffsets,

                                    memberIDs: isForEveryone ? [] : validMemberIDs,
                                    isForEveryone: isForEveryone,
                                    responsibleMemberID: validResponsibleID,
                                    location: location,
                                    latitude: latitude,
                                    longitude: longitude,
                                    recurrenceFrequency: recurrenceFrequency == .none && recurring ? .yearly : recurrenceFrequency))
        }
        guard saveToDisk() else {
            items = previousItems
            skippedOccurrences = previousSkippedOccurrences
            occurrenceOverrides = previousOccurrenceOverrides
            healthRecords = previousHealthRecords
            return .failure(.persistence(persistenceError ?? "Kalenderaktiviteten kunde inte sparas."))
        }
        return .success(true)
    }

    func deleteItem(_ item: FamilyItem) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard item.familyID == family.id,
              items.contains(where: { $0.id == item.id && $0.familyID == family.id }) else {
            return .success(false)
        }
        let previousItems = items
        let previousSkippedOccurrences = skippedOccurrences
        let previousOccurrenceOverrides = occurrenceOverrides
        let previousHealthRecords = healthRecords
        let previousGiftIdeas = giftIdeas
        items.removeAll { $0.id == item.id }
        // Gift ideas are scoped to a birthday calendar item; never persist orphaned ideas.
        giftIdeas.removeAll { $0.birthdayItemID == item.id }
        skippedOccurrences.removeAll { $0.seriesID == item.id }
        occurrenceOverrides.removeAll { $0.seriesID == item.id }
        // A calendar deletion cancels the linked health appointment but keeps its history.
        for index in healthRecords.indices where healthRecords[index].familyID == family.id && healthRecords[index].calendarItemID == item.id {
            healthRecords[index].calendarItemID = nil
            healthRecords[index].status = .cancelled
            healthRecords[index].updatedAt = .now
        }
        if !saveToDisk() {
            items = previousItems
            skippedOccurrences = previousSkippedOccurrences
            occurrenceOverrides = previousOccurrenceOverrides
            healthRecords = previousHealthRecords
            giftIdeas = previousGiftIdeas
            return .failure(.persistence(persistenceError ?? "Kalenderaktiviteten kunde inte tas bort."))
        }
        return .success(true)
    }

    func saveOccurrenceOverride(seriesID: UUID, occurrenceDate: Date, item: FamilyItem) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard items.contains(where: { $0.id == seriesID && $0.familyID == family.id }),
              item.familyID == family.id,
              Self.hasFiniteTimestamp(occurrenceDate),
              Self.hasFiniteTimestamp(item.startsAt),
              Self.hasValidCoordinates(latitude: item.latitude, longitude: item.longitude),
              Set(item.memberIDs).count == item.memberIDs.count,
              item.memberIDs.allSatisfy({ isActiveFamilyMember($0) }),
              item.responsibleMemberID.map({ responsibleID in
                  members.contains {
                      $0.id == responsibleID && $0.familyID == family.id && $0.role != .child
                  }
              }) ?? true else {
            return .failure(.validation("Aktiviteten eller deltagarkopplingen är ogiltig."))
        }
        let previousOverrides = occurrenceOverrides
        let previousSkippedOccurrences = skippedOccurrences
        let calendar = Calendar.current

        // Editing a skipped occurrence explicitly restores it. A skip and an
        // override for the same original date must never coexist.
        skippedOccurrences.removeAll {
            $0.seriesID == seriesID && calendar.isDate($0.occurrenceDate, inSameDayAs: occurrenceDate)
        }
        occurrenceOverrides.removeAll {
            $0.seriesID == seriesID && calendar.isDate($0.occurrenceDate, inSameDayAs: occurrenceDate)
        }
        occurrenceOverrides.append(FamilyOccurrenceOverride(
            seriesID: seriesID, occurrenceDate: occurrenceDate, item: item
        ))

        guard saveToDisk() else {
            occurrenceOverrides = previousOverrides
            skippedOccurrences = previousSkippedOccurrences
            return .failure(.persistence(persistenceError ?? "Ändringen av kalenderförekomsten kunde inte sparas."))
        }
        return .success(true)
    }

    func skipOccurrence(of item: FamilyItem) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard item.familyID == family.id,
              let series = items.first(where: { $0.id == item.id && $0.familyID == family.id }) else {
            return .success(false)
        }
        guard series.recurrenceFrequency != .none || series.isRecurringYearly else {
            return deleteItem(item)
        }
        guard !skippedOccurrences.contains(where: {
            $0.seriesID == item.id && Calendar.current.isDate($0.occurrenceDate, inSameDayAs: item.startsAt)
        }) else { return .success(false) }
        let previous = skippedOccurrences
        skippedOccurrences.append(FamilyOccurrenceException(seriesID: item.id, occurrenceDate: item.startsAt))
        guard saveToDisk() else {
            skippedOccurrences = previous
            return .failure(.persistence(persistenceError ?? "Förekomsten kunde inte hoppas över."))
        }
        return .success(true)
    }

    func addShoppingItem(_ title: String) {
        addShoppingItem(title, category: .other)
    }

    func addShoppingItem(_ title: String, category: ShoppingCategory) -> Result<Bool, RepositoryFailure> {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let family else { return .failure(.notConfigured) }
        guard !clean.isEmpty, clean.count <= 160 else { return .failure(.validation("Ange en vara på 1–160 tecken.")) }
        let previous = shoppingItems
        shoppingItems.append(ShoppingItem(id: UUID(), listID: family.id,
                                          title: clean, isChecked: false,
                                          createdAt: .now, category: category))
        guard saveToDisk() else {
            shoppingItems = previous
            return .failure(.persistence(persistenceError ?? "Varan kunde inte sparas."))
        }
        return .success(true)
    }

    func setShoppingItem(_ id: UUID, checked: Bool) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard let index = shoppingItems.firstIndex(where: { $0.id == id && $0.listID == family.id }) else { return .success(false) }
        guard shoppingItems[index].isChecked != checked else { return .success(false) }
        let previous = shoppingItems[index].isChecked
        shoppingItems[index].isChecked = checked
        guard saveToDisk() else {
            shoppingItems[index].isChecked = previous
            return .failure(.persistence(persistenceError ?? "Varans status kunde inte sparas."))
        }
        return .success(true)
    }

    func deleteShoppingItem(_ id: UUID) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard shoppingItems.contains(where: { $0.id == id && $0.listID == family.id }) else { return .success(false) }
        let previous = shoppingItems
        shoppingItems.removeAll { $0.id == id && $0.listID == family.id }
        guard saveToDisk() else {
            shoppingItems = previous
            return .failure(.persistence(persistenceError ?? "Varan kunde inte tas bort."))
        }
        return .success(true)
    }

    func clearCompletedShoppingItems() -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        let previous = shoppingItems
        shoppingItems.removeAll { $0.listID == family.id && $0.isChecked }
        guard shoppingItems != previous else { return .success(false) }
        guard saveToDisk() else {
            shoppingItems = previous
            return .failure(.persistence(persistenceError ?? "Färdiga varor kunde inte rensas."))
        }
        return .success(true)
    }

    func clearAllShoppingItems() -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard shoppingItems.contains(where: { $0.listID == family.id }) else { return .success(false) }
        let previous = shoppingItems
        shoppingItems.removeAll { $0.listID == family.id }
        guard saveToDisk() else {
            shoppingItems = previous
            return .failure(.persistence(persistenceError ?? "Inköpslistan kunde inte rensas."))
        }
        return .success(true)
    }

    func setShoppingItemFavorite(_ title: String, isFavorite: Bool) -> Result<Bool, RepositoryFailure> {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Favorites belong to an initialized family snapshot, never to an orphaned store.
        guard family != nil else { return .failure(.notConfigured) }
        guard !clean.isEmpty, clean.count <= 160 else { return .failure(.validation("Ange ett giltigt favoritsökord.")) }
        let previous = favoriteShoppingItemTitles
        if isFavorite {
            guard !favoriteShoppingItemTitles.contains(where: {
                $0.caseInsensitiveCompare(clean) == .orderedSame
            }) else { return .success(false) }
            favoriteShoppingItemTitles.append(clean)
        } else {
            favoriteShoppingItemTitles.removeAll {
                $0.caseInsensitiveCompare(clean) == .orderedSame
            }
            guard favoriteShoppingItemTitles != previous else { return .success(false) }
        }
        favoriteShoppingItemTitles.sort {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        guard saveToDisk() else {
            favoriteShoppingItemTitles = previous
            return .failure(.persistence(persistenceError ?? "Favoriten kunde inte sparas."))
        }
        return .success(true)
    }

    func addGiftIdea(memberID: UUID, birthdayItemID: UUID, title: String, note: String?) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isActiveFamilyMember(memberID),
              items.contains(where: { $0.id == birthdayItemID && $0.familyID == family?.id && $0.kind == .birthday }),
              !clean.isEmpty, clean.count <= 160 else { return }
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = giftIdeas
        giftIdeas.append(GiftIdea(memberID: memberID, birthdayItemID: birthdayItemID,
                                  title: clean, note: cleanNote?.isEmpty == true ? nil : cleanNote))
        if !saveToDisk() { giftIdeas = previous }
    }

    func updateGiftIdea(_ idea: GiftIdea) {
        guard let index = giftIdeas.firstIndex(where: { $0.id == idea.id }),
              isActiveFamilyMember(idea.memberID),
              items.contains(where: { $0.id == idea.birthdayItemID && $0.familyID == family?.id && $0.kind == .birthday }) else { return }
        let clean = idea.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 160 else { return }
        let previous = giftIdeas[index]
        var updated = idea
        updated.title = clean
        let cleanNote = idea.note?.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.note = cleanNote?.isEmpty == true ? nil : cleanNote
        giftIdeas[index] = updated
        if !saveToDisk() { giftIdeas[index] = previous }
    }

    func deleteGiftIdea(_ id: UUID) {
        let previous = giftIdeas
        giftIdeas.removeAll { $0.id == id }
        if !saveToDisk() { giftIdeas = previous }
    }


    func addChristmasGift(recipient: String, title: String, note: String?, responsibleMemberID: UUID?) {
        let cleanRecipient = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRecipient.isEmpty, cleanRecipient.count <= 100,
              !cleanTitle.isEmpty, cleanTitle.count <= 160 else { return }
        let validResponsibleID = members.first(where: { $0.id == responsibleMemberID && $0.familyID == family?.id })?.id
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = christmasGifts
        christmasGifts.append(ChristmasGift(recipient: cleanRecipient, title: cleanTitle,
            note: cleanNote?.isEmpty == true ? nil : cleanNote, responsibleMemberID: validResponsibleID))
        if !saveToDisk() { christmasGifts = previous }
    }

    func updateChristmasGift(_ gift: ChristmasGift) {
        guard let index = christmasGifts.firstIndex(where: { $0.id == gift.id }) else { return }
        let recipient = gift.recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = gift.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipient.isEmpty, recipient.count <= 100, !title.isEmpty, title.count <= 160 else { return }
        let previous = christmasGifts[index]
        var updated = gift
        updated.recipient = recipient
        updated.title = title
        let cleanNote = gift.note?.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.note = cleanNote?.isEmpty == true ? nil : cleanNote
        updated.responsibleMemberID = members.first(where: { $0.id == gift.responsibleMemberID && $0.familyID == family?.id })?.id
        christmasGifts[index] = updated
        if !saveToDisk() { christmasGifts[index] = previous }
    }

    func deleteChristmasGift(_ id: UUID) {
        let previous = christmasGifts
        christmasGifts.removeAll { $0.id == id }
        if !saveToDisk() { christmasGifts = previous }
    }

    func sendMessage(_ text: String, conversationID: String, kind: FamilyConversationKind) -> Result<Bool, RepositoryFailure> {
        guard let family,
              let senderID = members.first(where: { $0.familyID == family.id && $0.role == .owner })?.id else {
            return .failure(.notConfigured)
        }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 4000 else {
            return .failure(.validation("Skriv ett meddelande på 1–4000 tecken."))
        }
        let previous = messages
        messages.append(FamilyMessage(id: UUID(), conversationID: conversationID,
                                      kind: kind, senderID: senderID, text: clean,
                                      sentAt: .now, readAt: nil))
        guard saveToDisk() else {
            messages = previous
            return .failure(.persistence(persistenceError ?? "Meddelandet kunde inte sparas."))
        }
        return .success(true)
    }

    func markConversationRead(_ conversationID: String) -> Result<Bool, RepositoryFailure> {
        let previous = messages
        var changed = false
        for index in messages.indices where messages[index].conversationID == conversationID
            && messages[index].readAt == nil {
            messages[index].readAt = .now
            changed = true
        }
        guard changed else { return .success(false) }
        guard saveToDisk() else {
            messages = previous
            return .failure(.persistence(persistenceError ?? "Lässtatus kunde inte sparas."))
        }
        return .success(true)
    }

    func markNotificationRead(_ id: UUID) {
        guard let index = notifications.firstIndex(where: { $0.id == id }) else { return }
        let previous = notifications[index].readAt
        notifications[index].readAt = .now
        if !saveToDisk() { notifications[index].readAt = previous }
    }


    // MARK: - Health records

    func saveHealthRecord(_ record: HealthRecord) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard record.familyID == family.id, isActiveFamilyMember(record.memberID) else {
            return .failure(.validation("Hälsoposten eller familjemedlemmen är ogiltig."))
        }
        guard Self.hasFiniteTimestamp(record.startsAt) else {
            return .failure(.validation("Hälsopostens datum är ogiltigt."))
        }
        let title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 160 else { return .failure(.validation("Ange en rubrik på 1–160 tecken.")) }
        let hasLatitude = record.latitude != nil
        let hasLongitude = record.longitude != nil
        guard hasLatitude == hasLongitude else { return .failure(.validation("Platsens koordinater måste anges tillsammans.")) }
        if let latitude = record.latitude, let longitude = record.longitude {
            guard latitude.isFinite, longitude.isFinite,
                  (-90...90).contains(latitude), (-180...180).contains(longitude) else { return .failure(.validation("Platsens koordinater är ogiltiga.")) }
        }

        let existingRecord = healthRecords.first { $0.id == record.id && $0.familyID == family.id }
        let previousCalendarID = existingRecord?.calendarItemID
        if record.type == .appointment || record.type == .followUp {
            let requestedCalendarID = record.calendarItemID ?? previousCalendarID
            if let requestedCalendarID,
               let existingItem = items.first(where: { $0.id == requestedCalendarID && $0.familyID == family.id }),
               existingItem.kind != .healthVisit {
                return .failure(.validation("Kalenderkopplingen används redan av en annan aktivitet."))
            }
        }
        var updated = record
        updated.title = title
        updated.provider = Self.cleaned(updated.provider, limit: 120)
        updated.clinic = Self.cleaned(updated.clinic, limit: 160)
        updated.location = Self.cleaned(updated.location, limit: 160)
        updated.address = Self.cleaned(updated.address, limit: 240)
        updated.notes = Self.cleaned(updated.notes, limit: 4000)
        updated.reminderOffsets = Array(Set(updated.reminderOffsets.filter { $0 >= 0 })).sorted(by: >)
        updated.updatedAt = .now
        let previousRecords = healthRecords
        let previousItems = items
        let previousReminders = healthReminders

        if updated.type == .appointment || updated.type == .followUp {
            // Reuse the persisted link when callers update a record without carrying
            // its calendar ID; otherwise a new event would orphan the old one.
            let calendarID = updated.calendarItemID ?? previousCalendarID ?? UUID()
            updated.calendarItemID = calendarID
            let linkedMemberIDs = Set(healthRecords
                .filter {
                    $0.familyID == family.id &&
                    $0.id != updated.id &&
                    $0.calendarItemID == calendarID
                }
                .map(\.memberID)
                .union([updated.memberID]))
            let calendarItem = FamilyItem(
                id: calendarID, familyID: family.id, title: title, details: updated.notes,
                startsAt: updated.startsAt, endsAt: nil, kind: .healthVisit,
                memberID: updated.memberID, isRecurringYearly: false,
                reminderOffsets: updated.reminderOffsets,
                memberIDs: linkedMemberIDs.sorted { $0.uuidString < $1.uuidString },
                isForEveryone: false, responsibleMemberID: nil,
                location: updated.address ?? updated.location,
                latitude: updated.latitude,
                longitude: updated.longitude,
                recurrenceFrequency: FamilyRecurrenceFrequency.none
            )
            if let itemIndex = items.firstIndex(where: { $0.id == calendarID && $0.familyID == family.id }) {
                items[itemIndex] = calendarItem
            } else {
                items.append(calendarItem)
            }
        } else {
            updated.calendarItemID = nil
        }

        if let index = healthRecords.firstIndex(where: { $0.id == record.id && $0.familyID == family.id }) {
            healthRecords[index] = updated
        } else {
            healthRecords.append(updated)
        }

        // Keep record-linked reminders aligned when the record is reassigned.
        for index in healthReminders.indices where
            healthReminders[index].familyID == family.id &&
            healthReminders[index].targetType == .record &&
            healthReminders[index].targetID == updated.id {
            healthReminders[index].memberID = updated.memberID
            healthReminders[index].visibility = updated.visibility
            healthReminders[index].updatedAt = .now
        }

        // Remove an obsolete linked event only when no other health record uses it.
        if let previousCalendarID, previousCalendarID != updated.calendarItemID,
           !healthRecords.contains(where: { $0.id != updated.id && $0.familyID == family.id && $0.calendarItemID == previousCalendarID }) {
            items.removeAll { $0.id == previousCalendarID && $0.familyID == family.id }
        }

        guard saveToDisk() else {
            healthRecords = previousRecords
            items = previousItems
            healthReminders = previousReminders
            return .failure(.persistence(persistenceError ?? "Hälsoposten kunde inte sparas."))
        }
        return .success(true)
    }

    func deleteHealthRecord(_ id: UUID) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard healthRecords.contains(where: { $0.id == id && $0.familyID == family.id }) else { return .success(false) }
        let previousRecords = healthRecords
        let previousItems = items
        let previousReminders = healthReminders
        let linkedCalendarID = healthRecords.first(where: { $0.id == id })?.calendarItemID
        healthRecords.removeAll { $0.id == id && $0.familyID == family.id }
        if let linkedCalendarID,
           !healthRecords.contains(where: {
               $0.familyID == family.id && $0.calendarItemID == linkedCalendarID
           }) {
            items.removeAll { $0.id == linkedCalendarID && $0.familyID == family.id }
        }
        // Record-specific reminders must not outlive the health record they describe.
        healthReminders.removeAll { $0.familyID == family.id && $0.targetType == .record && $0.targetID == id }
        guard saveToDisk() else {
            healthRecords = previousRecords
            items = previousItems
            healthReminders = previousReminders
            return .failure(.persistence(persistenceError ?? "Hälsoposten kunde inte tas bort."))
        }
        return .success(true)
    }

    func saveHealthPrescription(_ prescription: HealthPrescription) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard prescription.familyID == family.id, isActiveFamilyMember(prescription.memberID) else {
            return .failure(.validation("Receptet eller familjemedlemmen är ogiltig."))
        }
        let name = prescription.medicationName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 160,
              prescription.remainingRepeats.map({ $0 >= 0 }) ?? true else {
            return .failure(.validation("Ange ett giltigt läkemedelsnamn och antal uttag."))
        }
        guard prescription.prescriptionValidUntil.map(Self.hasFiniteTimestamp) ?? true,
              prescription.renewalDueAt.map(Self.hasFiniteTimestamp) ?? true else {
            return .failure(.validation("Receptets datum är ogiltigt."))
        }
        if let existing = healthPrescriptions.first(where: {
            $0.id == prescription.id && $0.familyID == family.id
        }), existing.memberID != prescription.memberID,
           medicationPickups.contains(where: {
               $0.familyID == family.id && $0.prescriptionID == prescription.id
           }) {
            return .failure(.validation("Receptets familjemedlem kan inte ändras medan läkemedelsuttag är kopplade till receptet."))
        }
        var updated = prescription
        updated.medicationName = name
        updated.notes = Self.cleaned(updated.notes, limit: 2000)
        updated.updatedAt = .now
        let previousPrescriptions = healthPrescriptions
        let previousReminders = healthReminders
        if let index = healthPrescriptions.firstIndex(where: { $0.id == prescription.id && $0.familyID == family.id }) {
            healthPrescriptions[index] = updated
        } else {
            healthPrescriptions.append(updated)
        }
        let renewalIsActive = updated.renewalStatus == .due || updated.renewalStatus == .requested
        upsertLinkedHealthReminder(
            targetType: .prescriptionRenewal, targetID: updated.id, memberID: updated.memberID,
            title: "Receptförnyelse", firesAt: renewalIsActive ? updated.renewalDueAt : nil,
            visibility: updated.visibility
        )
        guard saveToDisk() else {
            healthPrescriptions = previousPrescriptions
            healthReminders = previousReminders
            return .failure(.persistence(persistenceError ?? "Receptet kunde inte sparas."))
        }
        return .success(true)
    }

    func deleteHealthPrescription(_ id: UUID) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard healthPrescriptions.contains(where: { $0.id == id && $0.familyID == family.id }) else { return .success(false) }
        let previousPrescriptions = healthPrescriptions
        let previousPickups = medicationPickups
        let previousReminders = healthReminders
        healthPrescriptions.removeAll { $0.id == id && $0.familyID == family.id }
        // Preserve pickup history; detach it from the deleted prescription.
        for index in medicationPickups.indices where medicationPickups[index].familyID == family.id && medicationPickups[index].prescriptionID == id {
            medicationPickups[index].prescriptionID = nil
        }
        healthReminders.removeAll { $0.familyID == family.id && $0.targetType == .prescriptionRenewal && $0.targetID == id }
        guard saveToDisk() else {
            healthPrescriptions = previousPrescriptions
            medicationPickups = previousPickups
            healthReminders = previousReminders
            return .failure(.persistence(persistenceError ?? "Receptet kunde inte tas bort."))
        }
        return .success(true)
    }

    func saveMedicationPickup(_ pickup: MedicationPickup) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard pickup.familyID == family.id, isActiveFamilyMember(pickup.memberID) else {
            return .failure(.validation("Uthämtningen eller familjemedlemmen är ogiltig."))
        }
        let name = pickup.medicationName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 160 else { return .failure(.validation("Ange ett läkemedelsnamn på 1–160 tecken.")) }
        guard Self.hasFiniteTimestamp(pickup.dueAt) else {
            return .failure(.validation("Uthämtningens datum är ogiltigt."))
        }
        if let prescriptionID = pickup.prescriptionID {
            guard healthPrescriptions.contains(where: {
                $0.id == prescriptionID && $0.familyID == family.id && $0.memberID == pickup.memberID
            }) else { return .failure(.validation("Det kopplade receptet tillhör inte familjemedlemmen.")) }
        }
        var updated = pickup
        updated.medicationName = name
        updated.updatedAt = .now
        let previousPickups = medicationPickups
        let previousReminders = healthReminders
        if let index = medicationPickups.firstIndex(where: { $0.id == pickup.id && $0.familyID == family.id }) {
            medicationPickups[index] = updated
        } else {
            medicationPickups.append(updated)
        }
        upsertLinkedHealthReminder(
            targetType: .medicationPickup, targetID: updated.id, memberID: updated.memberID,
            title: "Läkemedel att hämta",
            firesAt: updated.status == .planned ? updated.dueAt : nil,
            visibility: updated.visibility
        )
        guard saveToDisk() else {
            medicationPickups = previousPickups
            healthReminders = previousReminders
            return .failure(.persistence(persistenceError ?? "Uthämtningen kunde inte sparas."))
        }
        return .success(true)
    }

    func deleteMedicationPickup(_ id: UUID) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard medicationPickups.contains(where: { $0.id == id && $0.familyID == family.id }) else { return .success(false) }
        let previousPickups = medicationPickups
        let previousReminders = healthReminders
        medicationPickups.removeAll { $0.id == id && $0.familyID == family.id }
        healthReminders.removeAll { $0.familyID == family.id && $0.targetType == .medicationPickup && $0.targetID == id }
        guard saveToDisk() else {
            medicationPickups = previousPickups
            healthReminders = previousReminders
            return .failure(.persistence(persistenceError ?? "Uthämtningen kunde inte tas bort."))
        }
        return .success(true)
    }

    func saveHealthProfileInformation(_ information: HealthProfileInformation) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard information.familyID == family.id, isActiveFamilyMember(information.memberID) else {
            return .failure(.validation("Informationen eller familjemedlemmen är ogiltig."))
        }
        let title = information.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 160 else { return .failure(.validation("Ange en rubrik på 1–160 tecken.")) }
        var updated = information
        updated.title = title
        updated.details = Self.cleaned(updated.details, limit: 4000)
        updated.updatedAt = .now
        let previous = healthProfileInformation
        if let index = healthProfileInformation.firstIndex(where: { $0.id == information.id && $0.familyID == family.id }) {
            healthProfileInformation[index] = updated
        } else {
            healthProfileInformation.append(updated)
        }
        guard saveToDisk() else {
            healthProfileInformation = previous
            return .failure(.persistence(persistenceError ?? "Informationen kunde inte sparas."))
        }
        return .success(true)
    }

    func deleteHealthProfileInformation(_ id: UUID) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard healthProfileInformation.contains(where: { $0.id == id && $0.familyID == family.id }) else { return .success(false) }
        let previous = healthProfileInformation
        healthProfileInformation.removeAll { $0.id == id && $0.familyID == family.id }
        guard saveToDisk() else {
            healthProfileInformation = previous
            return .failure(.persistence(persistenceError ?? "Informationen kunde inte tas bort."))
        }
        return .success(true)
    }

    func saveHealthReminder(_ reminder: HealthReminder) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard reminder.familyID == family.id, isActiveFamilyMember(reminder.memberID) else {
            return .failure(.validation("Påminnelsen eller familjemedlemmen är ogiltig."))
        }
        guard Self.hasFiniteTimestamp(reminder.firesAt) else {
            return .failure(.validation("Påminnelsens datum är ogiltigt."))
        }
        let linkedTargetIsValid: Bool
        switch reminder.targetType {
        case .record:
            linkedTargetIsValid = reminder.targetID.map { targetID in
                healthRecords.contains { $0.id == targetID && $0.familyID == family.id && $0.memberID == reminder.memberID }
            } ?? false
        case .prescriptionRenewal:
            linkedTargetIsValid = reminder.targetID.map { targetID in
                healthPrescriptions.contains { $0.id == targetID && $0.familyID == family.id && $0.memberID == reminder.memberID }
            } ?? false
        case .medicationPickup:
            linkedTargetIsValid = reminder.targetID.map { targetID in
                medicationPickups.contains { $0.id == targetID && $0.familyID == family.id && $0.memberID == reminder.memberID }
            } ?? false
        case .custom:
            linkedTargetIsValid = reminder.targetID == nil
        }
        guard linkedTargetIsValid else { return .failure(.validation("Påminnelsens kopplade post kunde inte hittas.")) }
        if reminder.targetType != .custom,
           healthReminders.contains(where: {
               $0.familyID == family.id &&
               $0.id != reminder.id &&
               $0.targetType == reminder.targetType &&
               $0.targetID == reminder.targetID
           }) {
            return .failure(.validation("Det finns redan en påminnelse kopplad till den här posten."))
        }
        let title = reminder.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 160 else { return .failure(.validation("Ange en rubrik på 1–160 tecken.")) }
        var updated = reminder
        updated.title = title
        updated.updatedAt = .now
        let previous = healthReminders
        if let index = healthReminders.firstIndex(where: { $0.id == reminder.id && $0.familyID == family.id }) {
            healthReminders[index] = updated
        } else {
            healthReminders.append(updated)
        }
        guard saveToDisk() else {
            healthReminders = previous
            return .failure(.persistence(persistenceError ?? "Påminnelsen kunde inte sparas."))
        }
        return .success(true)
    }

    func deleteHealthReminder(_ id: UUID) -> Result<Bool, RepositoryFailure> {
        guard let family else { return .failure(.notConfigured) }
        guard healthReminders.contains(where: { $0.id == id && $0.familyID == family.id }) else { return .success(false) }
        let previous = healthReminders
        healthReminders.removeAll { $0.id == id && $0.familyID == family.id }
        guard saveToDisk() else {
            healthReminders = previous
            return .failure(.persistence(persistenceError ?? "Påminnelsen kunde inte tas bort."))
        }
        return .success(true)
    }

    private func upsertLinkedHealthReminder(
        targetType: HealthReminderTarget,
        targetID: UUID,
        memberID: UUID,
        title: String,
        firesAt: Date?,
        visibility: HealthVisibility
    ) {
        guard let family else { return }
        if let index = healthReminders.firstIndex(where: {
            $0.familyID == family.id && $0.targetType == targetType && $0.targetID == targetID
        }) {
            guard let firesAt else {
                healthReminders.remove(at: index)
                return
            }
            healthReminders[index].memberID = memberID
            healthReminders[index].title = title
            healthReminders[index].firesAt = firesAt
            healthReminders[index].isEnabled = true
            healthReminders[index].visibility = visibility
            healthReminders[index].updatedAt = .now
        } else if let firesAt {
            healthReminders.append(HealthReminder(
                familyID: family.id, memberID: memberID,
                targetType: targetType, targetID: targetID, title: title,
                firesAt: firesAt, isEnabled: true, visibility: visibility
            ))
        }
    }

    private static func hasFiniteTimestamp(_ date: Date) -> Bool {
        date.timeIntervalSince1970.isFinite
    }

    private static func hasValidCoordinates(latitude: Double?, longitude: Double?) -> Bool {
        guard (latitude == nil) == (longitude == nil) else { return false }
        guard let latitude, let longitude else { return true }
        return latitude.isFinite && longitude.isFinite &&
            (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    private static func cleaned(_ value: String?, limit: Int) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(limit))
    }

    private struct Snapshot: Codable {
        var family: Family?
        var members: [FamilyMember]
        var items: [FamilyItem]
        var shoppingItems: [ShoppingItem]
        var favoriteShoppingItemTitles: [String]? = nil
        var notifications: [FamilyNotification]
        var messages: [FamilyMessage]?
        var skippedOccurrences: [FamilyOccurrenceException]? = nil
        var occurrenceOverrides: [FamilyOccurrenceOverride]? = nil
        var giftIdeas: [GiftIdea]? = nil
        var christmasGifts: [ChristmasGift]? = nil
        var healthRecords: [HealthRecord]? = nil
        var healthPrescriptions: [HealthPrescription]? = nil
        var medicationPickups: [MedicationPickup]? = nil
        var healthProfileInformation: [HealthProfileInformation]? = nil
        var healthReminders: [HealthReminder]? = nil
    }

    private func snapshotHasValidFamilyIntegrity(_ snapshot: Snapshot) -> Bool {
        guard let family = snapshot.family else {
            return snapshot.members.isEmpty && snapshot.items.isEmpty &&
                (snapshot.skippedOccurrences ?? []).isEmpty &&
                (snapshot.occurrenceOverrides ?? []).isEmpty &&
                (snapshot.giftIdeas ?? []).isEmpty &&
                (snapshot.christmasGifts ?? []).isEmpty &&
                (snapshot.healthRecords ?? []).isEmpty &&
                (snapshot.healthPrescriptions ?? []).isEmpty &&
                (snapshot.medicationPickups ?? []).isEmpty &&
                (snapshot.healthProfileInformation ?? []).isEmpty &&
                (snapshot.healthReminders ?? []).isEmpty &&
                snapshot.shoppingItems.isEmpty &&
                (snapshot.favoriteShoppingItemTitles ?? []).isEmpty &&
                snapshot.notifications.isEmpty && (snapshot.messages ?? []).isEmpty
        }

        let members = snapshot.members
        let items = snapshot.items
        let memberIDs = Set(members.filter { $0.familyID == family.id }.map(\.id))
        let itemIDs = Set(items.filter { $0.familyID == family.id }.map(\.id))
        guard members.allSatisfy({ $0.familyID == family.id }),
              items.allSatisfy({ $0.familyID == family.id }),
              memberIDs.count == members.count,
              itemIDs.count == items.count else { return false }

        guard items.allSatisfy({ item in
            item.memberIDs.allSatisfy { memberIDs.contains($0) } &&
            (item.responsibleMemberID.map { memberIDs.contains($0) } ?? true)
        }) else { return false }

        let skipped = snapshot.skippedOccurrences ?? []
        let overrides = snapshot.occurrenceOverrides ?? []
        let records = snapshot.healthRecords ?? []
        let prescriptions = snapshot.healthPrescriptions ?? []
        let pickups = snapshot.medicationPickups ?? []
        let profile = snapshot.healthProfileInformation ?? []
        let reminders = snapshot.healthReminders ?? []
        let ideas = snapshot.giftIdeas ?? []
        let gifts = snapshot.christmasGifts ?? []
        let messages = snapshot.messages ?? []

        let calendar = Calendar.current
        func occurrenceKey(seriesID: UUID, date: Date) -> String {
            "\(seriesID.uuidString)-\(Int(calendar.startOfDay(for: date).timeIntervalSince1970))"
        }
        let skippedOccurrenceKeys = skipped.map {
            occurrenceKey(seriesID: $0.seriesID, date: $0.occurrenceDate)
        }
        let overrideOccurrenceKeys = overrides.map {
            occurrenceKey(seriesID: $0.seriesID, date: $0.occurrenceDate)
        }

        let shoppingItemIDs = Set(snapshot.shoppingItems.map(\.id))
        let notificationIDs = Set(snapshot.notifications.map(\.id))
        let messageIDs = Set(messages.map(\.id))
        let recordIDs = Set(records.map(\.id))
        let prescriptionIDs = Set(prescriptions.map(\.id))
        let pickupIDs = Set(pickups.map(\.id))
        let profileIDs = Set(profile.map(\.id))
        let reminderIDs = Set(reminders.map(\.id))
        let linkedReminderKeys = reminders.compactMap { reminder -> String? in
            guard reminder.targetType != .custom, let targetID = reminder.targetID else { return nil }
            return "\(reminder.targetType.rawValue):\(targetID.uuidString)"
        }
        let ideaIDs = Set(ideas.map(\.id))
        let giftIDs = Set(gifts.map(\.id))
        guard records.allSatisfy({ record in
            Self.hasFiniteTimestamp(record.startsAt) &&
            Self.hasFiniteTimestamp(record.createdAt) &&
            Self.hasFiniteTimestamp(record.updatedAt) &&
            Self.hasValidCoordinates(latitude: record.latitude, longitude: record.longitude)
        }),
        prescriptions.allSatisfy({ prescription in
            Self.hasFiniteTimestamp(prescription.createdAt) &&
            Self.hasFiniteTimestamp(prescription.updatedAt) &&
            (prescription.prescriptionValidUntil.map(Self.hasFiniteTimestamp) ?? true) &&
            (prescription.renewalDueAt.map(Self.hasFiniteTimestamp) ?? true)
        }),
        pickups.allSatisfy({
            Self.hasFiniteTimestamp($0.dueAt) &&
            Self.hasFiniteTimestamp($0.createdAt) &&
            Self.hasFiniteTimestamp($0.updatedAt)
        }),
        profile.allSatisfy({
            Self.hasFiniteTimestamp($0.createdAt) &&
            Self.hasFiniteTimestamp($0.updatedAt)
        }),
        reminders.allSatisfy({
            Self.hasFiniteTimestamp($0.firesAt) &&
            Self.hasFiniteTimestamp($0.createdAt) &&
            Self.hasFiniteTimestamp($0.updatedAt)
        }) else { return false }

        guard recordIDs.count == records.count,
              prescriptionIDs.count == prescriptions.count,
              pickupIDs.count == pickups.count,
              profileIDs.count == profile.count,
              reminderIDs.count == reminders.count,
              Set(linkedReminderKeys).count == linkedReminderKeys.count,
              ideaIDs.count == ideas.count,
              giftIDs.count == gifts.count,
              shoppingItemIDs.count == snapshot.shoppingItems.count,
              notificationIDs.count == snapshot.notifications.count,
              messageIDs.count == messages.count,
              Set(skippedOccurrenceKeys).count == skippedOccurrenceKeys.count,
              Set(overrideOccurrenceKeys).count == overrideOccurrenceKeys.count,
              Set(skippedOccurrenceKeys).isDisjoint(with: Set(overrideOccurrenceKeys)),
              skipped.allSatisfy({ itemIDs.contains($0.seriesID) }),
              overrides.allSatisfy({ override in
                  itemIDs.contains(override.seriesID) &&
                  override.item.familyID == family.id &&
                  override.item.memberIDs.allSatisfy { memberIDs.contains($0) } &&
                  (override.item.responsibleMemberID.map { memberIDs.contains($0) } ?? true)
              }),
              records.allSatisfy({ $0.familyID == family.id && memberIDs.contains($0.memberID) }),
              prescriptions.allSatisfy({ $0.familyID == family.id && memberIDs.contains($0.memberID) }),
              pickups.allSatisfy({ pickup in
                  pickup.familyID == family.id && memberIDs.contains(pickup.memberID) &&
                  (pickup.prescriptionID.map { prescriptionID in
                      prescriptions.contains {
                          $0.id == prescriptionID && $0.familyID == family.id &&
                          $0.memberID == pickup.memberID
                      }
                  } ?? true)
              }),
              profile.allSatisfy({ $0.familyID == family.id && memberIDs.contains($0.memberID) }),
              reminders.allSatisfy({ $0.familyID == family.id && memberIDs.contains($0.memberID) }),
              ideas.allSatisfy({ idea in
                   memberIDs.contains(idea.memberID) &&
                   items.contains { $0.id == idea.birthdayItemID && $0.familyID == family.id && $0.kind == .birthday }
               }),
              gifts.allSatisfy({ $0.responsibleMemberID.map { memberIDs.contains($0) } ?? true }),
              snapshot.shoppingItems.allSatisfy({ $0.listID == family.id }),
              messages.allSatisfy({ memberIDs.contains($0.senderID) }) else { return false }

        let healthRecordIDs = recordIDs
        guard records.allSatisfy({ record in
            record.calendarItemID.map { calendarID in
                items.contains {
                    $0.id == calendarID && $0.kind == .healthVisit &&
                    $0.memberIDs.contains(record.memberID)
                }
            } ?? true
        }),
        pickups.allSatisfy({ $0.prescriptionID.map { prescriptionIDs.contains($0) } ?? true }),
        reminders.allSatisfy({ reminder in
            switch reminder.targetType {
            case .record:
                return reminder.targetID.map { targetID in
                    records.contains { $0.id == targetID && $0.memberID == reminder.memberID }
                } ?? false
            case .prescriptionRenewal:
                return reminder.targetID.map { targetID in
                    prescriptions.contains { $0.id == targetID && $0.memberID == reminder.memberID }
                } ?? false
            case .medicationPickup:
                return reminder.targetID.map { targetID in
                    pickups.contains { $0.id == targetID && $0.memberID == reminder.memberID }
                } ?? false
            case .custom:
                return reminder.targetID == nil
            }
        }) else { return false }

        return true
    }

    private func loadFromDisk() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
            guard snapshotHasValidFamilyIntegrity(snapshot) else {
                // Keep the original file untouched; a later save must not overwrite data
                // whose family ownership or relationships cannot be trusted.
                persistenceBlockedByCorruption = true
                persistenceError = "Familjedata innehåller motstridiga kopplingar. Skrivningar har spärrats för att skydda originalfilen."
                return
            }
            family = snapshot.family
            members = snapshot.members
            items = snapshot.items
            skippedOccurrences = snapshot.skippedOccurrences ?? []
            occurrenceOverrides = snapshot.occurrenceOverrides ?? []
            giftIdeas = snapshot.giftIdeas ?? []
            christmasGifts = snapshot.christmasGifts ?? []
            healthRecords = snapshot.healthRecords ?? []
            healthPrescriptions = snapshot.healthPrescriptions ?? []
            medicationPickups = snapshot.medicationPickups ?? []
            healthProfileInformation = snapshot.healthProfileInformation ?? []
            healthReminders = snapshot.healthReminders ?? []
            shoppingItems = snapshot.shoppingItems
            favoriteShoppingItemTitles = snapshot.favoriteShoppingItemTitles ?? []
            notifications = snapshot.notifications
            messages = snapshot.messages ?? []
        } catch {
            // Preserve an unreadable snapshot before any later write can replace it.
            let recoveryURL = fileURL.deletingLastPathComponent()
                .appendingPathComponent("\(fileURL.lastPathComponent).corrupt-\(UUID().uuidString)")
            do {
                try FileManager.default.moveItem(at: fileURL, to: recoveryURL)
            } catch {
                // Never overwrite the only copy if recovery preservation failed.
                persistenceBlockedByCorruption = true
                persistenceError = "Befintliga familjedata kunde inte återställas. Skrivningar har spärrats för att skydda originalfilen."
            }
        }
    }

    @discardableResult
    private func saveToDisk() -> Bool {
        guard !persistenceBlockedByCorruption else {
            persistenceError = persistenceError ?? persistenceFailureMessage
            return false
        }
        let snapshot = Snapshot(family: family, members: members, items: items,
                                shoppingItems: shoppingItems, favoriteShoppingItemTitles: favoriteShoppingItemTitles,
                                notifications: notifications, messages: messages,
                                skippedOccurrences: skippedOccurrences,
                                occurrenceOverrides: occurrenceOverrides,
                                giftIdeas: giftIdeas, christmasGifts: christmasGifts,
                                healthRecords: healthRecords, healthPrescriptions: healthPrescriptions,
                                medicationPickups: medicationPickups,
                                healthProfileInformation: healthProfileInformation,
                                healthReminders: healthReminders)
        do {
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
            persistenceError = nil
            return true
        } catch {
            persistenceError = persistenceFailureMessage
            return false
        }
    }
}
