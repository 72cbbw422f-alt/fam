import XCTest
@testable import Familjen

final class FamilyLocalMigrationArchiveTests: XCTestCase {
    private func makeArchive() -> FamilyLocalMigrationArchive {
        let familyID = UUID()
        let family = Family(id: familyID, name: "Testfamiljen")
        let owner = FamilyMember(
            id: UUID(), familyID: familyID, displayName: "Ägare",
            role: .owner, linkedUserID: nil
        )
        let counts = [
            "family": 1, "members": 1, "calendarItems": 0,
            "skippedOccurrences": 0, "occurrenceOverrides": 0,
            "shoppingItems": 0, "favoriteShoppingItemTitles": 0,
            "giftIdeas": 0, "christmasGifts": 0, "notifications": 0,
            "messages": 0, "healthRecords": 0, "healthPrescriptions": 0,
            "medicationPickups": 0, "healthProfileInformation": 0,
            "healthReminders": 0
        ]
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let audit = FamilyCloudMigrationAudit(
            schemaVersion: 1, generatedAt: now, familyID: familyID,
            recordCounts: counts, issues: []
        )
        return FamilyLocalMigrationArchive(
            schemaVersion: 1, generatedAt: now, familyID: familyID,
            audit: audit, family: family, members: [owner],
            items: [], skippedOccurrences: [], occurrenceOverrides: [],
            shoppingItems: [], favoriteShoppingItemTitles: [],
            giftIdeas: [], christmasGifts: [], notifications: [],
            messages: [], healthRecords: [], healthPrescriptions: [],
            medicationPickups: [], healthProfileInformation: [],
            healthReminders: []
        )
    }

    func testArchiveEncodesAndDecodesWithValidation() throws {
        let original = makeArchive()
        let data = try original.encodedData()
        let restored = try FamilyLocalMigrationArchive.decodeAndValidate(data)

        XCTAssertEqual(restored.familyID, original.familyID)
        XCTAssertEqual(restored.family, original.family)
        XCTAssertEqual(restored.members, original.members)
        XCTAssertEqual(restored.audit.recordCounts, original.audit.recordCounts)
    }

    func testArchiveCanBeWrittenAtomicallyAndReadBackWithValidation() throws {
        let archive = makeArchive()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenArchive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("family-recovery.json")

        try archive.writeAtomically(to: url)
        let restored = try FamilyLocalMigrationArchive.readValidated(from: url)

        XCTAssertEqual(restored.familyID, archive.familyID)
        XCTAssertEqual(restored.members, archive.members)
        XCTAssertEqual(restored.schemaVersion, FamilyLocalMigrationArchive.currentSchemaVersion)
    }

    func testUnsafeLocalDataCanStillBeArchivedButNotApprovedForCloudMigration() throws {
        let archive = makeArchive()
        let unsafeAudit = FamilyCloudMigrationAudit(
            schemaVersion: archive.audit.schemaVersion,
            generatedAt: archive.audit.generatedAt,
            familyID: archive.familyID,
            recordCounts: archive.audit.recordCounts,
            issues: ["En profil saknas."]
        )
        let recoveryArchive = FamilyLocalMigrationArchive(
            schemaVersion: archive.schemaVersion,
            generatedAt: archive.generatedAt,
            familyID: archive.familyID,
            audit: unsafeAudit,
            family: archive.family,
            members: archive.members,
            items: archive.items,
            skippedOccurrences: archive.skippedOccurrences,
            occurrenceOverrides: archive.occurrenceOverrides,
            shoppingItems: archive.shoppingItems,
            favoriteShoppingItemTitles: archive.favoriteShoppingItemTitles,
            giftIdeas: archive.giftIdeas,
            christmasGifts: archive.christmasGifts,
            notifications: archive.notifications,
            messages: archive.messages,
            healthRecords: archive.healthRecords,
            healthPrescriptions: archive.healthPrescriptions,
            medicationPickups: archive.medicationPickups,
            healthProfileInformation: archive.healthProfileInformation,
            healthReminders: archive.healthReminders
        )

        XCTAssertNoThrow(try recoveryArchive.validate())
        XCTAssertNoThrow(try recoveryArchive.encodedData())
        XCTAssertThrowsError(try recoveryArchive.validateForCloudMigration()) { error in
            XCTAssertEqual(error as? FamilyLocalMigrationArchive.ValidationError, .unsafeAudit)
        }
    }

