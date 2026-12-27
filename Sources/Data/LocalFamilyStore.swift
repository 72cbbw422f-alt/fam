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
    @Published private(set) var invitations: [FamilyInvitation] = []
    @Published private(set) var adultMembershipLinks: [AdultMembershipLink] = []
    @Published private(set) var healthAccessGrants: [FamilyHealthAccessGrant] = []
    @Published private(set) var persistenceError: String?

    /// Outbox is stored in the same atomic JSON snapshot as family data.
    private(set) var syncJournal = FamilySyncMutationJournal()

    private let persistenceFailureMessage = "Ändringen kunde inte sparas. Den kan försvinna om appen stängs."

    var changePublisher: AnyPublisher<Void, Never> {
        objectWillChange.map { _ in () }.eraseToAnyPublisher()
    }

    private let fileURL: URL
    private var persistenceBlockedByCorruption = false
    var recoveryRequired: Bool { persistenceBlockedByCorruption }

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
        guard family == nil,
              !cleanFamilyName.isEmpty, cleanFamilyName.count <= 80,
              !cleanOwnerName.isEmpty, cleanOwnerName.count <= 80 else { return }
        guard syncJournal.entries.isEmpty else {
            persistenceError = "En väntande synkroniseringsjournal finns utan en aktiv familj. Återställ eller granska journalen innan en ny familj skapas."
            return
        }
        let previousFamily = self.family
        let previousMembers = members
        let previousItems = items
        let previousSkippedOccurrences = skippedOccurrences
        let previousOccurrenceOverrides = occurrenceOverrides
        let previousShoppingItems = shoppingItems
        let previousFavorites = favoriteShoppingItemTitles
        let previousGiftIdeas = giftIdeas
        let previousChristmasGifts = christmasGifts
        let previousNotifications = notifications
        let previousHealthRecords = healthRecords
        let previousPrescriptions = healthPrescriptions
        let previousPickups = medicationPickups
        let previousProfileInformation = healthProfileInformation
        let previousHealthReminders = healthReminders
        let previousMessages = messages
        let previousInvitations = invitations
        let previousMembershipLinks = adultMembershipLinks
        let previousHealthAccessGrants = healthAccessGrants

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
        invitations = []
        adultMembershipLinks = []
        healthAccessGrants = []
        let initialEntries = prepareSyncEntry({
            [
                try FamilySyncRecordMapper.family(family),
                try FamilySyncRecordMapper.member(owner, familyID: family.id)
            ]
        })
        let persisted = initialEntries.map { saveToDisk(enqueue: $0) } ?? false
        if !persisted {
            self.family = previousFamily
            members = previousMembers
            items = previousItems
            skippedOccurrences = previousSkippedOccurrences
            occurrenceOverrides = previousOccurrenceOverrides
            shoppingItems = previousShoppingItems
            favoriteShoppingItemTitles = previousFavorites
            giftIdeas = previousGiftIdeas
            christmasGifts = previousChristmasGifts
            notifications = previousNotifications
            healthRecords = previousHealthRecords
            healthPrescriptions = previousPrescriptions
            medicationPickups = previousPickups
            healthProfileInformation = previousProfileInformation
            healthReminders = previousHealthReminders
            messages = previousMessages
            invitations = previousInvitations
            adultMembershipLinks = previousMembershipLinks
            healthAccessGrants = previousHealthAccessGrants
        }
    }

    func saveInvitation(_ invitation: FamilyInvitation) throws {
        guard let family else { throw FamilyCollaborationStoreError.familyUnavailable }
        guard !invitations.contains(where: { $0.id == invitation.id }) else {
            throw FamilyCollaborationStoreError.recordAlreadyExists
        }
        if let error = FamilyInvitationPolicy.validate(
            invitation, familyID: family.id, members: members
        ) {
            throw FamilyCollaborationStoreError.invalidInvitation(error)
        }
        let previous = invitations
        invitations.append(invitation)
        guard saveToDisk() else {
            invitations = previous
            throw FamilyRepositoryRecoveryError.writeFailed
        }
    }

    func acceptInvitation(id: UUID, at date: Date = .now) throws {
        guard let index = invitations.firstIndex(where: { $0.id == id }) else {
            throw FamilyCollaborationStoreError.recordNotFound
        }
        var updated = invitations[index]
        guard updated.accept(at: date) else {
            throw FamilyCollaborationStoreError.invalidInvitation(.invitationNotPending)
        }
        let previous = invitations[index]
        invitations[index] = updated
        guard saveToDisk() else {
            invitations[index] = previous
            throw FamilyRepositoryRecoveryError.writeFailed
        }
    }

    func revokeInvitation(id: UUID) throws {
        guard let index = invitations.firstIndex(where: { $0.id == id }) else {
            throw FamilyCollaborationStoreError.recordNotFound
        }
        var updated = invitations[index]
        updated.revoke()
        guard updated != invitations[index] else { return }
        let previous = invitations[index]
        invitations[index] = updated
        guard saveToDisk() else {
            invitations[index] = previous
            throw FamilyRepositoryRecoveryError.writeFailed
        }
    }

    func saveAdultMembershipLink(_ link: AdultMembershipLink) throws {
        guard let family else { throw FamilyCollaborationStoreError.familyUnavailable }
        guard !adultMembershipLinks.contains(where: { $0.id == link.id }) else {
            throw FamilyCollaborationStoreError.recordAlreadyExists
        }
        guard link.familyID == family.id else {
            throw FamilyCollaborationStoreError.invalidMembershipLink(.familyMismatch)
        }
        guard let member = members.first(where: { $0.id == link.memberID }) else {
            throw FamilyCollaborationStoreError.memberMissing
        }
        guard link.createdAt <= link.updatedAt else {
            throw FamilyCollaborationStoreError.invalidRecordDates
        }
        if let error = AdultMembershipLinkPolicy.validate(
            link, member: member, existingLinks: adultMembershipLinks
        ) {
            throw FamilyCollaborationStoreError.invalidMembershipLink(error)
        }
        let previous = adultMembershipLinks
        adultMembershipLinks.append(link)
        guard saveToDisk() else {
            adultMembershipLinks = previous
            throw FamilyRepositoryRecoveryError.writeFailed
        }
    }

    func revokeAdultMembershipLink(id: UUID, at date: Date = .now) throws {
        guard let index = adultMembershipLinks.firstIndex(where: { $0.id == id }) else {
            throw FamilyCollaborationStoreError.recordNotFound
        }
        guard adultMembershipLinks[index].state != .revoked else { return }
        let previous = adultMembershipLinks[index]
        adultMembershipLinks[index].state = .revoked
        adultMembershipLinks[index].updatedAt = max(date, previous.updatedAt)
        guard saveToDisk() else {
            adultMembershipLinks[index] = previous
            throw FamilyRepositoryRecoveryError.writeFailed
        }
    }

    func saveHealthAccessGrant(_ grant: FamilyHealthAccessGrant) throws {
        guard let family else { throw FamilyCollaborationStoreError.familyUnavailable }
        guard !healthAccessGrants.contains(where: { $0.id == grant.id }) else {
            throw FamilyCollaborationStoreError.recordAlreadyExists
        }
        if let error = FamilyHealthAccessPolicy.validate(
            grant, familyID: family.id, members: members
        ) {
            throw FamilyCollaborationStoreError.invalidHealthGrant(error)
        }
        let previous = healthAccessGrants
        healthAccessGrants.append(grant)
        guard saveToDisk() else {
            healthAccessGrants = previous
            throw FamilyRepositoryRecoveryError.writeFailed
        }
    }

    func revokeHealthAccessGrant(id: UUID, at date: Date = .now) throws {
        guard let index = healthAccessGrants.firstIndex(where: { $0.id == id }) else {
            throw FamilyCollaborationStoreError.recordNotFound
        }
        let previous = healthAccessGrants[index]
        healthAccessGrants[index].revoke(at: max(date, previous.createdAt))
        guard healthAccessGrants[index] != previous else { return }
        guard saveToDisk() else {
            healthAccessGrants[index] = previous
            throw FamilyRepositoryRecoveryError.writeFailed
        }
    }

    func renameFamily(name: String) {
        guard let family else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80 else { return }
        let updated = Family(id: family.id, name: clean)
        self.family = updated
        guard let entry = prepareSyncEntry({ try FamilySyncRecordMapper.family(updated) }),
              saveToDisk(enqueue: entry) else {
            self.family = family
            return
        }
    }

    func addChild(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let family, !clean.isEmpty, clean.count <= 80 else { return }
        let previous = members
        let member = FamilyMember(id: UUID(), familyID: family.id,
                                  displayName: clean, role: .child, linkedUserID: nil)
        members.append(member)
        guard let entry = prepareSyncEntry({ try FamilySyncRecordMapper.member(member, familyID: family.id) }),
              saveToDisk(enqueue: entry) else { members = previous; return }
    }

    func addMember(name: String, role: MemberRole = .member) {
        guard let family else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80, role != .owner else { return }
        let previous = members
        let member = FamilyMember(id: UUID(), familyID: family.id,
                                  displayName: clean, role: role, linkedUserID: nil)
        members.append(member)
        guard let entry = prepareSyncEntry({ try FamilySyncRecordMapper.member(member, familyID: family.id) }),
              saveToDisk(enqueue: entry) else { members = previous; return }
    }

    func renameMember(id: UUID, name: String) {
        guard let index = members.firstIndex(where: { $0.id == id && $0.role != .owner }) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80 else { return }
        let previous = members[index]
        members[index].displayName = clean
        guard let family, let entry = prepareSyncEntry({ try FamilySyncRecordMapper.member(members[index], familyID: family.id) }),
              saveToDisk(enqueue: entry) else { members[index] = previous; return }
    }

    func updateMemberSymbol(id: UUID, symbolName: String?) {
        guard let index = members.firstIndex(where: { $0.id == id }) else { return }
        let previous = members[index]
        members[index].symbolName = symbolName
        guard let family, let entry = prepareSyncEntry({ try FamilySyncRecordMapper.member(members[index], familyID: family.id) }),
              saveToDisk(enqueue: entry) else { members[index] = previous; return }
    }

    func deleteMember(id: UUID) {
        guard members.contains(where: { $0.id == id && $0.role != .owner }) else { return }

        let previousMembers = members
        let previousItems = items
        let previousSkippedOccurrences = skippedOccurrences
        let previousOccurrenceOverrides = occurrenceOverrides
        let previousGiftIdeas = giftIdeas
        let previousChristmasGifts = christmasGifts
        let previousHealthRecords = healthRecords
        let previousPrescriptions = healthPrescriptions
        let previousPickups = medicationPickups
        let previousProfileInformation = healthProfileInformation
        let previousHealthReminders = healthReminders
        let previousInvitations = invitations
        let previousMembershipLinks = adultMembershipLinks
        let previousHealthAccessGrants = healthAccessGrants
        let removedGiftIdeas = previousGiftIdeas.filter { $0.memberID == id }

        // Remove health-owned calendar entries together with their source records.
        // Unrelated family calendar history remains, with only the deleted profile
        // assignment and responsibility references cleared.
        let linkedHealthCalendarIDs = Set(healthRecords
            .filter { $0.memberID == id }
            .compactMap(\.calendarItemID))
        let affectedShareableCalendarIDs = Set(items.filter { item in
            item.memberIDs.contains(id) || item.responsibleMemberID == id
        }.filter { item in
            ![FamilyItemKind.healthVisit, .dentist, .medication].contains(item.kind)
                && !linkedHealthCalendarIDs.contains(item.id)
                && !healthRecords.contains(where: { $0.calendarItemID == item.id })
        }.map(\.id))
        members.removeAll { $0.id == id }
        healthRecords.removeAll { $0.memberID == id }
        healthPrescriptions.removeAll { $0.memberID == id }
        medicationPickups.removeAll { $0.memberID == id }
        healthProfileInformation.removeAll { $0.memberID == id }
        healthReminders.removeAll { $0.memberID == id }
        invitations.removeAll { $0.memberID == id || $0.createdByMemberID == id }
        adultMembershipLinks.removeAll { $0.memberID == id }
        healthAccessGrants.removeAll {
            $0.subjectMemberID == id || $0.grantedToMemberID == id || $0.grantedByMemberID == id
        }
        items.removeAll { linkedHealthCalendarIDs.contains($0.id) }
        skippedOccurrences.removeAll { linkedHealthCalendarIDs.contains($0.seriesID) }
        occurrenceOverrides.removeAll { linkedHealthCalendarIDs.contains($0.seriesID) }

        for index in items.indices {
            items[index].memberIDs.removeAll { $0 == id }
            if items[index].responsibleMemberID == id {
                items[index].responsibleMemberID = nil
            }
        }

        // Gift ideas belong to a person; Christmas gifts remain useful without
        // a coordinator, so preserve them and clear only the deleted reference.
        giftIdeas.removeAll { $0.memberID == id }
        var updatedChristmasGiftIDs: [UUID] = []
        for index in christmasGifts.indices where christmasGifts[index].responsibleMemberID == id {
            christmasGifts[index].responsibleMemberID = nil
            updatedChristmasGiftIDs.append(christmasGifts[index].id)
        }

        var journalEntries: [FamilySyncJournalEntry] = []
        if let family {
            journalEntries.append(FamilySyncRecordMapper.deletion(
                recordType: CloudKitRecordIdentity.RecordType.member,
                id: id,
                familyID: family.id
            ))
            journalEntries.append(contentsOf: removedGiftIdeas.map {
                FamilySyncRecordMapper.deletion(
                    recordType: CloudKitRecordIdentity.RecordType.giftIdea,
                    id: $0.id,
                    familyID: family.id
                )
            })
            do {
                // A health-linked calendar record is removed with its private
                // source data. If an earlier version had shared it, clear that
                // remote representation using tombstones only—never a payload.
                for item in previousItems where linkedHealthCalendarIDs.contains(item.id) {
                    if item.recurrenceFrequency != .none || item.isRecurringYearly {
                        journalEntries.append(contentsOf: try recurrenceDeletionEntries(
                            for: item,
                            previousSkipped: previousSkippedOccurrences,
                            previousOverrides: previousOccurrenceOverrides,
                            familyID: family.id
                        ))
                    } else {
                        journalEntries.append(FamilySyncRecordMapper.deletion(
                            recordType: CloudKitRecordIdentity.RecordType.calendarItem,
                            id: item.id,
                            familyID: family.id
                        ))
                    }
                }
                for item in items where affectedShareableCalendarIDs.contains(item.id) {
                    if item.recurrenceFrequency != .none || item.isRecurringYearly {
                        journalEntries.append(contentsOf: try recurrenceJournalEntries(
                            for: item,
                            previousSkipped: previousSkippedOccurrences,
                            previousOverrides: previousOccurrenceOverrides,
                            familyID: family.id
                        ))
                    } else {
                        journalEntries.append(try FamilySyncRecordMapper.calendarItem(item, familyID: family.id))
                    }
                }
                for gift in christmasGifts where updatedChristmasGiftIDs.contains(gift.id) {
                    journalEntries.append(try FamilySyncRecordMapper.christmasGift(gift, familyID: family.id))
                }
            } catch {
                members = previousMembers
                items = previousItems
                skippedOccurrences = previousSkippedOccurrences
                occurrenceOverrides = previousOccurrenceOverrides
                giftIdeas = previousGiftIdeas
                christmasGifts = previousChristmasGifts
                healthRecords = previousHealthRecords
                healthPrescriptions = previousPrescriptions
                medicationPickups = previousPickups
                healthProfileInformation = previousProfileInformation
                healthReminders = previousHealthReminders
                invitations = previousInvitations
                adultMembershipLinks = previousMembershipLinks
                healthAccessGrants = previousHealthAccessGrants
                persistenceError = "Medlemmens kalenderkopplingar kunde inte förberedas för säker synk. Ändringen sparades inte."
                return
            }
        }

        let persisted = journalEntries.isEmpty ? saveToDisk() : saveToDisk(enqueue: journalEntries)
        if !persisted {
            members = previousMembers
            items = previousItems
            skippedOccurrences = previousSkippedOccurrences
            occurrenceOverrides = previousOccurrenceOverrides
            giftIdeas = previousGiftIdeas
            christmasGifts = previousChristmasGifts
            healthRecords = previousHealthRecords
            healthPrescriptions = previousPrescriptions
            medicationPickups = previousPickups
            healthProfileInformation = previousProfileInformation
            healthReminders = previousHealthReminders
            invitations = previousInvitations
            adultMembershipLinks = previousMembershipLinks
            healthAccessGrants = previousHealthAccessGrants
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
                          location: String? = nil, latitude: Double? = nil, longitude: Double? = nil, recurrenceFrequency: FamilyRecurrenceFrequency = .none) {
        guard let family else { return }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        var seenMemberIDs = Set<UUID>()
        let validMemberIDs = memberIDs.filter { memberID in
            members.contains(where: { $0.id == memberID }) && seenMemberIDs.insert(memberID).inserted
        }
        let validResponsibleID = members.first(where: {
            $0.id == responsibleMemberID && $0.role != .child
        })?.id

        let previousItems = items
        let previousSkippedOccurrences = skippedOccurrences
        let previousOccurrenceOverrides = occurrenceOverrides
        let previousHealthRecords = healthRecords
        let previousGiftIdeas = giftIdeas
        let previousStoredItem = id.flatMap { requestedID in
            items.first(where: { $0.id == requestedID && $0.familyID == family.id })
        }
        let previousHadLinkedHealthRecord = previousStoredItem.map { stored in
            previousHealthRecords.contains(where: { $0.calendarItemID == stored.id })
        } ?? false
        var savedItemID: UUID?
        if let id, let index = items.firstIndex(where: { $0.id == id && $0.familyID == family.id }) {
            savedItemID = id
            let previousKind = items[index].kind
            let previousBirthdayMemberIDs = Set(items[index].memberIDs)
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
            if previousFrequency == .none && items[index].recurrenceFrequency != .none {
                items[index].recurrenceTimeZoneIdentifier = TimeZone.current.identifier
            }
            items[index].isRecurringYearly = items[index].recurrenceFrequency == .yearly
            items[index].reminderOffsets = reminderOffsets

            // Gift ideas are scoped to both the birthday and its assigned person.
            // Remove only ideas whose person is no longer attached; changing the
            // event away from a birthday invalidates every idea for that event.
            if previousKind == .birthday {
                if kind != .birthday {
                    giftIdeas.removeAll { $0.birthdayItemID == id }
                } else {
                    let retainedMemberIDs = isForEveryone ? Set<UUID>() : Set(validMemberIDs)
                    let removedMemberIDs = previousBirthdayMemberIDs.subtracting(retainedMemberIDs)
                    giftIdeas.removeAll {
                        $0.birthdayItemID == id && removedMemberIDs.contains($0.memberID)
                    }
                }
            }

            if previousSeriesStart != startsAt || previousFrequency != items[index].recurrenceFrequency {
                // Keep exceptions whose original dates still belong to the edited
                // recurrence pattern. A time/title edit must not erase valid
                // per-occurrence choices; only newly invalid dates are discarded.
                let updatedSeries = items[index]
                guard let recurrenceTimeZone = TimeZone(
                    identifier: updatedSeries.recurrenceTimeZoneIdentifier ?? ""
                ) else {
                    // A legacy series without its original time zone cannot be
                    // safely re-evaluated. Roll back this edit rather than
                    // silently pruning exceptions against the device time zone.
                    items = previousItems
                    skippedOccurrences = previousSkippedOccurrences
                    occurrenceOverrides = previousOccurrenceOverrides
                    giftIdeas = previousGiftIdeas
                    persistenceError = "Aktivitetens sparade tidszon saknas eller är ogiltig. Tidszonen måste återställas innan seriens datum eller upprepning kan ändras."
                    return
                }
                var occurrenceCalendar = Calendar(identifier: .gregorian)
                occurrenceCalendar.timeZone = recurrenceTimeZone

                func remainsInSeries(_ date: Date) -> Bool {
                    guard updatedSeries.recurrenceFrequency != .none || updatedSeries.isRecurringYearly,
                          date.timeIntervalSince1970.isFinite else {
                        return false
                    }
                    let validationDate = occurrenceCalendar.startOfDay(for: date)
                    guard let projected = DashboardViewModel.project(
                        [updatedSeries], from: validationDate
                    ).first else {
                        return false
                    }
                    return occurrenceCalendar.isDate(projected.startsAt, inSameDayAs: date)
                }

                skippedOccurrences = skippedOccurrences.filter {
                    $0.seriesID != id || remainsInSeries($0.occurrenceDate)
                }
                occurrenceOverrides = occurrenceOverrides.filter {
                    $0.seriesID != id || remainsInSeries($0.occurrenceDate)
                }
            }
            if let healthIndex = healthRecords.firstIndex(where: { $0.calendarItemID == id }) {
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
            let newItemID = UUID()
            savedItemID = newItemID
            items.append(FamilyItem(id: newItemID, familyID: family.id, title: clean,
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
                                    recurrenceFrequency: recurrenceFrequency == .none && recurring ? .yearly : recurrenceFrequency,
                                    recurrenceTimeZoneIdentifier: (recurrenceFrequency == .none && !recurring) ? nil : TimeZone.current.identifier))
        }
        var journalEntries: [FamilySyncJournalEntry] = []
        let removedGiftIdeas = previousGiftIdeas.filter { previousIdea in
            !giftIdeas.contains(where: { $0.id == previousIdea.id })
        }
        journalEntries.append(contentsOf: removedGiftIdeas.map {
            FamilySyncRecordMapper.deletion(
                recordType: CloudKitRecordIdentity.RecordType.giftIdea,
                id: $0.id,
                familyID: family.id
            )
        })
        if let savedItemID,
           let savedItem = items.first(where: { $0.id == savedItemID && $0.familyID == family.id }) {
            let protectedKinds: Set<FamilyItemKind> = [.healthVisit, .dentist, .medication]
            let newItemIsShareable = savedItem.recurrenceFrequency == .none
                && !savedItem.isRecurringYearly
                && !protectedKinds.contains(savedItem.kind)
                && !previousHadLinkedHealthRecord
                && !healthRecords.contains(where: { $0.calendarItemID == savedItem.id })
            let previousItemWasShareable = previousStoredItem.map { previous in
                previous.recurrenceFrequency == .none
                    && !previous.isRecurringYearly
                    && !protectedKinds.contains(previous.kind)
                    && !previousHadLinkedHealthRecord
            } ?? false

            if savedItem.recurrenceFrequency != .none || savedItem.isRecurringYearly {
                do {
                    journalEntries.append(contentsOf: try recurrenceJournalEntries(
                        for: savedItem,
                        previousSkipped: previousSkippedOccurrences,
                        previousOverrides: previousOccurrenceOverrides,
                        familyID: family.id
                    ))
                } catch {
                    items = previousItems
                    skippedOccurrences = previousSkippedOccurrences
                    occurrenceOverrides = previousOccurrenceOverrides
                    healthRecords = previousHealthRecords
                    giftIdeas = previousGiftIdeas
                    persistenceError = "Den återkommande aktiviteten kunde inte förberedas för familjesynk."
                    return
                }
            } else if newItemIsShareable {
                do {
                    journalEntries.append(try FamilySyncRecordMapper.calendarItem(
                        savedItem, familyID: family.id
                    ))
                    if let previous = previousStoredItem,
                       previous.recurrenceFrequency != .none || previous.isRecurringYearly {
                        guard let timeZone = previous.recurrenceTimeZoneIdentifier,
                              TimeZone(identifier: timeZone) != nil else {
                            throw FamilySyncRecordMapper.MappingError.invalidOccurrenceException
                        }
                        for value in previousSkippedOccurrences where value.seriesID == previous.id {
                            journalEntries.append(try FamilySyncRecordMapper.occurrenceDeletion(
                                seriesID: previous.id, occurrenceDate: value.occurrenceDate,
                                timeZoneIdentifier: timeZone,
                                recordType: CloudKitRecordIdentity.RecordType.occurrenceException,
                                familyID: family.id
                            ))
                        }
                        for value in previousOccurrenceOverrides where value.seriesID == previous.id {
                            journalEntries.append(try FamilySyncRecordMapper.occurrenceDeletion(
                                seriesID: previous.id, occurrenceDate: value.occurrenceDate,
                                timeZoneIdentifier: timeZone,
                                recordType: CloudKitRecordIdentity.RecordType.occurrenceOverride,
                                familyID: family.id
                            ))
                        }
                    }
                } catch {
                    items = previousItems
                    skippedOccurrences = previousSkippedOccurrences
                    occurrenceOverrides = previousOccurrenceOverrides
                    healthRecords = previousHealthRecords
                    giftIdeas = previousGiftIdeas
                    persistenceError = "Aktiviteten kunde inte förberedas för säker familjesynk. Ändringen sparades inte."
                    return
                }
            } else if let previous = previousStoredItem,
                      previous.recurrenceFrequency != .none || previous.isRecurringYearly {
                do {
                    journalEntries.append(contentsOf: try recurrenceDeletionEntries(
                        for: previous,
                        previousSkipped: previousSkippedOccurrences,
                        previousOverrides: previousOccurrenceOverrides,
                        familyID: family.id
                    ))
                } catch {
                    items = previousItems
                    skippedOccurrences = previousSkippedOccurrences
                    occurrenceOverrides = previousOccurrenceOverrides
                    healthRecords = previousHealthRecords
                    giftIdeas = previousGiftIdeas
                    persistenceError = "Aktivitetens återkommande undantag kunde inte rensas säkert. Ändringen sparades inte."
                    return
                }
            } else if previousItemWasShareable || previousHadLinkedHealthRecord {
                // A previously linked health appointment may have been shared
                // by an older build. Even when the user changes its calendar
                // projection into a non-health kind, never publish the health
                // data as an upsert; clear the legacy remote copy with a
                // payload-free tombstone instead.
                journalEntries.append(FamilySyncRecordMapper.deletion(
                    recordType: CloudKitRecordIdentity.RecordType.calendarItem,
                    id: savedItem.id,
                    familyID: family.id
                ))
            }
        }

        let persisted = journalEntries.isEmpty
            ? saveToDisk()
            : saveToDisk(enqueue: journalEntries)
        if !persisted {
            items = previousItems
            skippedOccurrences = previousSkippedOccurrences
            occurrenceOverrides = previousOccurrenceOverrides
            healthRecords = previousHealthRecords
            giftIdeas = previousGiftIdeas
        }
    }

    func deleteItem(_ item: FamilyItem) {
        // Use the canonical stored record, not a potentially stale view copy.
        // Its kind determines which linked data must be cleaned up.
        guard let storedItem = items.first(where: {
            $0.id == item.id && $0.familyID == family?.id
        }) else { return }

        let previousItems = items
        let previousSkippedOccurrences = skippedOccurrences
        let previousOccurrenceOverrides = occurrenceOverrides
        let previousHealthRecords = healthRecords
        let previousHealthReminders = healthReminders
        let previousGiftIdeas = giftIdeas
        let removedGiftIdeas = storedItem.kind == .birthday
            ? giftIdeas.filter { $0.birthdayItemID == storedItem.id }
            : []
        let linkedHealthRecordIDs = Set(healthRecords
            .filter { $0.calendarItemID == item.id }
            .map(\.id))
        let itemHasLinkedHealthRecord = !linkedHealthRecordIDs.isEmpty
        let protectedKinds: Set<FamilyItemKind> = [.healthVisit, .dentist, .medication]
        // A linked health appointment is still private, but a payload-free
        // tombstone is required to remove any legacy shared calendar copy.
        let shouldEnqueueCalendarDeletion = storedItem.recurrenceFrequency == .none
            && !storedItem.isRecurringYearly
            && (!protectedKinds.contains(storedItem.kind) || itemHasLinkedHealthRecord)
        items.removeAll { $0.id == storedItem.id }
        skippedOccurrences.removeAll { $0.seriesID == storedItem.id }
        occurrenceOverrides.removeAll { $0.seriesID == storedItem.id }
        // Gift ideas belong to the birthday record and must not become orphaned.
        if storedItem.kind == .birthday {
            giftIdeas.removeAll { $0.birthdayItemID == storedItem.id }
        }
        // A calendar deletion cancels the linked health appointment but keeps its history.
        for index in healthRecords.indices where healthRecords[index].calendarItemID == storedItem.id {
            healthRecords[index].calendarItemID = nil
            healthRecords[index].status = .cancelled
            healthRecords[index].updatedAt = .now
        }
        // A cancelled appointment keeps its history, but must not keep scheduling reminders.
        healthReminders.removeAll {
            $0.targetType == .record && $0.targetID.map { linkedHealthRecordIDs.contains($0) } == true
        }
        let persisted: Bool
        if let family {
            var journalEntries: [FamilySyncJournalEntry] = []
            if storedItem.recurrenceFrequency != .none || storedItem.isRecurringYearly {
                do {
                    journalEntries.append(contentsOf: try recurrenceDeletionEntries(
                        for: storedItem,
                        previousSkipped: previousSkippedOccurrences,
                        previousOverrides: previousOccurrenceOverrides,
                        familyID: family.id
                    ))
                } catch {
                    items = previousItems
                    skippedOccurrences = previousSkippedOccurrences
                    occurrenceOverrides = previousOccurrenceOverrides
                    healthRecords = previousHealthRecords
                    healthReminders = previousHealthReminders
                    giftIdeas = previousGiftIdeas
                    persistenceError = "Aktivitetens återkommande undantag kunde inte rensas säkert. Borttagningen sparades inte."
                    return
                }
            } else if shouldEnqueueCalendarDeletion {
                journalEntries.append(FamilySyncRecordMapper.deletion(
                    recordType: CloudKitRecordIdentity.RecordType.calendarItem,
                    id: storedItem.id,
                    familyID: family.id
                ))
            }
            journalEntries.append(contentsOf: removedGiftIdeas.map {
                FamilySyncRecordMapper.deletion(
                    recordType: CloudKitRecordIdentity.RecordType.giftIdea,
                    id: $0.id,
                    familyID: family.id
                )
            })
            persisted = journalEntries.isEmpty ? saveToDisk() : saveToDisk(enqueue: journalEntries)
        } else {
            persisted = saveToDisk()
        }
        if !persisted {
            items = previousItems
            skippedOccurrences = previousSkippedOccurrences
            occurrenceOverrides = previousOccurrenceOverrides
            healthRecords = previousHealthRecords
            healthReminders = previousHealthReminders
            giftIdeas = previousGiftIdeas
        }
    }


    /// Builds the complete shareable recurrence state for one series. The
    /// caller persists this batch with the matching local mutation in one write.
    private func recurrenceJournalEntries(
        for series: FamilyItem,
        previousSkipped: [FamilyOccurrenceException],
        previousOverrides: [FamilyOccurrenceOverride],
        familyID: UUID
    ) throws -> [FamilySyncJournalEntry] {
        let protectedKinds: Set<FamilyItemKind> = [.healthVisit, .dentist, .medication]
        guard series.familyID == familyID else {
            throw FamilySyncRecordMapper.MappingError.familyScopeMismatch
        }
        // Health-related calendar entries remain local-only. A privacy
        // exclusion must not prevent the user from saving a local recurrence.
        guard !protectedKinds.contains(series.kind),
              !healthRecords.contains(where: { $0.calendarItemID == series.id }) else {
            // If a previously shareable series is converted into a protected
            // health item, remove its shared representation and all old
            // exception records in the same journal batch. No health payload
            // is ever emitted.
            var tombstones = [FamilySyncRecordMapper.deletion(
                recordType: CloudKitRecordIdentity.RecordType.calendarItem,
                id: series.id,
                familyID: familyID
            )]
            let seriesSkipped = previousSkipped.filter { $0.seriesID == series.id }
            let seriesOverrides = previousOverrides.filter { $0.seriesID == series.id }
            guard !seriesSkipped.isEmpty || !seriesOverrides.isEmpty else { return tombstones }
            guard let timeZone = series.recurrenceTimeZoneIdentifier,
                  TimeZone(identifier: timeZone) != nil else {
                throw FamilySyncRecordMapper.MappingError.invalidOccurrenceException
            }
            for value in seriesSkipped {
                tombstones.append(try FamilySyncRecordMapper.occurrenceDeletion(
                    seriesID: series.id, occurrenceDate: value.occurrenceDate,
                    timeZoneIdentifier: timeZone,
                    recordType: CloudKitRecordIdentity.RecordType.occurrenceException,
                    familyID: familyID
                ))
            }
            for value in seriesOverrides {
                tombstones.append(try FamilySyncRecordMapper.occurrenceDeletion(
                    seriesID: series.id, occurrenceDate: value.occurrenceDate,
                    timeZoneIdentifier: timeZone,
                    recordType: CloudKitRecordIdentity.RecordType.occurrenceOverride,
                    familyID: familyID
                ))
            }
            return tombstones
        }
        var entries = [try FamilySyncRecordMapper.calendarItem(series, familyID: familyID)]
        let currentSkipped = skippedOccurrences.filter { $0.seriesID == series.id }
        let currentOverrides = occurrenceOverrides.filter { $0.seriesID == series.id }
        let currentSkippedNames = Set(try currentSkipped.map {
            try FamilySyncRecordMapper.occurrenceException($0, series: series, familyID: familyID).recordName
        })
        let currentOverrideNames = Set(try currentOverrides.map {
            try FamilySyncRecordMapper.occurrenceOverride($0, series: series, familyID: familyID).recordName
        })
        for value in currentSkipped {
            entries.append(try FamilySyncRecordMapper.occurrenceException(value, series: series, familyID: familyID))
        }
        for value in currentOverrides {
            entries.append(try FamilySyncRecordMapper.occurrenceOverride(value, series: series, familyID: familyID))
        }
        if let timeZone = series.recurrenceTimeZoneIdentifier {
            for value in previousSkipped where value.seriesID == series.id {
                let name = CloudKitRecordIdentity.occurrenceRecordName(
                    seriesID: series.id, occurrenceDate: value.occurrenceDate,
                    timeZoneIdentifier: timeZone,
                    recordType: CloudKitRecordIdentity.RecordType.occurrenceException
                )
                if !currentSkippedNames.contains(name) {
                    entries.append(try FamilySyncRecordMapper.occurrenceDeletion(
                        seriesID: series.id, occurrenceDate: value.occurrenceDate,
                        timeZoneIdentifier: timeZone,
                        recordType: CloudKitRecordIdentity.RecordType.occurrenceException,
                        familyID: familyID
                    ))
                }
            }
            for value in previousOverrides where value.seriesID == series.id {
                let name = CloudKitRecordIdentity.occurrenceOverrideRecordName(
                    seriesID: series.id, occurrenceDate: value.occurrenceDate,
                    timeZoneIdentifier: timeZone
                )
                if !currentOverrideNames.contains(name) {
                    entries.append(try FamilySyncRecordMapper.occurrenceDeletion(
                        seriesID: series.id, occurrenceDate: value.occurrenceDate,
                        timeZoneIdentifier: timeZone,
                        recordType: CloudKitRecordIdentity.RecordType.occurrenceOverride,
                        familyID: familyID
                    ))
                }
            }
        }
        return entries
    }

    private func recurrenceDeletionEntries(
        for series: FamilyItem,
        previousSkipped: [FamilyOccurrenceException],
        previousOverrides: [FamilyOccurrenceOverride],
        familyID: UUID
    ) throws -> [FamilySyncJournalEntry] {
        var entries = [FamilySyncRecordMapper.deletion(
            recordType: CloudKitRecordIdentity.RecordType.calendarItem,
            id: series.id,
            familyID: familyID
        )]
        let seriesSkipped = previousSkipped.filter { $0.seriesID == series.id }
        let seriesOverrides = previousOverrides.filter { $0.seriesID == series.id }
        guard !seriesSkipped.isEmpty || !seriesOverrides.isEmpty else { return entries }
        guard let timeZone = series.recurrenceTimeZoneIdentifier,
              TimeZone(identifier: timeZone) != nil else {
            throw FamilySyncRecordMapper.MappingError.invalidOccurrenceException
        }
        for value in seriesSkipped {
            entries.append(try FamilySyncRecordMapper.occurrenceDeletion(
                seriesID: series.id, occurrenceDate: value.occurrenceDate,
                timeZoneIdentifier: timeZone,
                recordType: CloudKitRecordIdentity.RecordType.occurrenceException,
                familyID: familyID
            ))
        }
        for value in seriesOverrides {
            entries.append(try FamilySyncRecordMapper.occurrenceDeletion(
                seriesID: series.id, occurrenceDate: value.occurrenceDate,
                timeZoneIdentifier: timeZone,
                recordType: CloudKitRecordIdentity.RecordType.occurrenceOverride,
                familyID: familyID
            ))
        }
        return entries
    }

    func saveOccurrenceOverride(seriesID: UUID, occurrenceDate: Date, item: FamilyItem) {
        guard let series = items.first(where: { $0.id == seriesID }),
              series.recurrenceFrequency != .none || series.isRecurringYearly,
              item.id == series.id,
              item.familyID == series.familyID,
              item.recurrenceFrequency == .none,
              !item.isRecurringYearly,
              occurrenceDate.timeIntervalSince1970.isFinite,
              item.startsAt.timeIntervalSince1970.isFinite,
              item.endsAt?.timeIntervalSince1970.isFinite ?? true else {
            persistenceError = "Aktiviteten kunde inte sparas. Kontrollera att den tillhör en återkommande aktivitet."
            return
        }

        guard let recurrenceTimeZone = TimeZone(identifier: series.recurrenceTimeZoneIdentifier ?? "") else {
            persistenceError = "Aktivitetens sparade tidszon saknas eller är ogiltig. Tidszonen måste återställas innan enskilda tillfällen kan ändras."
            return
        }
        var occurrenceCalendar = Calendar(identifier: .gregorian)
        occurrenceCalendar.timeZone = recurrenceTimeZone
        let occurrenceDay = occurrenceCalendar.startOfDay(for: occurrenceDate)
        let expectedOccurrence = DashboardViewModel.project([series], from: occurrenceDay).first
        guard let expectedOccurrence,
              occurrenceCalendar.isDate(expectedOccurrence.startsAt, inSameDayAs: occurrenceDate) else {
            persistenceError = "Datumet tillhör inte den återkommande aktivitetens serie."
            return
        }

        let cleanTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, cleanTitle.count <= 160 else {
            persistenceError = "Aktiviteten måste ha en rubrik på högst 160 tecken."
            return
        }
        let hasLatitude = item.latitude != nil
        let hasLongitude = item.longitude != nil
        guard hasLatitude == hasLongitude else {
            persistenceError = "Platsens koordinater är ofullständiga."
            return
        }
        if let latitude = item.latitude, let longitude = item.longitude {
            guard latitude.isFinite, longitude.isFinite,
                  (-90...90).contains(latitude), (-180...180).contains(longitude) else {
                persistenceError = "Platsens koordinater är ogiltiga."
                return
            }
        }

        var normalizedItem = item
        normalizedItem.title = cleanTitle
        // Validate references against the current family rather than trusting
        // identifiers supplied by a view or decoded payload.
        let validMemberIDs = Set(members.map(\.id))
        normalizedItem.memberIDs = item.isForEveryone ? [] : Array(Set(item.memberIDs.filter {
            validMemberIDs.contains($0)
        }))
        normalizedItem.responsibleMemberID = item.responsibleMemberID.flatMap {
            validMemberIDs.contains($0) ? $0 : nil
        }
        normalizedItem.reminderOffsets = Array(Set((item.reminderOffsets ?? []).filter { $0 >= 0 })).sorted(by: >)

        let calendar = occurrenceCalendar
        let conflictsWithAnotherOccurrence = occurrenceOverrides.contains {
            $0.seriesID == seriesID
                && !calendar.isDate($0.occurrenceDate, inSameDayAs: occurrenceDate)
                && calendar.isDate($0.item.startsAt, inSameDayAs: normalizedItem.startsAt)
        }
        guard !conflictsWithAnotherOccurrence else {
            persistenceError = "Ett annat tillfälle i serien är redan flyttat till det datumet. Välj ett annat datum."
            return
        }

        // Do not allow a moved occurrence to land on a date that already has
        // a regular occurrence from the same series. Evaluate from the start
        // of that day so a later clock time cannot hide a same-day collision.
        let otherOverrides = occurrenceOverrides.filter {
            !($0.seriesID == seriesID && calendar.isDate($0.occurrenceDate, inSameDayAs: occurrenceDate))
        }
        let destinationDay = calendar.startOfDay(for: normalizedItem.startsAt)
        // Temporarily suppress the occurrence being edited. Otherwise moving
        // it back to its own original date would be mistaken for a collision
        // with itself.
        let collisionCheckExceptions = skippedOccurrences + [
            FamilyOccurrenceException(seriesID: seriesID, occurrenceDate: occurrenceDate)
        ]
        let regularOccurrenceAtDestination = DashboardViewModel.project(
            [series], from: destinationDay,
            skipping: collisionCheckExceptions, overrides: otherOverrides
        ).first
        guard regularOccurrenceAtDestination.map({
            !calendar.isDate($0.startsAt, inSameDayAs: destinationDay)
        }) ?? true else {
            persistenceError = "Det finns redan ett återkommande tillfälle i serien på det datumet. Välj ett annat datum."
            return
        }

        let previousOverrides = occurrenceOverrides
        let previousSkippedOccurrences = skippedOccurrences

        // Editing a skipped occurrence explicitly restores it. A skip and an
        // override for the same original date must never coexist.
        skippedOccurrences.removeAll {
            $0.seriesID == seriesID && calendar.isDate($0.occurrenceDate, inSameDayAs: occurrenceDate)
        }
        occurrenceOverrides.removeAll {
            $0.seriesID == seriesID && calendar.isDate($0.occurrenceDate, inSameDayAs: occurrenceDate)
        }
        occurrenceOverrides.append(FamilyOccurrenceOverride(
            seriesID: seriesID, occurrenceDate: occurrenceDate, item: normalizedItem
        ))

        let journalEntries: [FamilySyncJournalEntry]
        do {
            journalEntries = try recurrenceJournalEntries(
                for: series, previousSkipped: previousSkippedOccurrences,
                previousOverrides: previousOverrides, familyID: series.familyID
            )
        } catch {
            occurrenceOverrides = previousOverrides
            skippedOccurrences = previousSkippedOccurrences
            persistenceError = "Det återkommande tillfället kunde inte förberedas för familjesynk."
            return
        }
        if !saveToDisk(enqueue: journalEntries) {
            occurrenceOverrides = previousOverrides
            skippedOccurrences = previousSkippedOccurrences
        }
    }

    func skipOccurrence(of item: FamilyItem) {
        guard let series = items.first(where: {
            $0.id == item.id && $0.familyID == family?.id
        }) else { return }
        guard series.recurrenceFrequency != .none || series.isRecurringYearly else {
            deleteItem(series)
            return
        }

        guard item.familyID == series.familyID,
              item.startsAt.timeIntervalSince1970.isFinite else {
            persistenceError = "Tillfället tillhör inte den valda kalenderaktiviteten."
            return
        }

        guard let recurrenceTimeZone = TimeZone(identifier: series.recurrenceTimeZoneIdentifier ?? "") else {
            persistenceError = "Aktivitetens sparade tidszon saknas eller är ogiltig. Tidszonen måste återställas innan enskilda tillfällen kan ändras."
            return
        }
        var occurrenceCalendar = Calendar(identifier: .gregorian)
        occurrenceCalendar.timeZone = recurrenceTimeZone

        // A moved occurrence is displayed at its replacement date, but its
        // exception must continue to reference the original series date.
        let matchingOverrideIndices = occurrenceOverrides.indices.filter {
            occurrenceOverrides[$0].seriesID == series.id
                && occurrenceCalendar.isDate(occurrenceOverrides[$0].item.startsAt, inSameDayAs: item.startsAt)
        }
        guard matchingOverrideIndices.count <= 1 else {
            persistenceError = "Flera flyttade tillfällen ligger på samma datum. Ändra datumen innan du tar bort ett tillfälle."
            return
        }
        let matchingOverrideIndex = matchingOverrideIndices.first
        let occurrenceDate: Date
        if let matchingOverrideIndex {
            occurrenceDate = occurrenceOverrides[matchingOverrideIndex].occurrenceDate
        } else {
            let occurrenceDay = occurrenceCalendar.startOfDay(for: item.startsAt)
            let expectedOccurrence = DashboardViewModel.project([series], from: occurrenceDay).first
            guard let expectedOccurrence,
                  occurrenceCalendar.isDate(expectedOccurrence.startsAt, inSameDayAs: item.startsAt) else {
                persistenceError = "Datumet tillhör inte den återkommande aktivitetens serie."
                return
            }
            occurrenceDate = expectedOccurrence.startsAt
        }

        guard !skippedOccurrences.contains(where: {
            $0.seriesID == series.id
                && occurrenceCalendar.isDate($0.occurrenceDate, inSameDayAs: occurrenceDate)
        }) else { return }
        let previousSkippedOccurrences = skippedOccurrences
        let previousOccurrenceOverrides = occurrenceOverrides
        skippedOccurrences.append(FamilyOccurrenceException(
            seriesID: series.id, occurrenceDate: occurrenceDate
        ))
        if let matchingOverrideIndex {
            occurrenceOverrides.remove(at: matchingOverrideIndex)
        }
        let journalEntries: [FamilySyncJournalEntry]
        do {
            journalEntries = try recurrenceJournalEntries(
                for: series, previousSkipped: previousSkippedOccurrences,
                previousOverrides: previousOccurrenceOverrides, familyID: series.familyID
            )
        } catch {
            skippedOccurrences = previousSkippedOccurrences
            occurrenceOverrides = previousOccurrenceOverrides
            persistenceError = "Det återkommande tillfället kunde inte förberedas för familjesynk."
            return
        }
        if !saveToDisk(enqueue: journalEntries) {
            skippedOccurrences = previousSkippedOccurrences
            occurrenceOverrides = previousOccurrenceOverrides
        }
    }

    func addShoppingItem(_ title: String) {
        addShoppingItem(title, category: .other)
    }

    func addShoppingItem(_ title: String, category: ShoppingCategory) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let family, !clean.isEmpty, clean.count <= 160 else { return }
        let previous = shoppingItems
        let item = ShoppingItem(id: UUID(), listID: family.id,
                                title: clean, isChecked: false,
                                createdAt: .now, category: category)
        shoppingItems.append(item)
        guard let entry = prepareSyncEntry({ try FamilySyncRecordMapper.shoppingItem(item, familyID: family.id) }),
              saveToDisk(enqueue: entry) else { shoppingItems = previous; return }
    }

    func setShoppingItem(_ id: UUID, checked: Bool) {
        guard let family,
              let index = shoppingItems.firstIndex(where: { $0.id == id && $0.listID == family.id }) else { return }
        let previous = shoppingItems
        shoppingItems[index].isChecked = checked
        guard let entry = prepareSyncEntry({ try FamilySyncRecordMapper.shoppingItem(shoppingItems[index], familyID: family.id) }),
              saveToDisk(enqueue: entry) else { shoppingItems = previous; return }
    }

    func deleteShoppingItem(_ id: UUID) {
        guard let family, shoppingItems.contains(where: { $0.id == id && $0.listID == family.id }) else { return }
        let previous = shoppingItems
        shoppingItems.removeAll { $0.id == id && $0.listID == family.id }
        let entry = FamilySyncRecordMapper.deletion(
            recordType: CloudKitRecordIdentity.RecordType.shoppingItem, id: id, familyID: family.id
        )
        guard saveToDisk(enqueue: entry) else { shoppingItems = previous; return }
    }

    func clearCompletedShoppingItems() {
        guard let family else { return }
        let removedItems = shoppingItems.filter { $0.listID == family.id && $0.isChecked }
        guard !removedItems.isEmpty else { return }
        let previous = shoppingItems
        shoppingItems.removeAll { $0.listID == family.id && $0.isChecked }
        let tombstones = removedItems.map {
            FamilySyncRecordMapper.deletion(
                recordType: CloudKitRecordIdentity.RecordType.shoppingItem,
                id: $0.id,
                familyID: family.id
            )
        }
        if !saveToDisk(enqueue: tombstones) { shoppingItems = previous }
    }

    func clearAllShoppingItems() {
        guard let family else { return }
        let removedItems = shoppingItems.filter { $0.listID == family.id }
        guard !removedItems.isEmpty else { return }
        let previous = shoppingItems
        shoppingItems.removeAll { $0.listID == family.id }
        let tombstones = removedItems.map {
            FamilySyncRecordMapper.deletion(
                recordType: CloudKitRecordIdentity.RecordType.shoppingItem,
                id: $0.id,
                familyID: family.id
            )
        }
        if !saveToDisk(enqueue: tombstones) { shoppingItems = previous }
    }

    func setShoppingItemFavorite(_ title: String, isFavorite: Bool) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Favorites belong to an initialized family snapshot, never to an orphaned store.
        guard family != nil, !clean.isEmpty, clean.count <= 160 else { return }
        let previous = favoriteShoppingItemTitles
        if isFavorite {
            guard !favoriteShoppingItemTitles.contains(where: {
                $0.caseInsensitiveCompare(clean) == .orderedSame
            }) else { return }
            favoriteShoppingItemTitles.append(clean)
        } else {
            favoriteShoppingItemTitles.removeAll {
                $0.caseInsensitiveCompare(clean) == .orderedSame
            }
        }
        favoriteShoppingItemTitles.sort {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        if !saveToDisk() { favoriteShoppingItemTitles = previous }
    }

    func addGiftIdea(memberID: UUID, birthdayItemID: UUID, title: String, note: String?) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard members.contains(where: { $0.id == memberID }),
              items.contains(where: {
                  $0.id == birthdayItemID && $0.kind == .birthday && $0.memberIDs.contains(memberID)
              }),
              !clean.isEmpty, clean.count <= 160 else { return }
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = giftIdeas
        let idea = GiftIdea(memberID: memberID, birthdayItemID: birthdayItemID,
                            title: clean, note: cleanNote?.isEmpty == true ? nil : cleanNote)
        giftIdeas.append(idea)
        guard let family, let entry = prepareSyncEntry({ try FamilySyncRecordMapper.giftIdea(idea, familyID: family.id) }),
              saveToDisk(enqueue: entry) else { giftIdeas = previous; return }
    }

    func updateGiftIdea(_ idea: GiftIdea) {
        guard let index = giftIdeas.firstIndex(where: {
                  $0.id == idea.id
                    && $0.memberID == idea.memberID
                    && $0.birthdayItemID == idea.birthdayItemID
              }),
              members.contains(where: { $0.id == idea.memberID }),
              items.contains(where: {
                  $0.id == idea.birthdayItemID && $0.kind == .birthday && $0.memberIDs.contains(idea.memberID)
              }) else { return }
        let clean = idea.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 160 else { return }
        let previous = giftIdeas[index]
        var updated = idea
        updated.title = clean
        let cleanNote = idea.note?.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.note = cleanNote?.isEmpty == true ? nil : cleanNote
        giftIdeas[index] = updated
        guard let family, let entry = prepareSyncEntry({ try FamilySyncRecordMapper.giftIdea(updated, familyID: family.id) }),
              saveToDisk(enqueue: entry) else { giftIdeas[index] = previous; return }
    }

    func deleteGiftIdea(_ id: UUID) {
        guard let family, giftIdeas.contains(where: { $0.id == id }) else { return }
        let previous = giftIdeas
        giftIdeas.removeAll { $0.id == id }
        let entry = FamilySyncRecordMapper.deletion(
            recordType: CloudKitRecordIdentity.RecordType.giftIdea,
            id: id,
            familyID: family.id
        )
        if !saveToDisk(enqueue: entry) { giftIdeas = previous }
    }


    func addChristmasGift(recipient: String, title: String, note: String?, responsibleMemberID: UUID?) {
        let cleanRecipient = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRecipient.isEmpty, cleanRecipient.count <= 100,
              !cleanTitle.isEmpty, cleanTitle.count <= 160 else { return }
        let validResponsibleID = members.first(where: { $0.id == responsibleMemberID })?.id
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let family else { return }
        let previous = christmasGifts
        let gift = ChristmasGift(recipient: cleanRecipient, title: cleanTitle,
            note: cleanNote?.isEmpty == true ? nil : cleanNote, responsibleMemberID: validResponsibleID)
        christmasGifts.append(gift)
        guard let entry = prepareSyncEntry({ try FamilySyncRecordMapper.christmasGift(gift, familyID: family.id) }),
              saveToDisk(enqueue: entry) else { christmasGifts = previous; return }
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
        updated.responsibleMemberID = members.first(where: { $0.id == gift.responsibleMemberID })?.id
        christmasGifts[index] = updated
        guard let family, let entry = prepareSyncEntry({ try FamilySyncRecordMapper.christmasGift(updated, familyID: family.id) }),
              saveToDisk(enqueue: entry) else { christmasGifts[index] = previous; return }
    }

    func deleteChristmasGift(_ id: UUID) {
        guard let family, christmasGifts.contains(where: { $0.id == id }) else { return }
        let previous = christmasGifts
        christmasGifts.removeAll { $0.id == id }
        let entry = FamilySyncRecordMapper.deletion(
            recordType: CloudKitRecordIdentity.RecordType.christmasGift,
            id: id,
            familyID: family.id
        )
        if !saveToDisk(enqueue: entry) { christmasGifts = previous }
    }

    func sendMessage(_ text: String, conversationID: String, kind: FamilyConversationKind) {
        guard let senderID = members.first(where: { $0.role == .owner })?.id else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 4000 else { return }
        let previous = messages
        let message = FamilyMessage(id: UUID(), conversationID: conversationID,
                                    kind: kind, senderID: senderID, text: clean,
                                    sentAt: .now, readAt: nil)
        messages.append(message)
        if kind == .family {
            guard let family, let entry = prepareSyncEntry({ try FamilySyncRecordMapper.message(message, familyID: family.id) }),
                  saveToDisk(enqueue: entry) else { messages = previous; return }
        } else if !saveToDisk() {
            // Direct conversations remain local-only until a separate private
            // account-to-account sharing design is explicitly implemented.
            messages = previous
        }
    }

    func markConversationRead(_ conversationID: String) {
        let previous = messages
        var changedMessageIDs: [UUID] = []
        for index in messages.indices where messages[index].conversationID == conversationID
            && messages[index].readAt == nil {
            messages[index].readAt = .now
            changedMessageIDs.append(messages[index].id)
        }
        guard !changedMessageIDs.isEmpty else { return }

        let familyMessageIDs = Set(changedMessageIDs.filter { id in
            messages.first(where: { $0.id == id })?.kind == .family
        })
        let persisted: Bool
        if !familyMessageIDs.isEmpty, let family {
            do {
                let entries = try familyMessageIDs.compactMap { id -> FamilySyncJournalEntry? in
                    guard let message = messages.first(where: { $0.id == id }) else { return nil }
                    return try FamilySyncRecordMapper.message(message, familyID: family.id)
                }
                persisted = entries.isEmpty ? saveToDisk() : saveToDisk(enqueue: entries)
            } catch {
                persistenceError = "Lässtatusen kunde inte förberedas för familjesynk."
                messages = previous
                return
            }
        } else {
            // Private/direct conversation read state remains local-only.
            persisted = saveToDisk()
        }
        if !persisted { messages = previous }
    }

    func markNotificationRead(_ id: UUID) {
        guard let index = notifications.firstIndex(where: { $0.id == id }) else { return }
        let previous = notifications[index]
        notifications[index].readAt = .now
        if !saveToDisk() { notifications[index] = previous }
    }


    // MARK: - Health records

    func saveHealthRecord(_ record: HealthRecord) {
        guard let family, record.familyID == family.id,
              members.contains(where: { $0.id == record.memberID && $0.familyID == family.id }) else { return }
        let title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 160 else { return }
        let hasLatitude = record.latitude != nil
        let hasLongitude = record.longitude != nil
        guard hasLatitude == hasLongitude else { return }
        if let latitude = record.latitude, let longitude = record.longitude {
            guard latitude.isFinite, longitude.isFinite,
                  (-90...90).contains(latitude), (-180...180).contains(longitude) else { return }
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
        let existingRecord = healthRecords.first(where: { $0.id == record.id })
        let previousLinkedCalendarID = existingRecord?.calendarItemID
        let previousLinkedCalendarItem = previousLinkedCalendarID.flatMap { calendarID in
            items.first(where: { $0.id == calendarID })
        }
        let previousRecords = healthRecords
        let previousItems = items
        let previousSkippedOccurrences = skippedOccurrences
        let previousOccurrenceOverrides = occurrenceOverrides
        if updated.type == .appointment || updated.type == .followUp {
            // Once a record has a linked appointment, its stored link is authoritative.
            // A stale editor copy must not silently detach it or create an orphan event.
            let calendarID = previousLinkedCalendarID ?? updated.calendarItemID ?? UUID()
            // Never overwrite an unrelated calendar entry when an imported or
            // stale health record carries a colliding calendarItemID.
            if items.contains(where: { $0.id == calendarID })
                && previousLinkedCalendarID != calendarID {
                return
            }
            updated.calendarItemID = calendarID
            // A linked health appointment is never a shareable recurrence.
            // Remove legacy recurrence state before replacing its local projection.
            skippedOccurrences.removeAll { $0.seriesID == calendarID }
            occurrenceOverrides.removeAll { $0.seriesID == calendarID }
            let calendarItem = FamilyItem(
                id: calendarID, familyID: family.id, title: title, details: updated.notes,
                startsAt: updated.startsAt, endsAt: nil, kind: .healthVisit,
                memberID: updated.memberID, isRecurringYearly: false,
                reminderOffsets: updated.reminderOffsets, memberIDs: [updated.memberID],
                isForEveryone: false, responsibleMemberID: nil,
                location: updated.address ?? updated.location,
                latitude: updated.latitude,
                longitude: updated.longitude,
                recurrenceFrequency: FamilyRecurrenceFrequency.none
            )
            if let itemIndex = items.firstIndex(where: { $0.id == calendarID }) {
                items[itemIndex] = calendarItem
            } else {
                items.append(calendarItem)
            }
        } else {
            if let previousLinkedCalendarID {
                items.removeAll { $0.id == previousLinkedCalendarID }
                skippedOccurrences.removeAll { $0.seriesID == previousLinkedCalendarID }
                occurrenceOverrides.removeAll { $0.seriesID == previousLinkedCalendarID }
            }
            updated.calendarItemID = nil
        }
        if let index = healthRecords.firstIndex(where: { $0.id == record.id }) {
            healthRecords[index] = updated
        } else {
            healthRecords.append(updated)
        }

        // Any previously linked calendar projection may have been shared by
        // an older build. Always remove that legacy copy on edit/conversion;
        // the current health appointment remains local-only and is never upserted.
        let journalEntries: [FamilySyncJournalEntry]
        if let family, let previousLinkedCalendarItem {
            do {
                journalEntries = try recurrenceDeletionEntries(
                    for: previousLinkedCalendarItem,
                    previousSkipped: previousSkippedOccurrences,
                    previousOverrides: previousOccurrenceOverrides,
                    familyID: family.id
                )
            } catch {
                healthRecords = previousRecords
                items = previousItems
                skippedOccurrences = previousSkippedOccurrences
                occurrenceOverrides = previousOccurrenceOverrides
                persistenceError = "Hälsobesökets gamla kalenderkoppling kunde inte rensas säkert. Ändringen sparades inte."
                return
            }
        } else {
            journalEntries = []
        }
        let persisted = journalEntries.isEmpty
            ? saveToDisk()
            : saveToDisk(enqueue: journalEntries)
        if !persisted {
            healthRecords = previousRecords
            items = previousItems
            skippedOccurrences = previousSkippedOccurrences
            occurrenceOverrides = previousOccurrenceOverrides
        }
    }

    func deleteHealthRecord(_ id: UUID) {
        let previousRecords = healthRecords
        let previousItems = items
        let previousSkippedOccurrences = skippedOccurrences
        let previousOccurrenceOverrides = occurrenceOverrides
        let previousReminders = healthReminders
        let linkedCalendarID = healthRecords.first(where: { $0.id == id })?.calendarItemID
        let linkedCalendarItem = linkedCalendarID.flatMap { calendarID in
            items.first(where: { $0.id == calendarID })
        }
        healthRecords.removeAll { $0.id == id }
        if let linkedCalendarID {
            items.removeAll { $0.id == linkedCalendarID }
            skippedOccurrences.removeAll { $0.seriesID == linkedCalendarID }
            occurrenceOverrides.removeAll { $0.seriesID == linkedCalendarID }
        }
        // Record-specific reminders must not outlive the health record they describe.
        healthReminders.removeAll { $0.targetType == .record && $0.targetID == id }

        // Health data stays private. A calendar tombstone only cleans up a possible
        // legacy shared calendar representation; never enqueue the health record.
        let journalEntries: [FamilySyncJournalEntry]
        if let family, let linkedCalendarItem {
            do {
                journalEntries = try recurrenceDeletionEntries(
                    for: linkedCalendarItem,
                    previousSkipped: previousSkippedOccurrences,
                    previousOverrides: previousOccurrenceOverrides,
                    familyID: family.id
                )
            } catch {
                healthRecords = previousRecords
                items = previousItems
                skippedOccurrences = previousSkippedOccurrences
                occurrenceOverrides = previousOccurrenceOverrides
                healthReminders = previousReminders
                persistenceError = "Hälsopostens gamla kalenderkoppling kunde inte rensas säkert. Borttagningen sparades inte."
                return
            }
        } else {
            journalEntries = []
        }
        let persisted = journalEntries.isEmpty
            ? saveToDisk()
            : saveToDisk(enqueue: journalEntries)
        if !persisted {
            healthRecords = previousRecords
            items = previousItems
            skippedOccurrences = previousSkippedOccurrences
            occurrenceOverrides = previousOccurrenceOverrides
            healthReminders = previousReminders
        }
    }

    func saveHealthPrescription(_ prescription: HealthPrescription) {
        guard let family, prescription.familyID == family.id,
              members.contains(where: { $0.id == prescription.memberID && $0.familyID == family.id }) else { return }
        if let existing = healthPrescriptions.first(where: { $0.id == prescription.id }) {
            guard existing.familyID == prescription.familyID,
                  existing.memberID == prescription.memberID else { return }
        }
        let name = prescription.medicationName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 160,
              prescription.remainingRepeats.map({ $0 >= 0 }) ?? true else { return }
        var updated = prescription
        updated.medicationName = name
        updated.notes = Self.cleaned(updated.notes, limit: 2000)
        updated.updatedAt = .now
        let previousPrescriptions = healthPrescriptions
        let previousReminders = healthReminders
        if let index = healthPrescriptions.firstIndex(where: { $0.id == prescription.id }) {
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
        if !saveToDisk() {
            healthPrescriptions = previousPrescriptions
            healthReminders = previousReminders
        }
    }

    func deleteHealthPrescription(_ id: UUID) {
        let previousPrescriptions = healthPrescriptions
        let previousPickups = medicationPickups
        let previousReminders = healthReminders
        healthPrescriptions.removeAll { $0.id == id }
        // Preserve pickup history; detach it from the deleted prescription.
        for index in medicationPickups.indices where medicationPickups[index].prescriptionID == id {
            medicationPickups[index].prescriptionID = nil
        }
        healthReminders.removeAll { $0.targetType == .prescriptionRenewal && $0.targetID == id }
        if !saveToDisk() {
            healthPrescriptions = previousPrescriptions
            medicationPickups = previousPickups
            healthReminders = previousReminders
        }
    }

    func saveMedicationPickup(_ pickup: MedicationPickup) {
        guard let family, pickup.familyID == family.id,
              members.contains(where: { $0.id == pickup.memberID && $0.familyID == family.id }) else { return }
        if let existing = medicationPickups.first(where: { $0.id == pickup.id }) {
            guard existing.familyID == pickup.familyID,
                  existing.memberID == pickup.memberID else { return }
        }
        let name = pickup.medicationName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 160 else { return }
        if let prescriptionID = pickup.prescriptionID {
            guard healthPrescriptions.contains(where: {
                $0.id == prescriptionID && $0.memberID == pickup.memberID
            }) else { return }
        }
        var updated = pickup
        updated.medicationName = name
        updated.updatedAt = .now
        let previousPickups = medicationPickups
        let previousReminders = healthReminders
        if let index = medicationPickups.firstIndex(where: { $0.id == pickup.id }) {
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
        if !saveToDisk() {
            medicationPickups = previousPickups
            healthReminders = previousReminders
        }
    }

    func deleteMedicationPickup(_ id: UUID) {
        let previousPickups = medicationPickups
        let previousReminders = healthReminders
        medicationPickups.removeAll { $0.id == id }
        healthReminders.removeAll { $0.targetType == .medicationPickup && $0.targetID == id }
        if !saveToDisk() {
            medicationPickups = previousPickups
            healthReminders = previousReminders
        }
    }

    func saveHealthProfileInformation(_ information: HealthProfileInformation) {
        guard let family, information.familyID == family.id,
              members.contains(where: { $0.id == information.memberID }) else { return }
        let title = information.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 160 else { return }
        var updated = information
        updated.title = title
        updated.details = Self.cleaned(updated.details, limit: 4000)
        updated.updatedAt = .now
        let previous = healthProfileInformation
        if let index = healthProfileInformation.firstIndex(where: { $0.id == information.id }) {
            healthProfileInformation[index] = updated
        } else {
            healthProfileInformation.append(updated)
        }
        if !saveToDisk() { healthProfileInformation = previous }
    }

    func deleteHealthProfileInformation(_ id: UUID) {
        let previous = healthProfileInformation
        healthProfileInformation.removeAll { $0.id == id }
        if !saveToDisk() { healthProfileInformation = previous }
    }

    func saveHealthReminder(_ reminder: HealthReminder) {
        guard let family, reminder.familyID == family.id,
              members.contains(where: { $0.id == reminder.memberID && $0.familyID == family.id }) else { return }
        // Reminder identity and ownership are immutable after creation. Otherwise
        // a stale editor copy could silently retarget an existing reminder.
        if let existing = healthReminders.first(where: { $0.id == reminder.id }) {
            guard existing.familyID == reminder.familyID,
                  existing.memberID == reminder.memberID,
                  existing.targetType == reminder.targetType,
                  existing.targetID == reminder.targetID else { return }
        }
        let linkedTargetIsValid: Bool
        switch reminder.targetType {
        case .record:
            linkedTargetIsValid = reminder.targetID.map { targetID in
                healthRecords.contains { $0.id == targetID && $0.memberID == reminder.memberID }
            } ?? false
        case .prescriptionRenewal:
            linkedTargetIsValid = reminder.targetID.map { targetID in
                healthPrescriptions.contains { $0.id == targetID && $0.memberID == reminder.memberID }
            } ?? false
        case .medicationPickup:
            linkedTargetIsValid = reminder.targetID.map { targetID in
                medicationPickups.contains { $0.id == targetID && $0.memberID == reminder.memberID }
            } ?? false
        case .custom:
            linkedTargetIsValid = true
        }
        guard linkedTargetIsValid else { return }
        let title = reminder.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 160 else { return }
        var updated = reminder
        updated.title = title
        updated.updatedAt = .now
        let previous = healthReminders
        if let index = healthReminders.firstIndex(where: { $0.id == reminder.id }) {
            healthReminders[index] = updated
        } else {
            healthReminders.append(updated)
        }
        if !saveToDisk() { healthReminders = previous }
    }

    func deleteHealthReminder(_ id: UUID) {
        let previous = healthReminders
        healthReminders.removeAll { $0.id == id }
        if !saveToDisk() { healthReminders = previous }
    }

    private func upsertLinkedHealthReminder(
        targetType: HealthReminderTarget,
        targetID: UUID,
        memberID: UUID,
        title: String,
        firesAt: Date?,
        visibility: HealthVisibility
    ) {
        if let index = healthReminders.firstIndex(where: {
            $0.familyID == family?.id && $0.targetType == targetType && $0.targetID == targetID
        }) {
            // Do not repurpose a reminder owned by a different member.
            guard healthReminders[index].memberID == memberID else { return }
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
                familyID: family?.id ?? UUID(), memberID: memberID,
                targetType: targetType, targetID: targetID, title: title,
                firesAt: firesAt, isEnabled: true, visibility: visibility
            ))
        }
    }

    private static func cleaned(_ value: String?, limit: Int) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(limit))
    }

    /// Restore a previously exported local archive only after a corrupt snapshot
    /// has blocked normal writes. The archive is validated before any state changes.
    func restoreFromArchive(at archiveURL: URL) throws {
        guard persistenceBlockedByCorruption else {
            throw FamilyRepositoryRecoveryError.recoveryNotRequired
        }
        let archive = try FamilyLocalMigrationArchive.readValidated(from: archiveURL)
        guard archive.family.id == archive.familyID else {
            throw FamilyRepositoryRecoveryError.archiveFamilyMismatch
        }

        let previous = Snapshot(
            family: family, members: members, items: items,
            shoppingItems: shoppingItems,
            favoriteShoppingItemTitles: favoriteShoppingItemTitles,
            notifications: notifications, messages: messages,
            skippedOccurrences: skippedOccurrences,
            occurrenceOverrides: occurrenceOverrides,
            giftIdeas: giftIdeas, christmasGifts: christmasGifts,
            healthRecords: healthRecords, healthPrescriptions: healthPrescriptions,
            medicationPickups: medicationPickups,
            healthProfileInformation: healthProfileInformation,
            healthReminders: healthReminders,
            invitations: invitations,
            adultMembershipLinks: adultMembershipLinks,
            healthAccessGrants: healthAccessGrants,
            syncJournal: syncJournal
        )
        apply(archive)
        persistenceBlockedByCorruption = false
        guard saveToDisk() else {
            apply(previous)
            persistenceBlockedByCorruption = true
            throw FamilyRepositoryRecoveryError.writeFailed
        }
        persistenceError = nil
    }

    private func apply(_ archive: FamilyLocalMigrationArchive) {
        family = archive.family
        members = archive.members
        items = archive.items
        skippedOccurrences = archive.skippedOccurrences
        occurrenceOverrides = archive.occurrenceOverrides
        shoppingItems = archive.shoppingItems
        favoriteShoppingItemTitles = archive.favoriteShoppingItemTitles
        giftIdeas = archive.giftIdeas
        christmasGifts = archive.christmasGifts
        notifications = archive.notifications
        messages = archive.messages
        healthRecords = archive.healthRecords
        healthPrescriptions = archive.healthPrescriptions
        medicationPickups = archive.medicationPickups
        healthProfileInformation = archive.healthProfileInformation
        healthReminders = archive.healthReminders
        invitations = archive.invitations ?? []
        adultMembershipLinks = archive.adultMembershipLinks ?? []
        healthAccessGrants = archive.healthAccessGrants ?? []
        // Preserve validated pending work; archive recovery is not cloud acknowledgement.
        syncJournal = archive.syncJournal ?? FamilySyncMutationJournal()
    }

    private func apply(_ snapshot: Snapshot) {
        family = snapshot.family
        members = snapshot.members
        items = snapshot.items
        skippedOccurrences = snapshot.skippedOccurrences ?? []
        occurrenceOverrides = snapshot.occurrenceOverrides ?? []
        shoppingItems = snapshot.shoppingItems
        favoriteShoppingItemTitles = snapshot.favoriteShoppingItemTitles ?? []
        giftIdeas = snapshot.giftIdeas ?? []
        christmasGifts = snapshot.christmasGifts ?? []
        notifications = snapshot.notifications
        messages = snapshot.messages ?? []
        healthRecords = snapshot.healthRecords ?? []
        healthPrescriptions = snapshot.healthPrescriptions ?? []
        medicationPickups = snapshot.medicationPickups ?? []
        healthProfileInformation = snapshot.healthProfileInformation ?? []
        healthReminders = snapshot.healthReminders ?? []
        invitations = snapshot.invitations ?? []
        adultMembershipLinks = snapshot.adultMembershipLinks ?? []
        healthAccessGrants = snapshot.healthAccessGrants ?? []
        syncJournal = snapshot.syncJournal ?? FamilySyncMutationJournal()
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
        var invitations: [FamilyInvitation]? = nil
        var adultMembershipLinks: [AdultMembershipLink]? = nil
        var healthAccessGrants: [FamilyHealthAccessGrant]? = nil
        var syncJournal: FamilySyncMutationJournal? = nil
    }

    /// Persist a prepared outbox entry atomically with the current local snapshot.
    /// Only explicitly allow-listed, consent-reviewed repository mutations enqueue
    /// entries; sensitive and private-only records remain outside the shared journal.
    func enqueueSyncMutation(_ entry: FamilySyncJournalEntry) throws {
        guard let family else {
            throw FamilySyncMutationJournal.JournalError.familyUnavailable
        }
        guard entry.familyScope == CloudKitRecordIdentity.familyScope(family.id) else {
            throw FamilySyncMutationJournal.JournalError.familyScopeMismatch
        }
        var updated = syncJournal
        try updated.enqueue(entry)
        let previous = syncJournal
        syncJournal = updated
        guard saveToDisk() else {
            syncJournal = previous
            throw FamilyRepositoryRecoveryError.writeFailed
        }
    }

    /// Remove an outbox entry only after the remote operation is acknowledged.
    func acknowledgeSyncMutation(_ mutationID: UUID) throws {
        var updated = syncJournal
        updated.acknowledge(mutationID: mutationID)
        guard updated != syncJournal else { return }
        let previous = syncJournal
        syncJournal = updated
        guard saveToDisk() else {
            syncJournal = previous
            throw FamilyRepositoryRecoveryError.writeFailed
        }
    }

    func recordSyncMutationFailure(_ mutationID: UUID, message: String) throws {
        var updated = syncJournal
        updated.recordFailure(mutationID: mutationID, message: message)
        guard updated != syncJournal else { return }
        let previous = syncJournal
        syncJournal = updated
        guard saveToDisk() else {
            syncJournal = previous
            throw FamilyRepositoryRecoveryError.writeFailed
        }
    }

    private func existingCorruptSnapshotBackups() -> [URL] {
        let directory = fileURL.deletingLastPathComponent()
        let prefix = "\(fileURL.lastPathComponent).corrupt-"
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else {
            return []
        }
        return contents.filter { $0.lastPathComponent.hasPrefix(prefix) }
    }

    private func loadFromDisk() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            // A previous app version may have moved the damaged snapshot aside.
            // Keep recovery blocked across launches while its quarantine copy exists.
            if !existingCorruptSnapshotBackups().isEmpty {
                persistenceBlockedByCorruption = true
                persistenceError = "En tidigare familjedatafil finns som återställningskopia. Skrivningar är spärrade tills data har återställts."
            }
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
            try (snapshot.syncJournal ?? FamilySyncMutationJournal())
                .validate(for: snapshot.family?.id)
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
            invitations = snapshot.invitations ?? []
            adultMembershipLinks = snapshot.adultMembershipLinks ?? []
            healthAccessGrants = snapshot.healthAccessGrants ?? []
            syncJournal = snapshot.syncJournal ?? FamilySyncMutationJournal()
            shoppingItems = snapshot.shoppingItems
            favoriteShoppingItemTitles = snapshot.favoriteShoppingItemTitles ?? []
            notifications = snapshot.notifications
            messages = snapshot.messages ?? []
        } catch {
            // Keep the unreadable source in place and preserve a separate recovery copy.
            // Compare bytes rather than only checking whether any older backup exists:
            // a later, different damaged snapshot must receive its own quarantine copy.
            do {
                let currentBytes = try Data(contentsOf: fileURL)
                let alreadyPreserved = existingCorruptSnapshotBackups().contains {
                    (try? Data(contentsOf: $0)) == currentBytes
                }
                if !alreadyPreserved {
                    let recoveryURL = fileURL.deletingLastPathComponent()
                        .appendingPathComponent("\(fileURL.lastPathComponent).corrupt-\(UUID().uuidString)")
                    try currentBytes.write(to: recoveryURL, options: .atomic)
                }
                persistenceBlockedByCorruption = true
                persistenceError = "Familjedata eller synkjournalen kunde inte godkännas. Originalfilen och dess återställningskopia har bevarats. Skrivningar är spärrade tills data har återställts."
            } catch {
                // Never overwrite the only copy if recovery preservation failed.
                persistenceBlockedByCorruption = true
                persistenceError = "Befintliga familjedata eller synkjournalen kunde inte godkännas. Skrivningar har spärrats för att skydda originalfilen."
            }
        }
    }

    /// Convert mapper failures into visible persistence diagnostics instead of silently swallowing them.
    private func prepareSyncEntry<T>(_ build: () throws -> T) -> T? {
        do {
            return try build()
        } catch {
            persistenceError = "Ändringen kunde inte förberedas för familjesynk. Ingen lokal ändring sparades."
            return nil
        }
    }

    /// Enqueue and persist a domain mutation in one atomic snapshot write.
    /// The caller restores its changed domain collection if this returns false.
    @discardableResult
    private func saveToDisk(enqueue entry: FamilySyncJournalEntry) -> Bool {
        saveToDisk(enqueue: [entry])
    }

    /// Enqueue a related set of mutations and persist them with the domain snapshot
    /// in one atomic write. The journal itself is rolled back if any entry is invalid
    /// or the snapshot cannot be replaced.
    @discardableResult
    private func saveToDisk(enqueue entries: [FamilySyncJournalEntry]) -> Bool {
        guard !entries.isEmpty else { return saveToDisk() }
        var updatedJournal = syncJournal
        do {
            for entry in entries {
                try updatedJournal.enqueue(entry)
            }
        } catch {
            persistenceError = "Ändringen kunde inte registreras för synkronisering."
            return false
        }

        let previousJournal = syncJournal
        syncJournal = updatedJournal
        guard saveToDisk() else {
            syncJournal = previousJournal
            return false
        }
        return true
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
                                healthReminders: healthReminders,
                                invitations: invitations,
                                adultMembershipLinks: adultMembershipLinks,
                                healthAccessGrants: healthAccessGrants,
                                syncJournal: syncJournal)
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
