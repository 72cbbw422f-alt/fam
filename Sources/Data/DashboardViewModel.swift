import Combine
import Foundation

@MainActor
final class DashboardViewModel: ObservableObject {
    @Published private(set) var family: Family?
    @Published private(set) var upcomingItems: [FamilyItem] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    private let store: any FamilyRepository

    init(store: (any FamilyRepository)? = nil) {
        self.store = store ?? FamilyRepositoryFactory.makeDefault()
    }

    var nextItem: FamilyItem? { upcomingItems.first }
    var thisWeekItems: [FamilyItem] {
        let end = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
        return upcomingItems.filter { $0.startsAt < end }
    }
    var todayItems: [FamilyItem] { upcomingItems.filter { Calendar.current.isDateInToday($0.startsAt) } }
    var tomorrowItems: [FamilyItem] { upcomingItems.filter { Calendar.current.isDateInTomorrow($0.startsAt) } }
    // Startsidan visar idag och imorgon i närtidsöversikten. De separata
    // listorna börjar därför först dagen efter, så samma aktivitet inte upprepas.
    private var startOfDayAfterTomorrow: Date {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: .now))
        return tomorrow ?? .now
    }

    // Bokade tider och vårdbesök hålls separerade från familjens kalenderhändelser.
    var upcomingAppointments: [FamilyItem] {
        upcomingItems.filter {
            $0.startsAt >= startOfDayAfterTomorrow
                && [.appointment, .healthVisit, .dentist, .medication].contains($0.kind)
        }
        .prefix(3).map { $0 }
    }

    var upcomingEvents: [FamilyItem] {
        upcomingItems.filter {
            $0.startsAt >= startOfDayAfterTomorrow
                && [.event, .school, .activity, .trip, .celebration, .family, .work].contains($0.kind)
        }
        .prefix(4).map { $0 }
    }

    var upcomingBirthdays: [FamilyItem] {
        let limit = Calendar.current.date(byAdding: .day, value: 14, to: .now) ?? .now
        return upcomingItems.filter {
            $0.kind == .birthday && $0.startsAt >= startOfDayAfterTomorrow && $0.startsAt <= limit
        }
        .prefix(1).map { $0 }
    }

    func load() async {
        isLoading = true
        family = store.family
        let privateHealthCalendarIDs = Set(
            store.healthRecords
                .filter { $0.visibility == .personal }
                .compactMap(\.calendarItemID)
        )
        let dashboardItems = store.items.filter { !privateHealthCalendarIDs.contains($0.id) }
        upcomingItems = Self.project(dashboardItems, from: .now, skipping: store.skippedOccurrences, overrides: store.occurrenceOverrides)
        isLoading = false
    }

    static func project(_ source: [FamilyItem], from date: Date, skipping exceptions: [FamilyOccurrenceException] = [],
                        overrides: [FamilyOccurrenceOverride] = [], timeZone: TimeZone = .current) -> [FamilyItem] {
        return source.compactMap { item in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = item.recurrenceTimeZoneIdentifier
                .flatMap(TimeZone.init(identifier:)) ?? timeZone
            let frequency = item.recurrenceFrequency == .none && item.isRecurringYearly
                ? FamilyRecurrenceFrequency.yearly : item.recurrenceFrequency
            guard frequency != .none else {
                return item.startsAt >= date ? item : nil
            }

            let anchor = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second],
                                                 from: item.startsAt)
            let hour = anchor.hour ?? 0
            let minute = anchor.minute ?? 0
            let second = anchor.second ?? 0

            func dateInMonth(year: Int, month: Int) -> Date? {
                guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                      let days = calendar.range(of: .day, in: .month, for: first) else { return nil }
                let day = min(anchor.day ?? 1, days.count)
                return calendar.date(from: DateComponents(year: year, month: month, day: day,
                                                          hour: hour, minute: minute, second: second))
            }

            // Only honor persisted overrides whose original date is still part of
            // this recurrence and has not been explicitly skipped. The calendar
            // window projection applies the same rule; keeping dashboard/reminder
            // projection aligned prevents stale snapshots from resurfacing events.
            let validOverrides = overrides.filter { override in
                guard override.seriesID == item.id,
                      !exceptions.contains(where: {
                          $0.seriesID == item.id
                              && calendar.isDate($0.occurrenceDate, inSameDayAs: override.occurrenceDate)
                      }),
                      let expected = DashboardViewModel.project(
                          [item], from: calendar.startOfDay(for: override.occurrenceDate),
                          overrides: [], timeZone: timeZone
                      ).first else { return false }
                return calendar.isDate(expected.startsAt, inSameDayAs: override.occurrenceDate)
            }

            var next: Date?
            switch frequency {
            case .none:
                return item.startsAt >= date ? item : nil
            case .weekly:
                let interval = calendar.dateComponents([.day], from: item.startsAt, to: date).day ?? 0
                let weeks = max(0, (interval + 6) / 7)
                next = calendar.date(byAdding: .day, value: weeks * 7, to: item.startsAt)
                while let candidate = next, candidate < date {
                    next = calendar.date(byAdding: .day, value: 7, to: candidate)
                }
            case .monthly:
                let current = calendar.dateComponents([.year, .month], from: date)
                let anchorMonth = calendar.dateComponents([.year, .month], from: item.startsAt)
                let monthDelta = (current.year! - anchorMonth.year!) * 12
                    + (current.month! - anchorMonth.month!)
                var offset = max(0, monthDelta)
                while next == nil {
                    let absoluteMonth = (anchorMonth.year! * 12 + anchorMonth.month! - 1) + offset
                    let year = absoluteMonth / 12
                    let month = absoluteMonth % 12 + 1
                    if let candidate = dateInMonth(year: year, month: month), candidate >= date {
                        next = candidate
                    } else {
                        offset += 1
                    }
                }
            case .yearly:
                let currentYear = calendar.component(.year, from: date)
                let anchorYear = anchor.year ?? currentYear
                var year = max(anchorYear, currentYear)
                while next == nil {
                    if let candidate = dateInMonth(year: year, month: anchor.month ?? 1), candidate >= date {
                        next = candidate
                    } else {
                        year += 1
                    }
                }
            }

            func nextOccurrence(after occurrence: Date) -> Date? {
                switch frequency {
                case .none:
                    return nil
                case .weekly:
                    return calendar.date(byAdding: .day, value: 7, to: occurrence)
                case .monthly:
                    guard let firstOfNextMonth = calendar.date(byAdding: .month, value: 1,
                                                                 to: calendar.dateInterval(of: .month, for: occurrence)?.start ?? occurrence) else {
                        return nil
                    }
                    let parts = calendar.dateComponents([.year, .month], from: firstOfNextMonth)
                    return dateInMonth(year: parts.year ?? 2000, month: parts.month ?? 1)
                case .yearly:
                    let year = calendar.component(.year, from: occurrence) + 1
                    return dateInMonth(year: year, month: anchor.month ?? 1)
                }
            }

            guard var occurrence = next else { return nil }
            var attempts = 0
            // Each exception can suppress at most one projected occurrence.
            // Avoid an arbitrary 400-occurrence ceiling for long-running series.
            let maximumAttempts = exceptions.filter { $0.seriesID == item.id }.count
                + overrides.filter { $0.seriesID == item.id }.count + 1
            var projectedCandidates: [FamilyItem] = []
            while true {
                let isSkipped = exceptions.contains {
                    $0.seriesID == item.id && calendar.isDate($0.occurrenceDate, inSameDayAs: occurrence)
                }
                let matchingOverride = validOverrides.first {
                    calendar.isDate($0.occurrenceDate, inSameDayAs: occurrence)
                }

                if let matchingOverride {
                    if matchingOverride.item.startsAt >= date {
                        projectedCandidates.append(matchingOverride.item)
                    }
                } else if !isSkipped {
                    var projected = item
                    projected.startsAt = occurrence
                    projectedCandidates.append(projected)
                    break
                }

                guard attempts < maximumAttempts, let candidate = nextOccurrence(after: occurrence),
                      candidate > occurrence else { break }
                occurrence = candidate
                attempts += 1
            }

            // An override can belong to an older original date but be moved into
            // the future. Include it when choosing the next effective occurrence.
            projectedCandidates.append(contentsOf: validOverrides.compactMap { override in
                guard override.item.startsAt >= date else { return nil }
                return override.item
            })
            return projectedCandidates.min { $0.startsAt < $1.startsAt }
        }.sorted { $0.startsAt < $1.startsAt }
    }
    /// Projects every occurrence in a requested calendar window.
    /// The dashboard's `project` remains a next-occurrence projection; the
    /// calendar needs all dates in the currently displayed month.
    static func projectOccurrences(
        _ source: [FamilyItem],
        from startDate: Date,
        through endDate: Date,
        skipping exceptions: [FamilyOccurrenceException] = [],
        overrides: [FamilyOccurrenceOverride] = [],
        timeZone: TimeZone = .current
    ) -> [FamilyItem] {
        guard startDate <= endDate else { return [] }
        return source.flatMap { item -> [FamilyItem] in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = item.recurrenceTimeZoneIdentifier
                .flatMap(TimeZone.init(identifier:)) ?? timeZone
            let frequency = item.recurrenceFrequency == .none && item.isRecurringYearly
                ? FamilyRecurrenceFrequency.yearly : item.recurrenceFrequency
            guard frequency != .none else {
                return item.startsAt >= startDate && item.startsAt <= endDate ? [item] : []
            }

            var results: [FamilyItem] = []
            let anchor = calendar.dateComponents(
                [.year, .month, .day, .hour, .minute, .second], from: item.startsAt
            )
            let hour = anchor.hour ?? 0
            let minute = anchor.minute ?? 0
            let second = anchor.second ?? 0

            func dateInMonth(year: Int, month: Int) -> Date? {
                guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                      let days = calendar.range(of: .day, in: .month, for: first) else { return nil }
                return calendar.date(from: DateComponents(
                    year: year, month: month, day: min(anchor.day ?? 1, days.count),
                    hour: hour, minute: minute, second: second
                ))
            }

            func nextOccurrence(after occurrence: Date) -> Date? {
                switch frequency {
                case .none:
                    return nil
                case .weekly:
                    return calendar.date(byAdding: .day, value: 7, to: occurrence)
                case .monthly:
                    guard let monthStart = calendar.dateInterval(of: .month, for: occurrence)?.start,
                          let nextMonth = calendar.date(byAdding: .month, value: 1, to: monthStart) else {
                        return nil
                    }
                    let parts = calendar.dateComponents([.year, .month], from: nextMonth)
                    return dateInMonth(year: parts.year ?? 2000, month: parts.month ?? 1)
                case .yearly:
                    return dateInMonth(
                        year: calendar.component(.year, from: occurrence) + 1,
                        month: anchor.month ?? 1
                    )
                }
            }

            var occurrence: Date?
            switch frequency {
            case .none:
                occurrence = nil
            case .weekly:
                let dayDelta = calendar.dateComponents([.day], from: item.startsAt, to: startDate).day ?? 0
                let weeks = max(0, (dayDelta + 6) / 7)
                occurrence = calendar.date(byAdding: .day, value: weeks * 7, to: item.startsAt)
                while let candidate = occurrence, candidate < startDate {
                    occurrence = calendar.date(byAdding: .day, value: 7, to: candidate)
                }
            case .monthly:
                let startParts = calendar.dateComponents([.year, .month], from: startDate)
                let endParts = calendar.dateComponents([.year, .month], from: endDate)
                guard let anchorYear = anchor.year, let anchorMonth = anchor.month,
                      let startYear = startParts.year, let startMonth = startParts.month,
                      let endYear = endParts.year, let endMonth = endParts.month else {
                    return []
                }
                let firstMonth = max(
                    anchorYear * 12 + anchorMonth - 1,
                    startYear * 12 + startMonth - 1
                )
                let lastMonth = endYear * 12 + endMonth - 1
                var absoluteMonth = firstMonth
                while absoluteMonth <= lastMonth {
                    let year = absoluteMonth / 12
                    let month = absoluteMonth % 12 + 1
                    if let candidate = dateInMonth(year: year, month: month),
                       candidate >= startDate, candidate <= endDate {
                        occurrence = candidate
                        break
                    }
                    absoluteMonth += 1
                }
            case .yearly:
                let startYear = calendar.component(.year, from: startDate)
                let endYear = calendar.component(.year, from: endDate)
                var year = max(anchor.year ?? startYear, startYear)
                while year <= endYear {
                    if let candidate = dateInMonth(year: year, month: anchor.month ?? 1),
                       candidate >= startDate, candidate <= endDate {
                        occurrence = candidate
                        break
                    }
                    year += 1
                }
            }

            // A persisted replacement is visible only while its original date
            // still belongs to this recurrence and has not been explicitly skipped.
            // This also makes legacy/corrupt snapshots fail closed instead of
            // rendering orphaned replacements in the calendar.
            let validOverrides = overrides.filter { override in
                guard override.seriesID == item.id,
                      !exceptions.contains(where: {
                          $0.seriesID == item.id
                              && calendar.isDate($0.occurrenceDate, inSameDayAs: override.occurrenceDate)
                      }),
                      let expected = DashboardViewModel.project(
                          [item], from: calendar.startOfDay(for: override.occurrenceDate),
                          overrides: [], timeZone: timeZone
                      ).first else { return false }
                return calendar.isDate(expected.startsAt, inSameDayAs: override.occurrenceDate)
            }
            var includedOverrideDates: [Date] = []
            results.append(contentsOf: validOverrides.compactMap { override in
                guard override.item.startsAt >= startDate,
                      override.item.startsAt <= endDate,
                      !includedOverrideDates.contains(where: {
                          calendar.isDate($0, inSameDayAs: override.occurrenceDate)
                      }) else { return nil }
                includedOverrideDates.append(override.occurrenceDate)
                return override.item
            })

            while let candidate = occurrence, candidate <= endDate {
                let matchingOverride = validOverrides.first {
                    calendar.isDate($0.occurrenceDate, inSameDayAs: candidate)
                }
                let isSkipped = exceptions.contains {
                    $0.seriesID == item.id && calendar.isDate($0.occurrenceDate, inSameDayAs: candidate)
                }
                if matchingOverride == nil && !isSkipped {
                    var projected = item
                    projected.startsAt = candidate
                    results.append(projected)
                }
                guard let next = nextOccurrence(after: candidate), next > candidate else { break }
                occurrence = next
            }
            return results
        }.sorted {
            if $0.startsAt == $1.startsAt {
                return $0.id.uuidString < $1.id.uuidString
            }
            return $0.startsAt < $1.startsAt
        }
    }

}
