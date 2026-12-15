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

    func testValidationRejectsMismatchedRecordCounts() throws {
        let archive = makeArchive()
        let corrupted = FamilyLocalMigrationArchive(
            schemaVersion: archive.schemaVersion,
            generatedAt: archive.generatedAt,
            familyID: archive.familyID,
            audit: FamilyCloudMigrationAudit(
                schemaVersion: archive.audit.schemaVersion,
                generatedAt: archive.audit.generatedAt,
                familyID: archive.familyID,
                recordCounts: ["family": 1, "members": 2],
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