    func testValidationRejectsFamilyIdentityMismatch() throws {
        let archive = makeArchive()
        let mismatched = FamilyLocalMigrationArchive(
            schemaVersion: archive.schemaVersion,
            generatedAt: archive.generatedAt,
            familyID: UUID(),
            audit: archive.audit,
            family: archive.family,
            members: archive.members,
            items: archive.items,
            skippedOccurrences: archive.skippedOccurrences,
            occurrenceOverrides: archive.occurrenceOverrides,
            shoppingItems: archive.shoppingItems,
            favoriteShoppingItemTitles: archive.favoriteShoppingItemTitles,
            giftIdeas: archive.giftIdeas,
            christmasGifts: archive.christmasGifts,
            notifications: archive.notifications,
            messages: archive.messages,
            healthRecords: archive.healthRecords,
            healthPrescriptions: archive.healthPrescriptions,
            medicationPickups: archive.medicationPickups,
            healthProfileInformation: archive.healthProfileInformation,
            healthReminders: archive.healthReminders
        )

        XCTAssertThrowsError(try mismatched.validate()) { error in
            XCTAssertEqual(
                error as? FamilyLocalMigrationArchive.ValidationError,
                .familyIdentityMismatch
            )
        }
    }

    func testValidationRejectsMismatchedRecordCounts() throws {
        let archive = makeArchive()
        var mismatchedCounts = archive.audit.recordCounts
        mismatchedCounts["members"] = 2
        let corrupted = FamilyLocalMigrationArchive(
            schemaVersion: archive.schemaVersion,
            generatedAt: archive.generatedAt,
            familyID: archive.familyID,
            audit: FamilyCloudMigrationAudit(
                schemaVersion: archive.audit.schemaVersion,
                generatedAt: archive.audit.generatedAt,
                familyID: archive.familyID,
                recordCounts: mismatchedCounts,
                issues: []
            ),
            family: archive.family, members: archive.members,
            items: [], skippedOccurrences: [], occurrenceOverrides: [],
            shoppingItems: [], favoriteShoppingItemTitles: [],
            giftIdeas: [], christmasGifts: [], notifications: [],
            messages: [], healthRecords: [], healthPrescriptions: [],
            medicationPickups: [], healthProfileInformation: [],
            healthReminders: []
        )

        XCTAssertThrowsError(try corrupted.validate()) { error in
            XCTAssertEqual(
                error as? FamilyLocalMigrationArchive.ValidationError,
                .recordCountMismatch("members")
            )
        }
    }

    func testValidationRechecksRelationshipsInsteadOfTrustingEmbeddedAudit() throws {
        let archive = makeArchive()
        let originalOwner = try XCTUnwrap(archive.members.first)
        let foreignOwner = FamilyMember(
            id: originalOwner.id,
            familyID: UUID(),
            displayName: originalOwner.displayName,
            role: originalOwner.role,
            linkedUserID: originalOwner.linkedUserID
        )
        let tampered = FamilyLocalMigrationArchive(
            schemaVersion: archive.schemaVersion,
            generatedAt: archive.generatedAt,
            familyID: archive.familyID,
            audit: archive.audit,
            family: archive.family,
            members: [foreignOwner],
            items: archive.items,
            skippedOccurrences: archive.skippedOccurrences,
            occurrenceOverrides: archive.occurrenceOverrides,
            shoppingItems: archive.shoppingItems,
            favoriteShoppingItemTitles: archive.favoriteShoppingItemTitles,
            giftIdeas: archive.giftIdeas,
            christmasGifts: archive.christmasGifts,
            notifications: archive.notifications,
            messages: archive.messages,
            healthRecords: archive.healthRecords,
            healthPrescriptions: archive.healthPrescriptions,
            medicationPickups: archive.medicationPickups,
            healthProfileInformation: archive.healthProfileInformation,
            healthReminders: archive.healthReminders
        )

        XCTAssertThrowsError(try tampered.validateForCloudMigration()) { error in
            XCTAssertEqual(error as? FamilyLocalMigrationArchive.ValidationError, .unsafeAudit)
        }
    }

