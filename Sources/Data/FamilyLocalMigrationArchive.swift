import Foundation

/// A portable, read-only snapshot of the repository's current local data.
/// This archive is a recovery artifact; it is not a CloudKit upload payload.
/// In particular, health records must be split by visibility before any sharing.
struct FamilyLocalMigrationArchive: Codable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let generatedAt: Date
    let familyID: UUID
    let audit: FamilyCloudMigrationAudit
    let family: Family
    let members: [FamilyMember]
    let items: [FamilyItem]
    let skippedOccurrences: [FamilyOccurrenceException]
    let occurrenceOverrides: [FamilyOccurrenceOverride]
    let shoppingItems: [ShoppingItem]
    let favoriteShoppingItemTitles: [String]
    let giftIdeas: [GiftIdea]
    let christmasGifts: [ChristmasGift]
    let notifications: [FamilyNotification]
    let messages: [FamilyMessage]
    let healthRecords: [HealthRecord]
    let healthPrescriptions: [HealthPrescription]
    let medicationPickups: [MedicationPickup]
    let healthProfileInformation: [HealthProfileInformation]
    let healthReminders: [HealthReminder]
    var invitations: [FamilyInvitation]? = nil
    var adultMembershipLinks: [AdultMembershipLink]? = nil
    var healthAccessGrants: [FamilyHealthAccessGrant]? = nil
    /// Preserves pending local outbox work across recovery; never treated as proof of cloud delivery.
    var syncJournal: FamilySyncMutationJournal? = nil

    enum ArchiveError: Error {
        case unsafeSource([String])
    }

    @MainActor
    static func capture(
        from repository: any FamilyRepository,
        generatedAt: Date = .now
    ) throws -> FamilyLocalMigrationArchive {
        let audit = FamilyCloudMigrationAudit.inspect(repository, now: generatedAt)
        guard let family = repository.family else {
            throw ArchiveError.unsafeSource(["Ingen familj finns i den lokala lagringen."])
        }

        let archive = FamilyLocalMigrationArchive(
            schemaVersion: currentSchemaVersion,
            generatedAt: generatedAt,
            familyID: family.id,
            audit: audit,
            family: family,
            members: repository.members,
            items: repository.items,
            skippedOccurrences: repository.skippedOccurrences,
            occurrenceOverrides: repository.occurrenceOverrides,
            shoppingItems: repository.shoppingItems,
            favoriteShoppingItemTitles: repository.favoriteShoppingItemTitles,
            giftIdeas: repository.giftIdeas,
            christmasGifts: repository.christmasGifts,
            notifications: repository.notifications,
            messages: repository.messages,
            healthRecords: repository.healthRecords,
            healthPrescriptions: repository.healthPrescriptions,
            medicationPickups: repository.medicationPickups,
            healthProfileInformation: repository.healthProfileInformation,
            healthReminders: repository.healthReminders,
            invitations: repository.invitations,
            adultMembershipLinks: repository.adultMembershipLinks,
            healthAccessGrants: repository.healthAccessGrants,
            syncJournal: repository.syncJournal
        )
        try archive.validate()
        return archive
    }


    enum ValidationError: Error, Equatable {
        case unsupportedSchemaVersion(Int)
        case familyIdentityMismatch
        case auditSchemaVersionMismatch
        case unsafeAudit
        case recordCountMismatch(String)
        case invalidSyncJournal
    }

    /// Validate an archive after decoding it, before using it for recovery or import.
    func validate() throws {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw ValidationError.unsupportedSchemaVersion(schemaVersion)
        }
        guard family.id == familyID, audit.familyID == familyID else {
            throw ValidationError.familyIdentityMismatch
        }
        guard audit.schemaVersion == schemaVersion else {
            throw ValidationError.auditSchemaVersionMismatch
        }
        var actualCounts: [String: Int] = [
            "family": 1,
            "members": members.count,
            "calendarItems": items.count,
            "skippedOccurrences": skippedOccurrences.count,
            "occurrenceOverrides": occurrenceOverrides.count,
            "shoppingItems": shoppingItems.count,
            "favoriteShoppingItemTitles": favoriteShoppingItemTitles.count,
            "giftIdeas": giftIdeas.count,
            "christmasGifts": christmasGifts.count,
            "notifications": notifications.count,
            "messages": messages.count,
            "healthRecords": healthRecords.count,
            "healthPrescriptions": healthPrescriptions.count,
            "medicationPickups": medicationPickups.count,
            "healthProfileInformation": healthProfileInformation.count,
            "healthReminders": healthReminders.count
        ]
        if let invitations { actualCounts["invitations"] = invitations.count }
        if let adultMembershipLinks { actualCounts["adultMembershipLinks"] = adultMembershipLinks.count }
        if let healthAccessGrants { actualCounts["healthAccessGrants"] = healthAccessGrants.count }
        for (collection, actualCount) in actualCounts {
            guard audit.recordCounts[collection] == actualCount else {
                throw ValidationError.recordCountMismatch(collection)
            }
        }
        let journalEntries = syncJournal?.entries ?? []
        let expectedScope = CloudKitRecordIdentity.familyScope(familyID)
        var journalIdentities = Set<String>()
        var journalMutationIDs = Set<UUID>()
        for entry in journalEntries {
            let identity = "\(entry.recordType)|\(entry.recordName)"
            guard entry.hasValidIdentity,
                  entry.familyScope == expectedScope,
                  journalIdentities.insert(identity).inserted,
                  journalMutationIDs.insert(entry.mutationID).inserted else {
                throw ValidationError.invalidSyncJournal
            }
        }
    }

    /// Validate that this recovery archive is safe to use as a CloudKit migration source.
    /// This is deliberately separate from archive validation: an unsafe local dataset
    /// must still be exportable and recoverable without being approved for cloud upload.
    func validateForCloudMigration() throws {
        try validate()
        guard audit.isSafeToPrepareMigration else {
            throw ValidationError.unsafeAudit
        }
        // Re-check the decoded payload itself. The embedded audit is a
        // snapshot taken at export time and must never be trusted as proof
        // that the archive has not been altered or become internally stale.
        let memberIDs = Set(members.filter { $0.familyID == familyID }.map(\.id))
        let calendarItemIDs = Set(items.filter { $0.familyID == familyID }.map(\.id))
        var integrityIssues: [String] = []

        let ownerCount = members.filter { $0.familyID == familyID && $0.role == .owner }.count
        if members.isEmpty || ownerCount != 1 {
            integrityIssues.append("Familjen måste ha medlemsprofiler och exakt en ägarprofil.")
        }
        if members.contains(where: { $0.familyID != familyID }) {
            integrityIssues.append("En medlemsprofil tillhör ett annat familje-ID.")
        }
        if items.contains(where: {
            $0.familyID != familyID
                || $0.memberIDs.contains(where: { !memberIDs.contains($0) })
                || $0.responsibleMemberID.map { !memberIDs.contains($0) } == true
        }) {
            integrityIssues.append("En kalenderpost har fel familje-ID eller en saknad medlemskoppling.")
        }
        if shoppingItems.contains(where: { $0.listID != familyID }) {
            integrityIssues.append("En inköpspost tillhör inte familjens standardlista.")
        }
        if giftIdeas.contains(where: {
            !memberIDs.contains($0.memberID) || !calendarItemIDs.contains($0.birthdayItemID)
        }) {
            integrityIssues.append("En presentidé har en saknad profil eller födelsedagspost.")
        }
        if christmasGifts.contains(where: {
            $0.responsibleMemberID.map { !memberIDs.contains($0) } == true
        }) {
            integrityIssues.append("En julklapp hänvisar till en saknad ansvarig profil.")
        }
        if messages.contains(where: { !memberIDs.contains($0.senderID) }) {
            integrityIssues.append("Ett meddelande hänvisar till en avsändarprofil som saknas.")
        }

        let invitationRecords = invitations ?? []
        let membershipRecords = adultMembershipLinks ?? []
        let grantRecords = healthAccessGrants ?? []
        if invitationRecords.contains(where: { invitation in
            guard invitation.familyID == familyID,
                  invitation.expiresAt > invitation.createdAt,
                  invitation.createdAt <= generatedAt,
                  (invitation.status != .pending || invitation.expiresAt > generatedAt),
                  let invitee = members.first(where: { $0.id == invitation.memberID }),
                  invitee.familyID == familyID,
                  let inviter = members.first(where: { $0.id == invitation.createdByMemberID }) else {
                return true
            }
            return inviter.familyID != familyID || inviter.role == .child
        }) {
            integrityIssues.append("En familjeinbjudan har ogiltig familje-, profil- eller livscykelkoppling.")
        }
        for link in membershipRecords {
            guard let member = members.first(where: { $0.id == link.memberID }),
                  member.familyID == familyID,
                  link.familyID == familyID,
                  link.createdAt <= link.updatedAt,
                  AdultMembershipLinkPolicy.validate(
                    link, member: member,
                    existingLinks: membershipRecords.filter { $0.id != link.id }
                  ) == nil else {
                integrityIssues.append("En kontokoppling saknar giltig vuxenprofil eller har en ogiltig deltagaridentitet.")
                break
            }
        }
        if grantRecords.contains(where: {
            FamilyHealthAccessPolicy.validate($0, familyID: familyID, members: members, now: generatedAt) != nil
        }) {
            integrityIssues.append("Ett hälsodelningstillstånd har ogiltig profil-, samtyckes- eller datumkoppling.")
        }

        let healthRecordIDs = Set(healthRecords.map(\.id))
        let prescriptionIDs = Set(healthPrescriptions.map(\.id))
        let pickupIDs = Set(medicationPickups.map(\.id))
        if healthRecords.contains(where: { record in
            guard let calendarItemID = record.calendarItemID else { return false }
            return !items.contains {
                $0.id == calendarItemID
                    && $0.familyID == record.familyID
                    && $0.memberIDs.contains(record.memberID)
            }
        }) {
            integrityIssues.append("En vårdpost hänvisar till en kalenderpost som saknas eller tillhör en annan profil.")
        }
        if medicationPickups.contains(where: { pickup in
            guard let prescriptionID = pickup.prescriptionID else { return false }
            return !healthPrescriptions.contains {
                $0.id == prescriptionID && $0.memberID == pickup.memberID
            }
        }) {
            integrityIssues.append("En medicinuthämtning hänvisar till ett recept som saknas eller tillhör en annan profil.")
        }
        if healthReminders.contains(where: { reminder in
            guard let targetID = reminder.targetID else {
                return reminder.targetType != .custom
            }
            switch reminder.targetType {
            case .record:
                return !healthRecords.contains {
                    $0.id == targetID && $0.memberID == reminder.memberID
                }
            case .prescriptionRenewal:
                return !healthPrescriptions.contains {
                    $0.id == targetID && $0.memberID == reminder.memberID
                }
            case .medicationPickup:
                return !medicationPickups.contains {
                    $0.id == targetID && $0.memberID == reminder.memberID
                }
            case .custom:
                return false
            }
        }) {
            integrityIssues.append("En vårdpåminnelse saknar en giltig kopplad post för samma profil.")
        }

        let scopedHealthCollections: [([UUID], [UUID])] = [
            (healthRecords.map(\.familyID), healthRecords.map(\.memberID)),
            (healthPrescriptions.map(\.familyID), healthPrescriptions.map(\.memberID)),
            (medicationPickups.map(\.familyID), medicationPickups.map(\.memberID)),
            (healthProfileInformation.map(\.familyID), healthProfileInformation.map(\.memberID)),
            (healthReminders.map(\.familyID), healthReminders.map(\.memberID))
        ]
        if scopedHealthCollections.contains(where: { collection in
            collection.0.contains(where: { $0 != familyID })
                || collection.1.contains(where: { !memberIDs.contains($0) })
        }) {
            integrityIssues.append("Hälsodata har fel familje-ID eller en saknad medlemskoppling.")
        }

        integrityIssues.append(contentsOf: FamilyCloudMigrationAudit.recurrenceIntegrityIssues(
            items: items, skippedOccurrences: skippedOccurrences,
            overrides: occurrenceOverrides, members: members, familyID: familyID
        ))

        let uniqueIDCollections: [[UUID]] = [
            members.map(\.id), items.map(\.id), shoppingItems.map(\.id),
            giftIdeas.map(\.id), christmasGifts.map(\.id), notifications.map(\.id),
            messages.map(\.id), healthRecords.map(\.id), healthPrescriptions.map(\.id),
            medicationPickups.map(\.id), healthProfileInformation.map(\.id),
            healthReminders.map(\.id), invitationRecords.map(\.id),
            membershipRecords.map(\.id), grantRecords.map(\.id)
        ]
        if uniqueIDCollections.contains(where: { Set($0).count != $0.count }) {
            integrityIssues.append("Arkivet innehåller dubbla stabila post-ID:n.")
        }
        if !integrityIssues.isEmpty {
            throw ValidationError.unsafeAudit
        }

    }

    static func decodeAndValidate(_ data: Data) throws -> FamilyLocalMigrationArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive = try decoder.decode(FamilyLocalMigrationArchive.self, from: data)
        try archive.validate()
        return archive
    }

    func encodedData() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// Writes a validated recovery archive without replacing it with a
    /// partially written file if the process is interrupted.
    func writeAtomically(to url: URL) throws {
        let data = try encodedData()
        try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    static func readValidated(from url: URL) throws -> FamilyLocalMigrationArchive {
        try decodeAndValidate(Data(contentsOf: url))
    }
}
