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


    func testMovedOccurrenceProducesNewIdentifierAndObsoletesOldReminder() throws {
        let seriesID = UUID()
        let oldOccurrence = Date(timeIntervalSince1970: 1_800_000_000)
        let movedOccurrence = oldOccurrence.addingTimeInterval(86_400)
        let oldCandidate = ReminderCandidate(
            item: FamilyItem(id: seriesID, familyID: UUID(), title: "Möte",
                details: nil, startsAt: oldOccurrence, endsAt: nil, kind: .event,
                memberID: nil, isRecurringYearly: false, reminderOffsets: [3600]),
            offset: 3600,
            fireDate: oldOccurrence.addingTimeInterval(-3600)
        )
        let movedCandidate = ReminderCandidate(
            item: FamilyItem(id: seriesID, familyID: oldCandidate.item.familyID, title: "Möte",
                details: nil, startsAt: movedOccurrence, endsAt: nil, kind: .event,
                memberID: nil, isRecurringYearly: false, reminderOffsets: [3600]),
            offset: 3600,
            fireDate: movedOccurrence.addingTimeInterval(-3600)
        )
        let oldIdentifier = "familjen-item-" + oldCandidate.id
        let movedIdentifier = "familjen-item-" + movedCandidate.id

        XCTAssertNotEqual(oldIdentifier, movedIdentifier)
        XCTAssertEqual(
            LocalReminderScheduler.obsoleteManagedIdentifiers(
                existingIdentifiers: [oldIdentifier, "other-app-reminder"],
                desiredIdentifiers: [movedIdentifier]
            ),
            [oldIdentifier]
        )
    }

    func testChangedReminderOffsetsObsoleteOnlyRemovedOffset() throws {
        let itemID = UUID()
        let occurrence = Date(timeIntervalSince1970: 1_800_000_000)
        let oldOffsetIDs = [3600, 900].map { offset in
            "familjen-item-" + ReminderCandidate(
                item: FamilyItem(id: itemID, familyID: UUID(), title: "Besök",
                    details: nil, startsAt: occurrence, endsAt: nil, kind: .appointment,
                    memberID: nil, isRecurringYearly: false, reminderOffsets: [offset]),
                offset: offset,
                fireDate: occurrence.addingTimeInterval(TimeInterval(-offset))
            ).id
        }
        let retainedID = oldOffsetIDs[0]

        XCTAssertEqual(
            LocalReminderScheduler.obsoleteManagedIdentifiers(
                existingIdentifiers: oldOffsetIDs + ["familjen-health-unrelated"],
                desiredIdentifiers: [retainedID, "familjen-health-unrelated"]
            ),
            [oldOffsetIDs[1]]
        )
    }

    func testDuplicateAndNegativeReminderOffsetsDoNotCreateDuplicateCandidates() throws {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let startsAt = try XCTUnwrap(calendar.date(byAdding: .hour, value: 4, to: now))
        let item = FamilyItem(id: UUID(), familyID: UUID(), title: "Läkarbesök",
            details: nil, startsAt: startsAt, endsAt: nil, kind: .appointment,
            memberID: nil, isRecurringYearly: false,
            reminderOffsets: [3600, 3600, -60, 0])

        let candidates = LocalReminderScheduler.makeCandidates(for: [item], now: now)

        XCTAssertEqual(candidates.filter { $0.offset == 3600 }.count, 1)
        XCTAssertFalse(candidates.contains { $0.offset < 0 })
        XCTAssertTrue(candidates.contains { $0.offset == 0 })
    }


    func testDayBasedRemindersPreserveLocalTimeAcrossSpringDST() throws {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(stockholm.date(from: DateComponents(
                year: year, month: month, day: day, hour: hour, minute: minute
            )))
        }

        let occurrence = try localDate(2027, 3, 29, 9, 15)
        let weekBefore = LocalReminderScheduler.fireDate(
            for: occurrence, offset: 7 * 24 * 60 * 60, calendar: stockholm
        )
        let dayBefore = LocalReminderScheduler.fireDate(
            for: occurrence, offset: 24 * 60 * 60, calendar: stockholm
        )

        XCTAssertTrue(stockholm.isDate(weekBefore, inSameDayAs: try localDate(2027, 3, 22, 9, 15)))
        XCTAssertEqual(stockholm.component(.hour, from: weekBefore), 9)
        XCTAssertEqual(stockholm.component(.minute, from: weekBefore), 15)
        XCTAssertTrue(stockholm.isDate(dayBefore, inSameDayAs: try localDate(2027, 3, 28, 9, 15)))
        XCTAssertEqual(stockholm.component(.hour, from: dayBefore), 9)
        XCTAssertEqual(stockholm.component(.minute, from: dayBefore), 15)
    }

    func testDayBasedRemindersPreserveLocalTimeAcrossAutumnDST() throws {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(stockholm.date(from: DateComponents(
                year: year, month: month, day: day, hour: hour, minute: minute
            )))
        }

        let occurrence = try localDate(2027, 11, 1, 9, 15)
        let weekBefore = LocalReminderScheduler.fireDate(
            for: occurrence, offset: 7 * 24 * 60 * 60, calendar: stockholm
        )
        let dayBefore = LocalReminderScheduler.fireDate(
            for: occurrence, offset: 24 * 60 * 60, calendar: stockholm
        )

        XCTAssertTrue(stockholm.isDate(weekBefore, inSameDayAs: try localDate(2027, 10, 25, 9, 15)))
        XCTAssertEqual(stockholm.component(.hour, from: weekBefore), 9)
        XCTAssertEqual(stockholm.component(.minute, from: weekBefore), 15)
        XCTAssertTrue(stockholm.isDate(dayBefore, inSameDayAs: try localDate(2027, 10, 31, 9, 15)))
        XCTAssertEqual(stockholm.component(.hour, from: dayBefore), 9)
        XCTAssertEqual(stockholm.component(.minute, from: dayBefore), 15)
    }

    func testHourAndMinuteRemindersRemainElapsedTimeOffsets() throws {
        let occurrence = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(
            LocalReminderScheduler.fireDate(for: occurrence, offset: 3600),
            occurrence.addingTimeInterval(-3600)
        )
        XCTAssertEqual(
            LocalReminderScheduler.fireDate(for: occurrence, offset: 15 * 60),
            occurrence.addingTimeInterval(-15 * 60)
        )
    }

}
    func testMovedOccurrenceWithNoSelectedRemindersDoesNotInheritSeriesReminders() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 8)))
        let originalOccurrence = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 9)))
        let movedDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 11)))
        let series = FamilyItem(id: UUID(), familyID: UUID(), title: "Veckomöte", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [3600], recurrenceFrequency: .weekly)
        var movedItem = series
        movedItem.startsAt = movedDate
        movedItem.reminderOffsets = []
        let override = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalOccurrence, item: movedItem
        )

        let candidates = LocalReminderScheduler.makeCandidates(
            for: [series], now: now, overrides: [override]
        )

        XCTAssertTrue(candidates.isEmpty)
    }
}
