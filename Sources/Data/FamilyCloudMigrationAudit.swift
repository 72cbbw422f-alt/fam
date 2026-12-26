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
            let ownerCount = members.filter { $0.familyID == family.id && $0.role == .owner }.count
            if ownerCount != 1 {
                issues.append("Familjen måste ha exakt en ägarprofil.")
            }
            let memberIDs = Set(members.map(\.id))
            let calendarItemIDs = Set(items.map(\.id))
            if repository.shoppingItems.contains(where: { $0.listID != family.id }) {
                issues.append("En eller flera inköpsposter tillhör inte den aktiva familjens standardlista.")
            }
            issues.append(contentsOf: recurrenceIntegrityIssues(
                items: items,
                skippedOccurrences: repository.skippedOccurrences,
                overrides: repository.occurrenceOverrides,
                members: members,
                familyID: family.id
            ))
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
            issues.append(contentsOf: Self.medicationPickupIntegrityIssues(
                pickups: repository.medicationPickups,
                prescriptions: repository.healthPrescriptions,
                familyID: family.id
            ))
            issues.append(contentsOf: Self.giftRelationshipIntegrityIssues(
                giftIdeas: repository.giftIdeas,
                christmasGifts: repository.christmasGifts,
                members: members,
                calendarItems: items,
                familyID: family.id
            ))
            if repository.invitations.contains(where: { invitation in
                guard invitation.familyID == family.id,
                      invitation.expiresAt > invitation.createdAt,
                      invitation.createdAt <= now,
                      (invitation.status != .pending || invitation.expiresAt > now),
                      let invitee = members.first(where: { $0.id == invitation.memberID }),
                      invitee.familyID == family.id,
                      let inviter = members.first(where: { $0.id == invitation.createdByMemberID }) else {
                    return true
                }
                return inviter.familyID != family.id || inviter.role == .child
            }) {
                issues.append("En eller flera familjeinbjudningar har ogiltig profil- eller livscykelkoppling.")
            }
            for link in repository.adultMembershipLinks {
                guard let member = members.first(where: { $0.id == link.memberID }),
                      link.familyID == family.id,
                      link.createdAt <= link.updatedAt,
                      AdultMembershipLinkPolicy.validate(
                        link, member: member,
                        existingLinks: repository.adultMembershipLinks.filter { $0.id != link.id }
                      ) == nil else {
                    issues.append("En eller flera kontokopplingar har ogiltig vuxenprofil eller deltagaridentitet.")
                    break
                }
            }
            if repository.healthAccessGrants.contains(where: {
                FamilyHealthAccessPolicy.validate($0, familyID: family.id, members: members, now: now) != nil
            }) {
                issues.append("Ett eller flera hälsodelningstillstånd har ogiltig profil-, samtyckes- eller datumkoppling.")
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
        appendDuplicateIssue(label: "familjeinbjudningar", ids: repository.invitations.map(\.id), to: &issues)
        appendDuplicateIssue(label: "kontokopplingar", ids: repository.adultMembershipLinks.map(\.id), to: &issues)
        appendDuplicateIssue(label: "hälsodelningstillstånd", ids: repository.healthAccessGrants.map(\.id), to: &issues)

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
            "healthReminders": repository.healthReminders.count,
            "invitations": repository.invitations.count,
            "adultMembershipLinks": repository.adultMembershipLinks.count,
            "healthAccessGrants": repository.healthAccessGrants.count
        ]

        return FamilyCloudMigrationAudit(
            schemaVersion: 1,
            generatedAt: now,
            familyID: family?.id,
            recordCounts: counts,
            issues: issues
        )
    }


    /// Validates gift references against records belonging to the active family.
    static func giftRelationshipIntegrityIssues(
        giftIdeas: [GiftIdea],
        christmasGifts: [ChristmasGift],
        members: [FamilyMember],
        calendarItems: [FamilyItem],
        familyID: UUID
    ) -> [String] {
        let memberIDs = Set(members.filter { $0.familyID == familyID }.map(\\.id))
        let birthdayItemIDs = Set(calendarItems.filter { $0.familyID == familyID }.map(\\.id))
        var issues: [String] = []

        if giftIdeas.contains(where: {
            !memberIDs.contains($0.memberID) || !birthdayItemIDs.contains($0.birthdayItemID)
        }) {
            issues.append("En eller flera presentidéer har en saknad profil eller födelsedagspost.")
        }
        if christmasGifts.contains(where: {
            $0.responsibleMemberID.map { !memberIDs.contains($0) } == true
        }) {
            issues.append("En eller flera julklappar hänvisar till en saknad ansvarig profil.")
        }
        return issues
    }

    /// Validates recurrence metadata without changing the local repository.
    /// Ensure linked medication pickups point to a prescription owned by the same
    /// family member. A missing optional link remains valid for standalone pickup records.
    static func medicationPickupIntegrityIssues(
        pickups: [MedicationPickup],
        prescriptions: [HealthPrescription],
        familyID: UUID
    ) -> [String] {
        let prescriptionsByID = Dictionary(
            prescriptions.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var issues: [String] = []
        for pickup in pickups where pickup.familyID == familyID {
            guard let prescriptionID = pickup.prescriptionID else { continue }
            guard let prescription = prescriptionsByID[prescriptionID],
                  prescription.familyID == familyID,
                  prescription.memberID == pickup.memberID else {
                issues.append("En medicinuthämtning hänvisar till ett recept som saknas eller tillhör en annan familjemedlem.")
                break
            }
        }
        return issues
    }


    /// Occurrence identity is the original local calendar day, not its clock time.
    static func recurrenceIntegrityIssues(
        items: [FamilyItem],
        skippedOccurrences: [FamilyOccurrenceException],
        overrides: [FamilyOccurrenceOverride],
        members: [FamilyMember],
        familyID: UUID,
        calendar _: Calendar = .current
    ) -> [String] {
        var issues: [String] = []
        let seriesByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let memberIDs = Set(members.filter { $0.familyID == familyID }.map(\.id))

        func dayKey(seriesID: UUID, date: Date) -> String? {
            guard date.timeIntervalSince1970.isFinite,
                  let series = seriesByID[seriesID],
                  let identifier = series.recurrenceTimeZoneIdentifier,
                  let timeZone = TimeZone(identifier: identifier) else { return nil }
            var seriesCalendar = Calendar(identifier: .gregorian)
            seriesCalendar.timeZone = timeZone
            let components = seriesCalendar.dateComponents([.year, .month, .day], from: date)
            return String(
                format: "%@-%04d%02d%02d",
                seriesID.uuidString,
                components.year ?? 0, components.month ?? 0, components.day ?? 0
            )
        }

        func isRecurring(_ item: FamilyItem) -> Bool {
            item.recurrenceFrequency != .none || item.isRecurringYearly
        }

        for series in items where series.familyID == familyID && isRecurring(series) {
            guard let identifier = series.recurrenceTimeZoneIdentifier,
                  TimeZone(identifier: identifier) != nil else {
                issues.append("En återkommande kalenderpost saknar en giltig sparad tidszon och kan inte migreras säkert.")
                continue
            }
        }

        var skippedKeys = Set<String>()
        for exception in skippedOccurrences {
            guard let series = seriesByID[exception.seriesID],
                  series.familyID == familyID,
                  isRecurring(series),
                  let key = dayKey(seriesID: exception.seriesID, date: exception.occurrenceDate) else {
                issues.append("Ett överhoppat kalenderdatum saknar en giltig återkommande serie eller ett giltigt datum.")
                continue
            }
            if !skippedKeys.insert(key).inserted {
                issues.append("Dubbla överhoppade kalenderdatum hittades för samma serie och kalenderdag.")
            }
        }

        var overrideKeys = Set<String>()
        for override in overrides {
            guard let series = seriesByID[override.seriesID],
                  series.familyID == familyID,
                  isRecurring(series),
                  override.item.id == series.id,
                  override.item.familyID == familyID,
                  !isRecurring(override.item),
                  let key = dayKey(seriesID: override.seriesID, date: override.occurrenceDate) else {
                issues.append("En flyttad kalenderförekomst saknar en giltig återkommande serie, ersättningspost eller ett giltigt datum.")
                continue
            }
            if override.item.memberIDs.contains(where: { !memberIDs.contains($0) })
                || override.item.responsibleMemberID.map({ !memberIDs.contains($0) }) == true {
                issues.append("En flyttad kalenderförekomst refererar till en medlemsprofil som saknas.")
            }
            if !overrideKeys.insert(key).inserted {
                issues.append("Dubbla flyttade kalenderförekomster hittades för samma serie och kalenderdag.")
            }
            if skippedKeys.contains(key) {
                issues.append("Ett kalenderdatum är både överhoppat och flyttat i samma serie.")
            }
        }
        return issues
    }

    private static func appendDuplicateIssue(label: String, ids: [UUID], to issues: inout [String]) {
        guard Set(ids).count != ids.count else { return }
        issues.append("Dubbla stabila ID:n hittades bland \(label).")
    }
}
