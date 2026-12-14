import Foundation

/// Read-only preflight for the first local-to-CloudKit migration.
/// This type deliberately does not mutate or export the local store.
struct FamilyCloudMigrationAudit: Equatable {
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
