import Foundation

struct CalendarWidgetSnapshot: Codable, Equatable {
    static let appGroupIdentifier = "group.se.familjen.shared"
    static let fileName = "calendar-widget-snapshot.json"
    static let maximumEvents = 30

    var familyName: String?
    var generatedAt: Date
    var events: [CalendarWidgetEvent]

    static func make(familyName: String?, members: [FamilyMember], items: [FamilyItem],
                     now: Date = .now) -> CalendarWidgetSnapshot {
        // Be defensive against duplicate member records in imported or legacy data.
        // Keep the first display name instead of trapping during widget publication.
        let memberNames = members.reduce(into: [UUID: String]()) { result, member in
            if result[member.id] == nil {
                result[member.id] = member.displayName
            }
        }
        let calendar = Calendar.current
        let eligible = items
            .filter {
                [.birthday, .event, .healthVisit, .school, .activity, .trip, .celebration, .family, .work].contains($0.kind)
                    && ($0.startsAt >= now || calendar.isDate($0.startsAt, inSameDayAs: now))
            }
            .sorted { $0.startsAt < $1.startsAt }

        // Reserve room for tomorrow so a very busy current day cannot make
        // the medium widget incorrectly appear empty for the next day.
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let todayPriority = eligible.filter { calendar.isDate($0.startsAt, inSameDayAs: now) }.prefix(27)
        let tomorrowPriority = eligible.filter { calendar.isDate($0.startsAt, inSameDayAs: tomorrow) }.prefix(3)
        var selectedIDs = Set(todayPriority.map(\.id))
        selectedIDs.formUnion(tomorrowPriority.map(\.id))
        var selected = Array(todayPriority) + Array(tomorrowPriority)
        for item in eligible where selected.count < maximumEvents && !selectedIDs.contains(item.id) {
            selected.append(item)
            selectedIDs.insert(item.id)
        }
        selected.sort { $0.startsAt < $1.startsAt }

        let projected = selected
            .map { item in
                CalendarWidgetEvent(
                    id: item.id, title: item.title, startsAt: item.startsAt,
                    kindName: item.kind.displayName, symbol: item.kind.symbol,
                    memberNames: item.memberIDs.compactMap { memberNames[$0] },
                    isForEveryone: item.isForEveryone
                )
            }
        return CalendarWidgetSnapshot(familyName: familyName, generatedAt: now, events: Array(projected))
    }

    var todayEvents: [CalendarWidgetEvent] {
        events.filter { Calendar.current.isDateInToday($0.startsAt) }
    }

    var tomorrowEvents: [CalendarWidgetEvent] {
        events.filter { Calendar.current.isDateInTomorrow($0.startsAt) }
    }

    /// Re-evaluate against the current calendar when WidgetKit renders a cached snapshot.
    /// This prevents yesterday's entries from appearing as upcoming after midnight
    /// or after the device's time zone changes.
    var upcomingEvents: [CalendarWidgetEvent] {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: .now)
        return events.filter { $0.startsAt >= startOfToday }
    }
}

struct CalendarWidgetEvent: Codable, Equatable, Identifiable {
    var id: UUID
    var title: String
    var startsAt: Date
    var kindName: String
    var symbol: String
    var memberNames: [String]
    var isForEveryone: Bool

    var participantLabel: String {
        if isForEveryone { return "Hela familjen" }
        if memberNames.isEmpty { return "Ej tilldelad" }
        return memberNames.joined(separator: ", ")
    }
}
