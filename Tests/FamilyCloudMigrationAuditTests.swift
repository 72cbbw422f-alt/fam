import XCTest
@testable import Familjen

final class FamilyCloudMigrationAuditTests: XCTestCase {
    func testValidSkippedOccurrenceAndOverridePassRecurrenceAudit() {
        let familyID = UUID()
        let member = makeMember(familyID: familyID)
        let series = makeItem(familyID: familyID, memberID: member.id, frequency: .weekly)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let skipped = FamilyOccurrenceException(seriesID: series.id, occurrenceDate: date)
        var replacement = series
        replacement.title = "Flyttad"
        replacement.recurrenceFrequency = .none
        replacement.isRecurringYearly = false
        let override = FamilyOccurrenceOverride(
            seriesID: series.id,
            occurrenceDate: date.addingTimeInterval(60 * 60),
            item: replacement
        )

        let issues = FamilyCloudMigrationAudit.recurrenceIntegrityIssues(
            items: [series], skippedOccurrences: [skipped], overrides: [],
            members: [member], familyID: familyID
        )
        XCTAssertTrue(issues.isEmpty)

        let overrideIssues = FamilyCloudMigrationAudit.recurrenceIntegrityIssues(
            items: [series], skippedOccurrences: [],
            overrides: [override], members: [member], familyID: familyID
        )
        XCTAssertTrue(overrideIssues.isEmpty)
    }

    func testRecurringSeriesTimeZoneSurvivesLocalSnapshotCodableRoundTrip() throws {
        let familyID = UUID()
        let series = makeItem(familyID: familyID, memberID: nil, frequency: .monthly)

        let data = try JSONEncoder().encode(series)
        let decoded = try JSONDecoder().decode(FamilyItem.self, from: data)

        XCTAssertEqual(decoded.recurrenceTimeZoneIdentifier, "Europe/Stockholm")
        XCTAssertEqual(decoded.id, series.id)
        XCTAssertEqual(decoded.recurrenceFrequency, .monthly)
    }

    func testRecurringSeriesWithoutPersistedTimeZoneBlocksMigration() {
        let familyID = UUID()
        let legacySeries = makeItem(familyID: familyID, memberID: nil, frequency: .weekly)
        var unresolvedSeries = legacySeries
        unresolvedSeries.recurrenceTimeZoneIdentifier = nil

        let issues = FamilyCloudMigrationAudit.recurrenceIntegrityIssues(
            items: [unresolvedSeries], skippedOccurrences: [], overrides: [],
            members: [], familyID: familyID
        )

        XCTAssertTrue(issues.contains { $0.contains("saknar en giltig sparad tidszon") })
    }

    func testOrphanedAndNonRecurringExceptionsAreRejected() {
        let familyID = UUID()
        let ordinary = makeItem(familyID: familyID, memberID: nil, frequency: .none)
        let orphan = FamilyOccurrenceException(seriesID: UUID(), occurrenceDate: .now)
        let invalid = FamilyOccurrenceException(seriesID: ordinary.id, occurrenceDate: .now)

        let issues = FamilyCloudMigrationAudit.recurrenceIntegrityIssues(
            items: [ordinary], skippedOccurrences: [orphan, invalid],
            overrides: [], members: [], familyID: familyID
        )
        XCTAssertEqual(issues.count, 2)
    }

