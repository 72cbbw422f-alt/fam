import Foundation
import WidgetKit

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

        return items.filter { item in
            guard !privateCalendarIDs.contains(item.id) else { return false }
            guard item.kind == .healthVisit else { return true }
            guard let linkedRecords = recordsByCalendarID[item.id], !linkedRecords.isEmpty else { return false }
            // If inconsistent duplicate links exist, a private record always wins.
            return linkedRecords.allSatisfy { $0.1.visibility == .sharedSummary }
        }
    }

    static func publish(familyName: String?, members: [FamilyMember], items: [FamilyItem],
                        skipping: [FamilyOccurrenceException], overrides: [FamilyOccurrenceOverride],
                        healthRecords: [HealthRecord], now: Date = .now) {
        let visibleItems = Self.visibleCalendarItems(items: items, healthRecords: healthRecords)
        let projected = DashboardViewModel.project(
            visibleItems, from: now, skipping: skipping, overrides: overrides
        )
        let snapshot = CalendarWidgetSnapshot.make(
            familyName: familyName, members: members, items: projected, now: now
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
