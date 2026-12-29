import Foundation
import WidgetKit

private extension Sequence where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

@MainActor
enum CalendarWidgetSnapshotWriter {
    /// Only explicitly shared health visits may appear in the family widget.
    /// Orphaned health-visit calendar items fail closed.
    nonisolated static func visibleCalendarItems(items: [FamilyItem], healthRecords: [HealthRecord]) -> [FamilyItem] {
        let privateCalendarIDs = Set(
            healthRecords.filter { $0.visibility == .personal }.compactMap(\.calendarItemID)
        )
        let recordsByCalendarID = Dictionary(grouping: healthRecords.compactMap { record -> (UUID, HealthRecord)? in
            guard let calendarItemID = record.calendarItemID else { return nil }
            return (calendarItemID, record)
        }, by: { $0.0 })

        return items.compactMap { item in
            guard !privateCalendarIDs.contains(item.id) else { return nil }
            guard item.kind == .healthVisit else { return item }
            guard let linkedRecords = recordsByCalendarID[item.id]?
                .map { $0.1 }
                .filter { $0.familyID == item.familyID },
                  !linkedRecords.isEmpty else { return nil }
            // If inconsistent duplicate links exist, a private record always wins.
            guard linkedRecords.allSatisfy({ $0.visibility == .sharedSummary }) else { return nil }

            // A shared summary must never expose the calendar item's free-text title,
            // notes, location or other clinical details.
            var safeItem = item
            safeItem.title = linkedRecords.map { $0.type.title }.uniqued().joined(separator: " / ")
            safeItem.details = nil
            safeItem.location = nil
            safeItem.latitude = nil
            safeItem.longitude = nil
            safeItem.memberIDs = Array(Set(linkedRecords.map(\.memberID))).sorted { $0.uuidString < $1.uuidString }
            safeItem.isForEveryone = false
            safeItem.responsibleMemberID = nil
            safeItem.reminderOffsets = nil
            return safeItem
        }
    }

    nonisolated static func itemsForActiveFamily(familyID: UUID?, items: [FamilyItem],
                                                   healthRecords: [HealthRecord]) -> [FamilyItem] {
        guard let familyID else { return [] }
        let familyItems = items.filter { $0.familyID == familyID }
        let familyRecords = healthRecords.filter { $0.familyID == familyID }
        return visibleCalendarItems(items: familyItems, healthRecords: familyRecords)
    }

    nonisolated static func occurrenceDataForActiveFamily(
        familyID: UUID?, items: [FamilyItem], skipping: [FamilyOccurrenceException],
        overrides: [FamilyOccurrenceOverride]
    ) -> (skipping: [FamilyOccurrenceException], overrides: [FamilyOccurrenceOverride]) {
        guard let familyID else { return ([], []) }
        let activeSeriesIDs = Set(items.filter { $0.familyID == familyID }.map(\\.id))
        return (
            skipping.filter { activeSeriesIDs.contains($0.seriesID) },
            overrides.filter {
                $0.item.familyID == familyID && activeSeriesIDs.contains($0.seriesID)
            }
        )
    }

    static func publish(familyID: UUID?, familyName: String?, members: [FamilyMember], items: [FamilyItem],
                        skipping: [FamilyOccurrenceException], overrides: [FamilyOccurrenceOverride],
                        healthRecords: [HealthRecord], now: Date = .now) {
        // A missing active family must clear the shared widget snapshot rather than
        // leave the previous household's information visible.
        let scopedMembers = familyID.map { id in members.filter { $0.familyID == id } } ?? []
        let visibleItems = Self.itemsForActiveFamily(
            familyID: familyID, items: items, healthRecords: healthRecords
        )
        let occurrenceData = Self.occurrenceDataForActiveFamily(
            familyID: familyID, items: items, skipping: skipping, overrides: overrides
        )
        let projected = DashboardViewModel.project(
            visibleItems, from: now, skipping: occurrenceData.skipping, overrides: occurrenceData.overrides
        )
        let snapshot = CalendarWidgetSnapshot.make(
            familyName: familyID == nil ? nil : familyName,
            members: scopedMembers, items: projected, now: now
        )
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: CalendarWidgetSnapshot.appGroupIdentifier
        ) else { return }
        let fileURL = container.appendingPathComponent(CalendarWidgetSnapshot.fileName)
        do {
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // The primary local database remains authoritative.
        }
    }
}