    func testDuplicateSkippedAndOverrideDaysAreDetectedAcrossDifferentTimes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        let familyID = UUID()
        let series = makeItem(familyID: familyID, memberID: nil, frequency: .weekly)
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9))!
        let later = day.addingTimeInterval(3_600)
        let skipped = [
            FamilyOccurrenceException(seriesID: series.id, occurrenceDate: day),
            FamilyOccurrenceException(seriesID: series.id, occurrenceDate: later)
        ]

        let issues = FamilyCloudMigrationAudit.recurrenceIntegrityIssues(
            items: [series], skippedOccurrences: skipped, overrides: [],
            members: [], familyID: familyID, calendar: calendar
        )
        XCTAssertTrue(issues.contains { $0.contains("Dubbla överhoppade") })
    }

    func testOverrideMustMatchSeriesIdentityAndCannotAlsoBeSkipped() {
        let familyID = UUID()
        let series = makeItem(familyID: familyID, memberID: nil, frequency: .weekly)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var wrongReplacement = makeItem(familyID: familyID, memberID: nil, frequency: .none)
        wrongReplacement.title = "Fel ID"
        let override = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: date, item: wrongReplacement
        )
        let skipped = FamilyOccurrenceException(seriesID: series.id, occurrenceDate: date)

        let identityIssues = FamilyCloudMigrationAudit.recurrenceIntegrityIssues(
            items: [series], skippedOccurrences: [],
            overrides: [override], members: [], familyID: familyID
        )
        XCTAssertTrue(identityIssues.contains { $0.contains("flyttad kalenderförekomst") })

        var validReplacement = series
        validReplacement.title = "Flyttad"
        validReplacement.recurrenceFrequency = .none
        validReplacement.isRecurringYearly = false
        let validOverride = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: date, item: validReplacement
        )
        let conflictIssues = FamilyCloudMigrationAudit.recurrenceIntegrityIssues(
            items: [series], skippedOccurrences: [skipped],
            overrides: [validOverride], members: [], familyID: familyID
        )
        XCTAssertTrue(conflictIssues.contains { $0.contains("både överhoppat och flyttat") })
    }

    func testGiftIdeasAndChristmasGiftsAreCheckedAgainstExistingFamilyMembers() {
        let familyID = UUID()
        let otherFamilyID = UUID()
        let member = makeMember(familyID: familyID)
        let otherFamilyMember = makeMember(familyID: otherFamilyID)
        let birthday = makeItem(familyID: familyID, memberID: member.id, frequency: .none)
        let otherBirthday = makeItem(familyID: otherFamilyID, memberID: otherFamilyMember.id, frequency: .none)

        let validGiftIdea = GiftIdea(
            memberID: member.id, birthdayItemID: birthday.id, title: "Valid"
        )
        let orphanGiftIdea = GiftIdea(
            memberID: otherFamilyMember.id, birthdayItemID: otherBirthday.id, title: "Orphan"
        )
        let validChristmasGift = ChristmasGift(
            recipient: "Test", title: "Valid", responsibleMemberID: member.id
        )
        let orphanChristmasGift = ChristmasGift(
            recipient: "Test", title: "Orphan", responsibleMemberID: otherFamilyMember.id
        )

        XCTAssertTrue(FamilyCloudMigrationAudit.giftRelationshipIntegrityIssues(
            giftIdeas: [validGiftIdea], christmasGifts: [validChristmasGift],
            members: [member], calendarItems: [birthday], familyID: familyID
        ).isEmpty)

        let issues = FamilyCloudMigrationAudit.giftRelationshipIntegrityIssues(
            giftIdeas: [validGiftIdea, orphanGiftIdea],
            christmasGifts: [validChristmasGift, orphanChristmasGift],
            members: [member, otherFamilyMember],
            calendarItems: [birthday, otherBirthday],
            familyID: familyID
        )
        XCTAssertEqual(issues.count, 2)
        XCTAssertTrue(issues.contains { $0.contains("presentidéer") })
        XCTAssertTrue(issues.contains { $0.contains("julklappar") })
    }

    func testMedicationPickupMustReferencePrescriptionForSameFamilyMember() {
        let familyID = UUID()
        let memberID = UUID()
        let otherMemberID = UUID()
        let prescription = HealthPrescription(
            familyID: familyID, memberID: memberID, medicationName: "Läkemedel"
        )
        let validPickup = MedicationPickup(
            familyID: familyID, memberID: memberID,
            prescriptionID: prescription.id, medicationName: "Läkemedel",
            dueAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        XCTAssertTrue(FamilyCloudMigrationAudit.medicationPickupIntegrityIssues(
            pickups: [validPickup], prescriptions: [prescription], familyID: familyID
        ).isEmpty)

        let wrongOwnerPickup = MedicationPickup(
            familyID: familyID, memberID: otherMemberID,
            prescriptionID: prescription.id, medicationName: "Läkemedel",
            dueAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let issues = FamilyCloudMigrationAudit.medicationPickupIntegrityIssues(
            pickups: [wrongOwnerPickup], prescriptions: [prescription], familyID: familyID
        )
        XCTAssertEqual(issues.count, 1)
        XCTAssertTrue(issues[0].contains("tillhör en annan familjemedlem"))

        let orphanPickup = MedicationPickup(
            familyID: familyID, memberID: memberID,
            prescriptionID: UUID(), medicationName: "Läkemedel",
            dueAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        XCTAssertEqual(FamilyCloudMigrationAudit.medicationPickupIntegrityIssues(
            pickups: [orphanPickup], prescriptions: [prescription], familyID: familyID
        ).count, 1)
    }

    private func makeMember(familyID: UUID) -> FamilyMember {
        FamilyMember(id: UUID(), familyID: familyID, displayName: "Test",
                     role: .owner, linkedUserID: nil)
    }

    private func makeItem(
        familyID: UUID,
        memberID: UUID?,
        frequency: FamilyRecurrenceFrequency
    ) -> FamilyItem {
        FamilyItem(
            id: UUID(), familyID: familyID, title: "Test", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_700_000_000),
            endsAt: nil, kind: .family, memberID: memberID,
            isRecurringYearly: frequency == .yearly, reminderOffsets: [],
            recurrenceFrequency: frequency,
            recurrenceTimeZoneIdentifier: frequency == .none ? nil : "Europe/Stockholm"
        )
    }
}
