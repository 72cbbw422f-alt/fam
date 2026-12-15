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

    enum ArchiveError: Error {
        case unsafeSource([String])
    }

    @MainActor
    static func capture(
        from repository: any FamilyRepository,
        generatedAt: Date = .now
    ) throws -> FamilyLocalMigrationArchive {
        let audit = FamilyCloudMigrationAudit.inspect(repository, now: generatedAt)
        guard audit.isSafeToPrepareMigration, let family = repository.family else {
            throw ArchiveError.unsafeSource(audit.issues.isEmpty
                ? ["Ingen familj finns i den lokala lagringen."]
                : audit.issues)
        }

        return FamilyLocalMigrationArchive(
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
            healthReminders: repository.healthReminders
        )
    }


    enum ValidationError: Error, Equatable {
        case unsupportedSchemaVersion(Int)
        case familyIdentityMismatch
        case unsafeAudit
        case recordCountMismatch(String)
    }

    /// Validate an archive after decoding it, before using it for recovery or import.
    func validate() throws {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw ValidationError.unsupportedSchemaVersion(schemaVersion)
        }
        guard family.id == familyID, audit.familyID == familyID else {
            throw ValidationError.familyIdentityMismatch
        }
        guard audit.isSafeToPrepareMigration else {
            throw ValidationError.unsafeAudit
        }

        let actualCounts: [String: Int] = [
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
        for (collection, actualCount) in actualCounts {
            guard audit.recordCounts[collection] == actualCount else {
                throw ValidationError.recordCountMismatch(collection)
            }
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
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}
