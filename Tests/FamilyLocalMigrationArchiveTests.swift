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

    func testArchiveCapturePreservesPendingSyncJournal() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenArchiveJournal-\\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalFamilyStore(fileURL: directory.appendingPathComponent("family.json"))
        store.createFamily(name: "Familjen", ownerName: "Vuxen")
        store.addShoppingItem("Mjölk")

        let archive = try FamilyLocalMigrationArchive.capture(from: store)

        XCTAssertEqual(archive.syncJournal?.entries, store.syncJournal.entries)
        XCTAssertTrue(archive.syncJournal?.entries.contains {
            $0.recordType == CloudKitRecordIdentity.RecordType.shoppingItem
        } == true)
        try archive.validate()
    }

    func testArchiveRejectsJournalEntryFromAnotherFamily() throws {
        let base = makeArchive()
        let invalidEntry = FamilySyncJournalEntry(
            recordType: "FamilyMessage",
            recordName: "FamilyMessage-cross-family",
            familyScope: "another-family",
            operation: .upsert,
            payload: Data("{}".utf8)
        )
        var tampered = base
        tampered.syncJournal = FamilySyncMutationJournal()
        try tampered.syncJournal?.enqueue(invalidEntry)

        XCTAssertThrowsError(try tampered.validate()) { error in
            XCTAssertEqual(error as? FamilyLocalMigrationArchive.ValidationError, .invalidSyncJournal)
        }
    }

    func testArchiveRejectsDuplicateMutationIDsAcrossDistinctRecords() throws {
        let base = makeArchive()
        let sharedMutationID = UUID()
        let first = FamilySyncJournalEntry(
            mutationID: sharedMutationID,
            recordType: "FamilyMessage",
            recordName: "FamilyMessage-first",
            familyScope: CloudKitRecordIdentity.familyScope(base.familyID),
            operation: .upsert,
            payload: Data("{}".utf8)
        )
        let second = FamilySyncJournalEntry(
            mutationID: sharedMutationID,
            recordType: "FamilyMessage",
            recordName: "FamilyMessage-second",
            familyScope: CloudKitRecordIdentity.familyScope(base.familyID),
            operation: .upsert,
            payload: Data("{}".utf8)
        )
        let encodedEntries = try [first, second].map {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode($0))
        }
        let journalJSON: [String: Any] = ["entries": encodedEntries]
        let journalData = try JSONSerialization.data(withJSONObject: journalJSON)
        let duplicateJournal = try JSONDecoder().decode(
            FamilySyncMutationJournal.self, from: journalData
        )
        var tampered = base
        tampered.syncJournal = duplicateJournal

        XCTAssertThrowsError(try tampered.validate()) { error in
            XCTAssertEqual(error as? FamilyLocalMigrationArchive.ValidationError, .invalidSyncJournal)
        }
    }

    func testArchiveAcceptsDistinctJournalIdentityFieldsContainingDelimiter() throws {
        let base = makeArchive()
        let first = FamilySyncJournalEntry(
            recordType: "A|B", recordName: "C",
            familyScope: CloudKitRecordIdentity.familyScope(base.familyID),
            operation: .upsert, payload: Data("first".utf8)
        )
        let second = FamilySyncJournalEntry(
            recordType: "A", recordName: "B|C",
            familyScope: CloudKitRecordIdentity.familyScope(base.familyID),
            operation: .upsert, payload: Data("second".utf8)
        )
        var journal = FamilySyncMutationJournal()
        try journal.enqueue(first)
        try journal.enqueue(second)
        var archive = base
        archive.syncJournal = journal

        XCTAssertNoThrow(try archive.validate())
    }

    func testArchiveRejectsJournalWithInvalidRetryMetadata() throws {
        let base = makeArchive()
        var invalidEntry = FamilySyncJournalEntry(
            recordType: "FamilyMessage", recordName: "FamilyMessage-invalid-metadata",
            familyScope: CloudKitRecordIdentity.familyScope(base.familyID),
            operation: .upsert, payload: Data("{}".utf8)
        )
        invalidEntry.attemptCount = -1
        let encodedEntry = try JSONSerialization.jsonObject(with: JSONEncoder().encode(invalidEntry))
        let journalData = try JSONSerialization.data(withJSONObject: ["entries": [encodedEntry]])
        let decodedJournal = try JSONDecoder().decode(
            FamilySyncMutationJournal.self, from: journalData
        )
        var archive = base
        archive.syncJournal = decodedJournal

        XCTAssertThrowsError(try archive.validate()) { error in
            XCTAssertEqual(error as? FamilyLocalMigrationArchive.ValidationError, .invalidSyncJournal)
        }
    }

    func testArchivePreservesAndValidatesCollaborationMetadata() throws {
        let base = makeArchive()
        let owner = try XCTUnwrap(base.members.first)
        let adult = FamilyMember(
            id: UUID(), familyID: base.familyID, displayName: "Vuxen",
            role: .member, linkedUserID: nil
        )
        let createdAt = base.generatedAt.addingTimeInterval(-300)
        let invitation = FamilyInvitation(
            familyID: base.familyID, memberID: adult.id,
            createdByMemberID: owner.id, createdAt: createdAt,
            expiresAt: base.generatedAt.addingTimeInterval(86_400),
            status: .accepted
        )
        let link = AdultMembershipLink(
            familyID: base.familyID, memberID: adult.id,
            participantIdentity: "cloudkit-participant-1",
            state: .accepted, createdAt: createdAt, updatedAt: base.generatedAt
        )
        let grant = FamilyHealthAccessGrant(
            familyID: base.familyID, subjectMemberID: adult.id,
            grantedToMemberID: owner.id, grantedByMemberID: adult.id,
            createdAt: createdAt
        )
        let invitations = [invitation]
        let links = [link]
        let grants = [grant]
        var counts = base.audit.recordCounts
        counts["members"] = 2
        counts["invitations"] = invitations.count
        counts["adultMembershipLinks"] = links.count
        counts["healthAccessGrants"] = grants.count
        let audit = FamilyCloudMigrationAudit(
            schemaVersion: base.audit.schemaVersion,
            generatedAt: base.generatedAt, familyID: base.familyID,
            recordCounts: counts, issues: []
        )
        let archive = FamilyLocalMigrationArchive(
            schemaVersion: base.schemaVersion, generatedAt: base.generatedAt,
            familyID: base.familyID, audit: audit, family: base.family,
            members: [owner, adult], items: base.items,
            skippedOccurrences: base.skippedOccurrences,
            occurrenceOverrides: base.occurrenceOverrides,
            shoppingItems: base.shoppingItems,
            favoriteShoppingItemTitles: base.favoriteShoppingItemTitles,
            giftIdeas: base.giftIdeas, christmasGifts: base.christmasGifts,
            notifications: base.notifications, messages: base.messages,
            healthRecords: base.healthRecords,
            healthPrescriptions: base.healthPrescriptions,
            medicationPickups: base.medicationPickups,
            healthProfileInformation: base.healthProfileInformation,
            healthReminders: base.healthReminders,
            invitations: invitations, adultMembershipLinks: links,
            healthAccessGrants: grants
        )

        XCTAssertNoThrow(try archive.validate())
        XCTAssertNoThrow(try archive.validateForCloudMigration())
        let decoded = try FamilyLocalMigrationArchive.decodeAndValidate(archive.encodedData())
        XCTAssertEqual(decoded.invitations, invitations)
        XCTAssertEqual(decoded.adultMembershipLinks, links)
        XCTAssertEqual(decoded.healthAccessGrants, grants)
    }

    func testExpiredPendingInvitationBlocksCloudMigrationArchive() throws {
        let base = makeArchive()
        let owner = try XCTUnwrap(base.members.first)
        let adult = FamilyMember(
            id: UUID(), familyID: base.familyID, displayName: "Vuxen",
            role: .member, linkedUserID: nil
        )
        let createdAt = base.generatedAt.addingTimeInterval(-600)
        let invitation = FamilyInvitation(
            familyID: base.familyID, memberID: adult.id,
            createdByMemberID: owner.id, createdAt: createdAt,
            expiresAt: base.generatedAt.addingTimeInterval(-60),
            status: .pending
        )
        var counts = base.audit.recordCounts
        counts["members"] = 2
        counts["invitations"] = 1
        let audit = FamilyCloudMigrationAudit(
            schemaVersion: base.audit.schemaVersion,
            generatedAt: base.generatedAt, familyID: base.familyID,
            recordCounts: counts, issues: []
        )
        let archive = FamilyLocalMigrationArchive(
            schemaVersion: base.schemaVersion, generatedAt: base.generatedAt,
            familyID: base.familyID, audit: audit, family: base.family,
            members: [owner, adult], items: base.items,
            skippedOccurrences: base.skippedOccurrences,
            occurrenceOverrides: base.occurrenceOverrides,
            shoppingItems: base.shoppingItems,
            favoriteShoppingItemTitles: base.favoriteShoppingItemTitles,
            giftIdeas: base.giftIdeas, christmasGifts: base.christmasGifts,
            notifications: base.notifications, messages: base.messages,
            healthRecords: base.healthRecords,
            healthPrescriptions: base.healthPrescriptions,
            medicationPickups: base.medicationPickups,
            healthProfileInformation: base.healthProfileInformation,
            healthReminders: base.healthReminders,
            invitations: [invitation], adultMembershipLinks: [],
            healthAccessGrants: []
        )

        XCTAssertNoThrow(try archive.validate())
        XCTAssertThrowsError(try archive.validateForCloudMigration()) { error in
            XCTAssertEqual(error as? FamilyLocalMigrationArchive.ValidationError, .unsafeAudit)
        }
    }

    func testLegacyArchiveWithoutCollaborationFieldsRemainsReadable() throws {
        let archive = makeArchive()
        let encoded = try archive.encodedData()
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object.removeValue(forKey: "invitations")
        object.removeValue(forKey: "adultMembershipLinks")
        object.removeValue(forKey: "healthAccessGrants")

        var audit = try XCTUnwrap(object["audit"] as? [String: Any])
        var counts = try XCTUnwrap(audit["recordCounts"] as? [String: Int])
        counts.removeValue(forKey: "invitations")
        counts.removeValue(forKey: "adultMembershipLinks")
        counts.removeValue(forKey: "healthAccessGrants")
        audit["recordCounts"] = counts
        object["audit"] = audit

        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let restored = try FamilyLocalMigrationArchive.decodeAndValidate(legacyData)

        XCTAssertNil(restored.invitations)
        XCTAssertNil(restored.adultMembershipLinks)
        XCTAssertNil(restored.healthAccessGrants)
        XCTAssertNoThrow(try restored.validateForCloudMigration())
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

    func testCloudMigrationRejectsMultipleOwnerProfiles() throws {
        let archive = makeArchive()
        let owner = try XCTUnwrap(archive.members.first)
        let secondOwner = FamilyMember(
            id: UUID(), familyID: archive.familyID, displayName: "Extra ägare",
            role: .owner, linkedUserID: nil
        )
        var counts = archive.audit.recordCounts
        counts["members"] = 2
        let audit = FamilyCloudMigrationAudit(
            schemaVersion: archive.audit.schemaVersion,
            generatedAt: archive.generatedAt, familyID: archive.familyID,
            recordCounts: counts, issues: []
        )
        let tampered = FamilyLocalMigrationArchive(
            schemaVersion: archive.schemaVersion, generatedAt: archive.generatedAt,
            familyID: archive.familyID, audit: audit, family: archive.family,
            members: [owner, secondOwner], items: archive.items,
            skippedOccurrences: archive.skippedOccurrences,
            occurrenceOverrides: archive.occurrenceOverrides,
            shoppingItems: archive.shoppingItems,
            favoriteShoppingItemTitles: archive.favoriteShoppingItemTitles,
            giftIdeas: archive.giftIdeas, christmasGifts: archive.christmasGifts,
            notifications: archive.notifications, messages: archive.messages,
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

    func testRestoreFromArchivePreservesPendingJournalAcrossReopen() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenRecovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sourceStore = LocalFamilyStore(fileURL: directory.appendingPathComponent("source.json"))
        sourceStore.createFamily(name: "Familjen", ownerName: "Vuxen")
        sourceStore.addShoppingItem("Mjölk")
        let expectedEntries = sourceStore.syncJournal.entries
        XCTAssertFalse(expectedEntries.isEmpty)

        let archive = try FamilyLocalMigrationArchive.capture(from: sourceStore)
        let archiveURL = directory.appendingPathComponent("recovery.json")
        try archive.writeAtomically(to: archiveURL)

        let damagedStoreURL = directory.appendingPathComponent("damaged.json")
        try Data("not valid json".utf8).write(to: damagedStoreURL)
        let recoveringStore = LocalFamilyStore(fileURL: damagedStoreURL)
        XCTAssertTrue(recoveringStore.recoveryRequired)

        try recoveringStore.restoreFromArchive(at: archiveURL)

        XCTAssertFalse(recoveringStore.recoveryRequired)
        XCTAssertNil(recoveringStore.persistenceError)
        XCTAssertEqual(recoveringStore.syncJournal.entries, expectedEntries)

        let reopenedStore = LocalFamilyStore(fileURL: damagedStoreURL)
        XCTAssertEqual(reopenedStore.syncJournal.entries, expectedEntries)
        XCTAssertEqual(reopenedStore.shoppingItems.map(\.title), ["Mjölk"])
    }

    func testCorruptSnapshotRemainsBlockedAfterStoreReopens() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenRecoveryRestart-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let damagedStoreURL = directory.appendingPathComponent("damaged.json")
        let originalBytes = Data("original damaged family snapshot".utf8)
        try originalBytes.write(to: damagedStoreURL)

        let firstStore = LocalFamilyStore(fileURL: damagedStoreURL)
        XCTAssertTrue(firstStore.recoveryRequired)
        XCTAssertEqual(try Data(contentsOf: damagedStoreURL), originalBytes)

        let backupURLs = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("damaged.json.corrupt-") }
        XCTAssertEqual(backupURLs.count, 1)
        XCTAssertEqual(try Data(contentsOf: backupURLs[0]), originalBytes)

        let reopenedStore = LocalFamilyStore(fileURL: damagedStoreURL)
        XCTAssertTrue(reopenedStore.recoveryRequired)
        XCTAssertNil(reopenedStore.family)

        reopenedStore.createFamily(name: "Ny familj", ownerName: "Vuxen")
        XCTAssertTrue(reopenedStore.recoveryRequired)
        XCTAssertNil(reopenedStore.family)
        XCTAssertEqual(try Data(contentsOf: damagedStoreURL), originalBytes)
    }

    func testLegacyMovedCorruptBackupKeepsRecoveryBlockedAfterReopen() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenLegacyRecoveryBackup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let damagedStoreURL = directory.appendingPathComponent("damaged.json")
        let legacyBackupURL = directory.appendingPathComponent("damaged.json.corrupt-legacy")
        let originalBytes = Data("legacy damaged family snapshot".utf8)
        try originalBytes.write(to: legacyBackupURL)

        let reopenedStore = LocalFamilyStore(fileURL: damagedStoreURL)

        XCTAssertTrue(reopenedStore.recoveryRequired)
        XCTAssertNil(reopenedStore.family)
        reopenedStore.createFamily(name: "Ny familj", ownerName: "Vuxen")
        XCTAssertTrue(reopenedStore.recoveryRequired)
        XCTAssertNil(reopenedStore.family)
        XCTAssertEqual(try Data(contentsOf: legacyBackupURL), originalBytes)
    }

    func testDistinctCorruptSnapshotsArePreservedWithoutDuplicateCopies() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenDistinctRecoveryBackups-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let damagedStoreURL = directory.appendingPathComponent("damaged.json")
        let olderBytes = Data("older damaged family snapshot".utf8)
        let currentBytes = Data("newer damaged family snapshot".utf8)
        let olderBackupURL = directory.appendingPathComponent("damaged.json.corrupt-older")
        try olderBytes.write(to: olderBackupURL)
        try currentBytes.write(to: damagedStoreURL)

        let firstStore = LocalFamilyStore(fileURL: damagedStoreURL)
        XCTAssertTrue(firstStore.recoveryRequired)

        var backupURLs = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("damaged.json.corrupt-") }
        XCTAssertEqual(backupURLs.count, 2)
        XCTAssertTrue(backupURLs.contains { (try? Data(contentsOf: $0)) == olderBytes })
        XCTAssertTrue(backupURLs.contains { (try? Data(contentsOf: $0)) == currentBytes })

        let reopenedStore = LocalFamilyStore(fileURL: damagedStoreURL)
        XCTAssertTrue(reopenedStore.recoveryRequired)
        backupURLs = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("damaged.json.corrupt-") }
        XCTAssertEqual(backupURLs.count, 2)
    }

    func testInvalidRecoveryArchiveLeavesCorruptSnapshotAndRecoveryLockUntouched() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenInvalidRecoveryArchive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let damagedStoreURL = directory.appendingPathComponent("damaged.json")
        let originalBytes = Data("original damaged family snapshot".utf8)
        try originalBytes.write(to: damagedStoreURL)
        let invalidArchiveURL = directory.appendingPathComponent("invalid-recovery.json")
        try Data("{ invalid archive".utf8).write(to: invalidArchiveURL)

        let recoveringStore = LocalFamilyStore(fileURL: damagedStoreURL)
        XCTAssertTrue(recoveringStore.recoveryRequired)
        XCTAssertThrowsError(try recoveringStore.restoreFromArchive(at: invalidArchiveURL))

        XCTAssertTrue(recoveringStore.recoveryRequired)
        XCTAssertNil(recoveringStore.family)
        XCTAssertEqual(try Data(contentsOf: damagedStoreURL), originalBytes)
        let backupURLs = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("damaged.json.corrupt-") }
        XCTAssertEqual(backupURLs.count, 1)
        XCTAssertEqual(try Data(contentsOf: backupURLs[0]), originalBytes)
    }

    func testFailedArchiveRestorePreservesOriginalCorruptSnapshotBackup() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenRecoveryBackup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sourceStore = LocalFamilyStore(fileURL: directory.appendingPathComponent("source.json"))
        sourceStore.createFamily(name: "Familjen", ownerName: "Vuxen")
        let archive = try FamilyLocalMigrationArchive.capture(from: sourceStore)
        let archiveURL = directory.appendingPathComponent("recovery.json")
        try archive.writeAtomically(to: archiveURL)

        let damagedStoreURL = directory.appendingPathComponent("damaged.json")
        let originalBytes = Data("original damaged family snapshot".utf8)
        try originalBytes.write(to: damagedStoreURL)
        let recoveringStore = LocalFamilyStore(fileURL: damagedStoreURL)
        XCTAssertTrue(recoveringStore.recoveryRequired)

        try FileManager.default.removeItem(at: damagedStoreURL)
        try FileManager.default.createDirectory(at: damagedStoreURL, withIntermediateDirectories: true)
        XCTAssertThrowsError(try recoveringStore.restoreFromArchive(at: archiveURL))

        let backupURLs = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("damaged.json.corrupt-") }
        let backupURL = try XCTUnwrap(backupURLs.first)
        XCTAssertEqual(try Data(contentsOf: backupURL), originalBytes)
        XCTAssertTrue(recoveringStore.recoveryRequired)
        XCTAssertNil(recoveringStore.family)
    }

    func testFailedArchiveRestoreRollsBackJournalAndKeepsRecoveryBlocked() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenRecoveryFailure-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sourceStore = LocalFamilyStore(fileURL: directory.appendingPathComponent("source.json"))
        sourceStore.createFamily(name: "Familjen", ownerName: "Vuxen")
        sourceStore.addShoppingItem("Bröd")
        let archive = try FamilyLocalMigrationArchive.capture(from: sourceStore)
        let archiveURL = directory.appendingPathComponent("recovery.json")
        try archive.writeAtomically(to: archiveURL)

        let damagedStoreURL = directory.appendingPathComponent("damaged.json")
        try Data("not valid json".utf8).write(to: damagedStoreURL)
        let recoveringStore = LocalFamilyStore(fileURL: damagedStoreURL)
        XCTAssertTrue(recoveringStore.recoveryRequired)

        // A directory at the snapshot path forces the atomic file replacement to fail.
        try FileManager.default.removeItem(at: damagedStoreURL)
        try FileManager.default.createDirectory(at: damagedStoreURL, withIntermediateDirectories: true)
        XCTAssertThrowsError(try recoveringStore.restoreFromArchive(at: archiveURL)) { error in
            XCTAssertTrue(error is FamilyRepositoryRecoveryError)
        }

        XCTAssertTrue(recoveringStore.recoveryRequired)
        XCTAssertTrue(recoveringStore.syncJournal.entries.isEmpty)
        XCTAssertNil(recoveringStore.family)
    }

}
