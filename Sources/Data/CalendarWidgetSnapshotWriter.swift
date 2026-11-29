import Foundation
import WidgetKit

@MainActor
enum CalendarWidgetSnapshotWriter {
    static func publish(familyName: String?, members: [FamilyMember], items: [FamilyItem],
                        skipping: [FamilyOccurrenceException], overrides: [FamilyOccurrenceOverride],
                        healthRecords: [HealthRecord], now: Date = .now) {
        let privateHealthCalendarIDs = Set(
            healthRecords.filter { $0.visibility == .personal }.compactMap(\.calendarItemID)
        )
        let visibleItems = items.filter { !privateHealthCalendarIDs.contains($0.id) }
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
