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


    func testHealthReminderCandidatesExcludePastAndSortByFireDate() throws {
        let familyID = UUID()
        let memberID = UUID()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let later = HealthReminder(
            familyID: familyID, memberID: memberID, targetType: .custom,
            title: "Senare påminnelse", firesAt: now.addingTimeInterval(7_200)
        )
        let earlier = HealthReminder(
            familyID: familyID, memberID: memberID, targetType: .custom,
            title: "Tidigare påminnelse", firesAt: now.addingTimeInterval(3_600)
        )
        let expired = HealthReminder(
            familyID: familyID, memberID: memberID, targetType: .custom,
            title: "Utgången påminnelse", firesAt: now.addingTimeInterval(-3_600)
        )

        let candidates = LocalReminderScheduler.makeHealthCandidates(
            for: [later, expired, earlier], now: now
        )

        XCTAssertEqual(candidates.map { $0.reminder.id }, [earlier.id, later.id])
    }


    func testObsoleteIdentifiersOnlyIncludeManagedReminderNamespaces() {
        let existing = [
            "familjen-item-old",
            "familjen-health-old",
            "other-app-reminder",
            "familjen-item-current"
        ]
        let desired: Set<String> = ["familjen-item-current"]

        // Calendar-only refreshes must leave health reminder requests untouched.
        XCTAssertEqual(
            LocalReminderScheduler.obsoleteManagedIdentifiers(
                existingIdentifiers: existing,
                desiredIdentifiers: desired
            ),
            ["familjen-item-old"]
        )

        // A refresh that explicitly supplies health data manages both namespaces.
        XCTAssertEqual(
            LocalReminderScheduler.obsoleteManagedIdentifiers(
                existingIdentifiers: existing,
                desiredIdentifiers: desired,
                includeHealth: true
            ),
            ["familjen-health-old", "familjen-item-old"]
        )
    }

    func testFailedReminderAddsPreventObsoleteCleanup() {
        XCTAssertFalse(
            LocalReminderScheduler.shouldRemoveObsoleteReminders(afterSuccessfulAdds: false)
        )
    }

    func testSuccessfulReminderAddsAllowObsoleteCleanup() {
        XCTAssertTrue(
            LocalReminderScheduler.shouldRemoveObsoleteReminders(afterSuccessfulAdds: true)
        )
    }

    func testHealthReminderCandidateUsesStableReminderIdentifier() throws {
        let reminder = HealthReminder(
            familyID: UUID(), memberID: UUID(), targetType: .custom,
            title: "Egen påminnelse", firesAt: Date(timeIntervalSince1970: 1_900_000_000)
        )

        let candidate = try XCTUnwrap(
            LocalReminderScheduler.makeHealthCandidates(
                for: [reminder], now: Date(timeIntervalSince1970: 1_800_000_000)
            ).first
        )

        XCTAssertEqual(candidate.id, reminder.id.uuidString)
    }


    func testDisabledHealthReminderIsNotScheduled() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var disabled = HealthReminder(
            familyID: UUID(), memberID: UUID(), targetType: .custom,
            title: "Avstängd påminnelse", firesAt: now.addingTimeInterval(3_600)
        )
        disabled.isEnabled = false

        XCTAssertTrue(
            LocalReminderScheduler.makeHealthCandidates(for: [disabled], now: now).isEmpty
        )
    }

    func testHealthReminderCandidatesUseStableOrderForEqualFireDates() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fireDate = now.addingTimeInterval(3_600)
        let first = HealthReminder(
            familyID: UUID(), memberID: UUID(), targetType: .custom,
            title: "Första", firesAt: fireDate
        )
        let second = HealthReminder(
            familyID: UUID(), memberID: UUID(), targetType: .custom,
            title: "Andra", firesAt: fireDate
        )
        let expected = [first, second].sorted {
            $0.id.uuidString < $1.id.uuidString
        }

        let candidates = LocalReminderScheduler.makeHealthCandidates(
            for: [second, first], now: now
        )

        XCTAssertEqual(candidates.map(\.id), expected.map { $0.id.uuidString })
    }

    func testSharedNotificationLimitSelectsEarliestCalendarAndHealthRemindersTogether() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let familyID = UUID()
        func calendarCandidate(at seconds: TimeInterval) -> ReminderCandidate {
            let date = now.addingTimeInterval(seconds)
            let item = FamilyItem(
                id: UUID(), familyID: familyID, title: "Kalender",
                details: nil, startsAt: date, endsAt: nil, kind: .event,
                memberID: nil, isRecurringYearly: false, reminderOffsets: [0]
            )
            return ReminderCandidate(item: item, offset: 0, fireDate: date)
        }
        let calendarLater = calendarCandidate(at: 3_600)
        let calendarLatest = calendarCandidate(at: 7_200)
        let healthFirst = HealthReminder(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            familyID: familyID, memberID: UUID(), targetType: .custom,
            title: "Hälsa först", firesAt: now.addingTimeInterval(900)
        )
        let healthSecond = HealthReminder(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            familyID: familyID, memberID: UUID(), targetType: .custom,
            title: "Hälsa sedan", firesAt: now.addingTimeInterval(5_400)
        )

        let selected = LocalReminderScheduler.selectedReminderIdentifiers(
            calendar: [calendarLatest, calendarLater],
            health: [
                HealthReminderCandidate(reminder: healthSecond),
                HealthReminderCandidate(reminder: healthFirst)
            ],
            limit: 2
        )

        XCTAssertEqual(selected, [
            "familjen-health-\(healthFirst.id.uuidString)",
            "familjen-item-\(calendarLater.id)"
        ])
    }

    func testSharedNotificationLimitReturnsNoIdentifiersForZeroOrNegativeLimit() {
        XCTAssertTrue(LocalReminderScheduler.selectedReminderIdentifiers(
            calendar: [], health: [], limit: 0
        ).isEmpty)
        XCTAssertTrue(LocalReminderScheduler.selectedReminderIdentifiers(
            calendar: [], health: [], limit: -1
        ).isEmpty)
    }

}
