import Foundation

/// CloudKit allowlist for calendar records. This is intentionally separate
/// from local calendar visibility: showing an entry in the family UI does not
/// authorize uploading its source health record or sensitive appointment data.
enum CalendarCloudSharingPolicy {
    enum Decision: Equatable {
        case share
        case keepLocalOnly
        case rejectFamilyScopeMismatch
        case rejectMissingSeries
    }

    static func decision(
        for item: FamilyItem,
        activeFamilyID: UUID,
        healthRecords: [HealthRecord]
    ) -> Decision {
        guard item.familyID == activeFamilyID else {
            return .rejectFamilyScopeMismatch
        }

        let linkedHealthRecord = healthRecords.contains {
            $0.familyID == activeFamilyID && $0.calendarItemID == item.id
        }
        guard !linkedHealthRecord else { return .keepLocalOnly }

        switch item.kind {
        case .healthVisit, .dentist, .medication:
            return .keepLocalOnly
        default:
            return .share
        }
    }

    static func decision(
        for exception: FamilyOccurrenceException,
        activeFamilyID: UUID,
        items: [FamilyItem],
        healthRecords: [HealthRecord]
    ) -> Decision {
        guard let series = items.first(where: { $0.id == exception.seriesID }) else {
            return .rejectMissingSeries
        }
        return decision(for: series, activeFamilyID: activeFamilyID, healthRecords: healthRecords)
    }

    static func decision(
        for override: FamilyOccurrenceOverride,
        activeFamilyID: UUID,
        items: [FamilyItem],
        healthRecords: [HealthRecord]
    ) -> Decision {
        guard let series = items.first(where: { $0.id == override.seriesID }) else {
            return .rejectMissingSeries
        }
        guard override.item.id == series.id,
              override.item.familyID == activeFamilyID else {
            return .rejectFamilyScopeMismatch
        }
        let seriesDecision = decision(for: series, activeFamilyID: activeFamilyID, healthRecords: healthRecords)
        guard seriesDecision == .share else { return seriesDecision }
        return decision(for: override.item, activeFamilyID: activeFamilyID, healthRecords: healthRecords)
    }
}
