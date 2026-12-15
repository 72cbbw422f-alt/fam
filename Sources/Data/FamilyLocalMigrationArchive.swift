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

    func encodedData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}
