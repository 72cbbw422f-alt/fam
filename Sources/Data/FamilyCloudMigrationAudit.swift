import Foundation

/// Read-only preflight for the first local-to-CloudKit migration.
/// This type deliberately does not mutate or export the local store.
struct FamilyCloudMigrationAudit: Codable, Equatable {
    let schemaVersion: Int
    let generatedAt: Date
    let familyID: UUID?
    let recordCounts: [String: Int]
    let issues: [String]

    var isSafeToPrepareMigration: Bool {
        familyID != nil && issues.isEmpty
    }

    @MainActor
    static func inspect(_ repository: any FamilyRepository, now: Date = .now) -> FamilyCloudMigrationAudit {
        let family = repository.family
        let members = repository.members
        let items = repository.items

        var issues: [String] = []
        if family == nil {
            issues.append("Ingen familj finns i den lokala lagringen.")
        }
        if let family {
            if members.isEmpty {
                issues.append("Familjen saknar medlemsprofiler.")
            }
            if members.contains(where: { $0.familyID != family.id }) {
                issues.append("En eller flera medlemsprofiler tillhör ett annat familje-ID.")
            }
            if !members.contains(where: { $0.role == .owner }) {
                issues.append("Familjen saknar ägarprofil.")
            }
            let memberIDs = Set(members.map(\.id))
            let calendarItemIDs = Set(items.map(\.id))
            if repository.shoppingItems.contains(where: { $0.listID != family.id }) {
                issues.append("En eller flera inköpsposter tillhör inte den aktiva familjens standardlista.")
            }
            for item in items {
                if item.familyID != family.id {
                    issues.append("En kalenderpost tillhör ett annat familje-ID.")
                    break
                }
                if item.memberIDs.contains(where: { !memberIDs.contains($0) })
                    || item.responsibleMemberID.map({ !memberIDs.contains($0) }) == true {
                    issues.append("En kalenderpost refererar till en medlemsprofil som saknas.")
                    break
                }
            }
            let scopedHealthCollections: [(String, [UUID], [UUID])] = [
                ("hälsoposter", repository.healthRecords.map(\.familyID), repository.healthRecords.map(\.memberID)),
                ("recept", repository.healthPrescriptions.map(\.familyID), repository.healthPrescriptions.map(\.memberID)),
                ("medicinuthämtningar", repository.medicationPickups.map(\.familyID), repository.medicationPickups.map(\.memberID)),
                ("hälsoprofiler", repository.healthProfileInformation.map(\.familyID), repository.healthProfileInformation.map(\.memberID)),
                ("hälsopåminnelser", repository.healthReminders.map(\.familyID), repository.healthReminders.map(\.memberID))
            ]
            for (label, familyIDs, profileIDs) in scopedHealthCollections {
                if familyIDs.contains(where: { $0 != family.id }) {
                    issues.append("En eller flera poster i \(label) tillhör ett annat familje-ID.")
                }
                if profileIDs.contains(where: { !memberIDs.contains($0) }) {
                    issues.append("En eller flera poster i \(label) saknar medlemsprofil.")
                }
            }
            if repository.giftIdeas.contains(where: {
                !memberIDs.contains($0.memberID) || !calendarItemIDs.contains($0.birthdayItemID)
            }) {
                issues.append("En eller flera presentidéer har en saknad profil eller födelsedagspost.")
            }
            if repository.christmasGifts.contains(where: {
                $0.responsibleMemberID.map { !memberIDs.contains($0) } == true
            }) {
                issues.append("En eller flera julklappar hänvisar till en saknad ansvarig profil.")
            }
        }

        appendDuplicateIssue(label: "medlemsprofiler", ids: members.map(\.id), to: &issues)
        appendDuplicateIssue(label: "kalenderposter", ids: items.map(\.id), to: &issues)
        appendDuplicateIssue(label: "inköpsposter", ids: repository.shoppingItems.map(\.id), to: &issues)
        appendDuplicateIssue(label: "presentidéer", ids: repository.giftIdeas.map(\.id), to: &issues)
        appendDuplicateIssue(label: "julklappar", ids: repository.christmasGifts.map(\.id), to: &issues)
        appendDuplicateIssue(label: "notiser", ids: repository.notifications.map(\.id), to: &issues)
        appendDuplicateIssue(label: "meddelanden", ids: repository.messages.map(\.id), to: &issues)
        appendDuplicateIssue(label: "hälsoposter", ids: repository.healthRecords.map(\.id), to: &issues)
        appendDuplicateIssue(label: "recept", ids: repository.healthPrescriptions.map(\.id), to: &issues)
        appendDuplicateIssue(label: "medicinuthämtningar", ids: repository.medicationPickups.map(\.id), to: &issues)
        appendDuplicateIssue(label: "hälsoprofiler", ids: repository.healthProfileInformation.map(\.id), to: &issues)
        appendDuplicateIssue(label: "hälsopåminnelser", ids: repository.healthReminders.map(\.id), to: &issues)

        let counts = [
            "family": family == nil ? 0 : 1,
            "members": members.count,
            "calendarItems": items.count,
            "skippedOccurrences": repository.skippedOccurrences.count,
            "occurrenceOverrides": repository.occurrenceOverrides.count,
            "shoppingItems": repository.shoppingItems.count,
            "favoriteShoppingItemTitles": repository.favoriteShoppingItemTitles.count,
            "giftIdeas": repository.giftIdeas.count,
            "christmasGifts": repository.christmasGifts.count,
            "notifications": repository.notifications.count,
            "messages": repository.messages.count,
            "healthRecords": repository.healthRecords.count,
            "healthPrescriptions": repository.healthPrescriptions.count,
            "medicationPickups": repository.medicationPickups.count,
            "healthProfileInformation": repository.healthProfileInformation.count,
            "healthReminders": repository.healthReminders.count
        ]

        return FamilyCloudMigrationAudit(
            schemaVersion: 1,
            generatedAt: now,
            familyID: family?.id,
            recordCounts: counts,
            issues: issues
        )
    }

    private static func appendDuplicateIssue(label: String, ids: [UUID], to issues: inout [String]) {
        guard Set(ids).count != ids.count else { return }
        issues.append("Dubbla stabila ID:n hittades bland \(label).")
    }
}
