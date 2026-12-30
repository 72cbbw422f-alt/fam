import XCTest
@testable import Familjen

@MainActor
final class LocalReminderSchedulerTests: XCTestCase {
    func testWeeklyRecurringItemSchedulesReminderForNextOccurrence() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9, minute: 30)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 12)))
        let item = FamilyItem(id: UUID(), familyID: UUID(), title: "Veckomöte",
            details: nil, startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [3600], recurrenceFrequency: .weekly)

        let candidate = try XCTUnwrap(LocalReminderScheduler.makeCandidates(for: [item], now: now).first)
        let occurrence = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: candidate.item.startsAt)
        XCTAssertEqual(occurrence.year, 2026)
        XCTAssertEqual(occurrence.month, 11)
        XCTAssertEqual(occurrence.day, 23)
        XCTAssertEqual(occurrence.hour, 9)
        XCTAssertEqual(occurrence.minute, 30)
        XCTAssertEqual(candidate.fireDate, candidate.item.startsAt.addingTimeInterval(-3600))
        XCTAssertGreaterThan(candidate.fireDate, now)
    }

    func testMonthlyRecurringItemSchedulesReminderForClampedDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 31, hour: 8)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 2, day: 1, hour: 7)))
        let item = FamilyItem(id: UUID(), familyID: UUID(), title: "Månadsrutin",
            details: nil, startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [3600], recurrenceFrequency: .monthly)

        let candidate = try XCTUnwrap(LocalReminderScheduler.makeCandidates(for: [item], now: now).first)
        let occurrence = calendar.dateComponents([.year, .month, .day, .hour], from: candidate.item.startsAt)
        XCTAssertEqual(occurrence.year, 2026)
        XCTAssertEqual(occurrence.month, 2)
        XCTAssertEqual(occurrence.day, 28)
        XCTAssertEqual(occurrence.hour, 8)
        XCTAssertGreaterThan(candidate.fireDate, now)
    }

    func testDayBasedRemindersKeepLocalWallClockTimeAcrossDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        let eventDate = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2027, month: 3, day: 28, hour: 9
        )))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2027, month: 3, day: 20, hour: 8
        )))
        let item = FamilyItem(
            id: UUID(), familyID: UUID(), title: "Sommartidsmöte",
            details: nil, startsAt: eventDate, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false,
            reminderOffsets: [7 * 24 * 60 * 60, 24 * 60 * 60, 60 * 60]
        )

        let candidates = LocalReminderScheduler.makeCandidates(
            for: [item], now: now, using: calendar
        )
        let week = try XCTUnwrap(candidates.first { $0.offset == 7 * 24 * 60 * 60 })
        let day = try XCTUnwrap(candidates.first { $0.offset == 24 * 60 * 60 })
        let hour = try XCTUnwrap(candidates.first { $0.offset == 60 * 60 })

        let weekParts = calendar.dateComponents([.month, .day, .hour], from: week.fireDate)
        XCTAssertEqual(weekParts.month, 3)
        XCTAssertEqual(weekParts.day, 21)
        XCTAssertEqual(weekParts.hour, 9)
        XCTAssertEqual(eventDate.timeIntervalSince(week.fireDate), 167 * 60 * 60)

        let dayParts = calendar.dateComponents([.month, .day, .hour], from: day.fireDate)
        XCTAssertEqual(dayParts.month, 3)
        XCTAssertEqual(dayParts.day, 27)
        XCTAssertEqual(dayParts.hour, 9)
        XCTAssertEqual(eventDate.timeIntervalSince(day.fireDate), 23 * 60 * 60)

        XCTAssertEqual(hour.fireDate, eventDate.addingTimeInterval(-60 * 60))
    }

    func testPastNonRecurringItemDoesNotCreateReminder() {
        let item = FamilyItem(id: UUID(), familyID: UUID(), title: "Gammal bokning",
            details: nil, startsAt: Date(timeIntervalSince1970: 1_700_000_000),
            endsAt: nil, kind: .appointment, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [0])
        XCTAssertTrue(LocalReminderScheduler.makeCandidates(for: [item], now: .now).isEmpty)
    }
    func testSkippedRecurringOccurrenceDoesNotScheduleReminder() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 8)))
        let item = FamilyItem(id: UUID(), familyID: UUID(), title: "Veckomöte", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [3600], recurrenceFrequency: .weekly)
        let nextOccurrence = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 9)))
        let exception = FamilyOccurrenceException(seriesID: item.id, occurrenceDate: nextOccurrence)

        let candidates = LocalReminderScheduler.makeCandidates(for: [item], now: now, skipping: [exception])
        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(calendar.component(.day, from: candidate.item.startsAt), 30)
    }

    func testMovedOccurrenceOverrideSchedulesReminderAtNewDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 8)))
        let item = FamilyItem(id: UUID(), familyID: UUID(), title: "Veckomöte", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [3600], recurrenceFrequency: .weekly)
        let originalOccurrence = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 9)))
        let movedDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 11)))
        var overrideItem = item
        overrideItem.title = "Veckomöte – flyttat"
        overrideItem.startsAt = movedDate
        let override = FamilyOccurrenceOverride(seriesID: item.id, occurrenceDate: originalOccurrence, item: overrideItem)

        let candidate = try XCTUnwrap(LocalReminderScheduler.makeCandidates(
            for: [item], now: now, overrides: [override]
        ).first)
        XCTAssertEqual(candidate.item.title, "Veckomöte – flyttat")
        XCTAssertEqual(candidate.item.startsAt, movedDate)
        XCTAssertEqual(candidate.fireDate, movedDate.addingTimeInterval(-3600))
    }


    func testMovedPastOccurrenceStillSchedulesReminderFromOriginalSeries() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 8)))
        let originalOccurrence = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 9)))
        let movedDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 11)))
        let item = FamilyItem(id: UUID(), familyID: UUID(), title: "Veckomöte", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [3600], recurrenceFrequency: .weekly)
        var movedItem = item
        movedItem.title = "Veckomöte – flyttat"
        movedItem.startsAt = movedDate
        let override = FamilyOccurrenceOverride(seriesID: item.id, occurrenceDate: originalOccurrence, item: movedItem)

        let candidate = try XCTUnwrap(LocalReminderScheduler.makeCandidates(
            for: [item], now: now, overrides: [override]
        ).first)
        XCTAssertEqual(candidate.item.title, "Veckomöte – flyttat")
        XCTAssertEqual(candidate.item.startsAt, movedDate)
        XCTAssertEqual(candidate.fireDate, movedDate.addingTimeInterval(-3600))
    }


    func testDuplicateAndNegativeReminderOffsetsAreIgnored() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let item = FamilyItem(
            id: UUID(), familyID: UUID(), title: "Testaktivitet",
            details: nil, startsAt: now.addingTimeInterval(7_200),
            endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [3_600, 3_600, -60, 0]
        )

        let candidates = LocalReminderScheduler.makeCandidates(for: [item], now: now)

        XCTAssertEqual(candidates.map(\.offset), [3_600, 0])
        XCTAssertEqual(Set(candidates.map(\.id)).count, candidates.count)
        XCTAssertTrue(candidates.allSatisfy { $0.fireDate > now })
    }

    func testCalendarReminderCandidatesRespectSharedPendingLimit() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let items = (0..<40).map { index in
            FamilyItem(
                id: UUID(), familyID: UUID(), title: "Aktivitet \(index)",
                details: nil, startsAt: now.addingTimeInterval(10_000 + Double(index)),
                endsAt: nil, kind: .event, memberID: nil,
                isRecurringYearly: false, reminderOffsets: [3_600, 1_800]
            )
        }

        let candidates = LocalReminderScheduler.makeCandidates(for: items, now: now)

        XCTAssertEqual(candidates.count, 60)
        let sortedIDs = candidates.sorted {
            if $0.fireDate != $1.fireDate { return $0.fireDate < $1.fireDate }
            if $0.item.id != $1.item.id {
                return $0.item.id.uuidString < $1.item.id.uuidString
            }
            return $0.offset < $1.offset
        }.map(\.id)
        XCTAssertEqual(candidates.map(\.id), sortedIDs)
    }


    func testReminderIdentifierChangesWhenOccurrenceTimeChanges() throws {
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let originalDate = now.addingTimeInterval(10_000)
        let item = FamilyItem(
            id: UUID(), familyID: UUID(), title: "Möte",
            details: nil, startsAt: originalDate, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [3_600]
        )
        let original = try XCTUnwrap(
            LocalReminderScheduler.makeCandidates(for: [item], now: now).first
        )

        var editedItem = item
        editedItem.startsAt = originalDate.addingTimeInterval(86_400)
        let edited = try XCTUnwrap(
            LocalReminderScheduler.makeCandidates(for: [editedItem], now: now).first
        )

        XCTAssertNotEqual(original.id, edited.id,
                          "A moved occurrence must get a new notification identifier.")
        XCTAssertTrue(original.id.hasPrefix(item.id.uuidString))
        XCTAssertTrue(edited.id.hasPrefix(item.id.uuidString))
    }

    func testReminderIdentifierStaysStableWhenOnlyTitleChanges() throws {
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let item = FamilyItem(
            id: UUID(), familyID: UUID(), title: "Möte",
            details: nil, startsAt: now.addingTimeInterval(10_000),
            endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [3_600]
        )
        let original = try XCTUnwrap(
            LocalReminderScheduler.makeCandidates(for: [item], now: now).first
        )
        var renamedItem = item
        renamedItem.title = "Planeringsmöte"
        let renamed = try XCTUnwrap(
            LocalReminderScheduler.makeCandidates(for: [renamedItem], now: now).first
        )

        XCTAssertEqual(original.id, renamed.id,
                       "A content-only edit should update the existing notification.")
    }

    func testObsoleteCleanupRemovesOnlyManagedIdentifiersNotInDesiredSet() {
        let existing = [
            "familjen-item-old-occurrence",
            "familjen-health-old-reminder",
            "third-party-notification",
            "familjen-item-current-occurrence"
        ]
        let desired: Set<String> = ["familjen-item-current-occurrence"]

        XCTAssertEqual(
            LocalReminderScheduler.obsoleteManagedIdentifiers(
                existingIdentifiers: existing, desiredIdentifiers: desired
            ),
            ["familjen-health-old-reminder", "familjen-item-old-occurrence"]
        )
    }

    func testCalendarOnlyReschedulePreservesHealthReminderIdentifiers() {
        let existing = [
            "familjen-item-old-calendar",
            "familjen-health-existing"
        ]
        XCTAssertEqual(
            LocalReminderScheduler.obsoleteManagedIdentifiers(
                existingIdentifiers: existing,
                desiredIdentifiers: [],
                includeHealthReminders: false
            ),
            ["familjen-item-old-calendar"]
        )
    }

    func testFullRescheduleCanStillRemoveObsoleteHealthReminders() {
        let existing = ["familjen-health-old"]
        XCTAssertEqual(
            LocalReminderScheduler.obsoleteManagedIdentifiers(
                existingIdentifiers: existing,
                desiredIdentifiers: []
            ),
            ["familjen-health-old"]
        )
    }

    func testObsoleteRemindersAreRetainedIfAnyDesiredAddFails() {
        XCTAssertFalse(LocalReminderScheduler.shouldRemoveObsoleteReminders(afterSuccessfulAdds: false))
        XCTAssertTrue(LocalReminderScheduler.shouldRemoveObsoleteReminders(afterSuccessfulAdds: true))
    }

}