    func testValidationRejectsDuplicateStableIDsEvenWhenCountsMatch() throws {
        let archive = makeArchive()
        let owner = try XCTUnwrap(archive.members.first)
        var matchingCounts = archive.audit.recordCounts
        matchingCounts["members"] = 2
        let matchingAudit = FamilyCloudMigrationAudit(
            schemaVersion: archive.audit.schemaVersion,
            generatedAt: archive.audit.generatedAt,
            familyID: archive.familyID,
            recordCounts: matchingCounts,
            issues: []
        )
        let tampered = FamilyLocalMigrationArchive(
            schemaVersion: archive.schemaVersion,
            generatedAt: archive.generatedAt,
            familyID: archive.familyID,
            audit: matchingAudit,
            family: archive.family,
            members: [owner, owner],
            items: archive.items,
            skippedOccurrences: archive.skippedOccurrences,
            occurrenceOverrides: archive.occurrenceOverrides,
            shoppingItems: archive.shoppingItems,
            favoriteShoppingItemTitles: archive.favoriteShoppingItemTitles,
            giftIdeas: archive.giftIdeas,
            christmasGifts: archive.christmasGifts,
            notifications: archive.notifications,
            messages: archive.messages,
            healthRecords: archive.healthRecords,
            healthPrescriptions: archive.healthPrescriptions,
            medicationPickups: archive.medicationPickups,
            healthProfileInformation: archive.healthProfileInformation,
            healthReminders: archive.healthReminders
        )

        XCTAssertThrowsError(try tampered.validateForCloudMigration()) { error in
            XCTAssertEqual(error as? FamilyLocalMigrationArchive.ValidationError, .unsafeAudit)
        }
    }

    func testValidationRejectsMismatchedAuditSchemaVersion() throws {
        let archive = makeArchive()
        let mismatchedAudit = FamilyCloudMigrationAudit(
            schemaVersion: 2,
            generatedAt: archive.audit.generatedAt,
            familyID: archive.familyID,
            recordCounts: archive.audit.recordCounts,
            issues: []
        )
        let tampered = FamilyLocalMigrationArchive(
            schemaVersion: archive.schemaVersion,
            generatedAt: archive.generatedAt,
            familyID: archive.familyID,
            audit: mismatchedAudit,
            family: archive.family,
            members: archive.members,
            items: archive.items,
            skippedOccurrences: archive.skippedOccurrences,
            occurrenceOverrides: archive.occurrenceOverrides,
            shoppingItems: archive.shoppingItems,
            favoriteShoppingItemTitles: archive.favoriteShoppingItemTitles,
            giftIdeas: archive.giftIdeas,
            christmasGifts: archive.christmasGifts,
            notifications: archive.notifications,
            messages: archive.messages,
            healthRecords: archive.healthRecords,
            healthPrescriptions: archive.healthPrescriptions,
            medicationPickups: archive.medicationPickups,
            healthProfileInformation: archive.healthProfileInformation,
            healthReminders: archive.healthReminders
        )

        XCTAssertThrowsError(try tampered.validate()) { error in
            XCTAssertEqual(
                error as? FamilyLocalMigrationArchive.ValidationError,
                .auditSchemaVersionMismatch
            )
        }
    }

    func testValidationRejectsUnsupportedSchemaVersion() throws {
        let archive = makeArchive()
        let unsupported = FamilyLocalMigrationArchive(
            schemaVersion: 99,
            generatedAt: archive.generatedAt,
            familyID: archive.familyID,
            audit: archive.audit, family: archive.family,
            members: archive.members, items: [],
            skippedOccurrences: [], occurrenceOverrides: [],
            shoppingItems: [], favoriteShoppingItemTitles: [],
            giftIdeas: [], christmasGifts: [], notifications: [],
            messages: [], healthRecords: [], healthPrescriptions: [],
            medicationPickups: [], healthProfileInformation: [],
            healthReminders: []
        )

        XCTAssertThrowsError(try unsupported.validate()) { error in
            XCTAssertEqual(
                error as? FamilyLocalMigrationArchive.ValidationError,
                .unsupportedSchemaVersion(99)
            )
        }
    }
}
