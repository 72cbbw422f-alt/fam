import XCTest
@testable import Familjen

@MainActor
final class CalendarRecurrenceProjectionTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .current
        return value
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 15) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute
        ))!
    }

    private func recurringItem(
        frequency: FamilyRecurrenceFrequency,
        anchor: Date
    ) -> FamilyItem {
        FamilyItem(
            id: UUID(), familyID: UUID(), title: "Återkommande aktivitet",
            details: nil, startsAt: anchor, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: frequency == .yearly,
            reminderOffsets: [], recurrenceFrequency: frequency
        )
    }

    func testNewRecurringSeriesCapturesCreationTimeZone() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenSeriesTimeZone-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        store.createFamily(name: "Familjen", ownerName: "Test")
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: date(2026, 11, 23),
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [],
            recurrenceFrequency: .weekly
        )

        XCTAssertEqual(store.items.first?.recurrenceTimeZoneIdentifier, TimeZone.current.identifier)
    }

    func testWeeklyProjectionKeepsWeekdayAndLocalTime() throws {
        let anchor = date(2026, 11, 23)
        let item = recurringItem(frequency: .weekly, anchor: anchor)
        let projected = DashboardViewModel.project(
            [item], from: date(2026, 11, 25, 8, 0)
        )

        let occurrence = try XCTUnwrap(projected.first)
        XCTAssertEqual(occurrence.id, item.id)
        XCTAssertTrue(calendar.isDate(occurrence.startsAt, inSameDayAs: date(2026, 11, 30)))
        XCTAssertEqual(calendar.component(.hour, from: occurrence.startsAt), 9)
        XCTAssertEqual(calendar.component(.minute, from: occurrence.startsAt), 15)
    }

    func testMonthlyProjectionClampsDayToLastDayOfShortMonth() throws {
        let item = recurringItem(frequency: .monthly, anchor: date(2026, 1, 31))
        let projected = DashboardViewModel.project(
            [item], from: date(2026, 2, 1, 8, 0)
        )

        let occurrence = try XCTUnwrap(projected.first)
        XCTAssertTrue(calendar.isDate(occurrence.startsAt, inSameDayAs: date(2026, 2, 28)))
        XCTAssertEqual(calendar.component(.hour, from: occurrence.startsAt), 9)
        XCTAssertEqual(calendar.component(.minute, from: occurrence.startsAt), 15)
    }

    func testMonthlyProjectionReturnsToAnchorDayAfterShortMonth() throws {
        let item = recurringItem(frequency: .monthly, anchor: date(2026, 1, 31))
        let projected = DashboardViewModel.project(
            [item], from: date(2026, 2, 28, 10, 0)
        )

        let occurrence = try XCTUnwrap(projected.first)
        XCTAssertTrue(calendar.isDate(occurrence.startsAt, inSameDayAs: date(2026, 3, 31)))
        XCTAssertEqual(calendar.component(.hour, from: occurrence.startsAt), 9)
        XCTAssertEqual(calendar.component(.minute, from: occurrence.startsAt), 15)
    }

    func testDashboardProjectionDoesNotShowOverrideForInvalidSeriesDate() throws {
        let item = recurringItem(frequency: .weekly, anchor: date(2026, 11, 2))
        var invalidItem = item
        invalidItem.title = "Ogiltig flytt"
        invalidItem.startsAt = date(2026, 11, 12, 12, 0)
        invalidItem.recurrenceFrequency = .none
        invalidItem.isRecurringYearly = false
        let invalidOverride = FamilyOccurrenceOverride(
            seriesID: item.id, occurrenceDate: date(2026, 11, 10), item: invalidItem
        )

        let projected = DashboardViewModel.project(
            [item], from: date(2026, 11, 1), overrides: [invalidOverride]
        )

        XCTAssertFalse(projected.contains { $0.title == "Ogiltig flytt" })
        XCTAssertTrue(projected.contains { calendar.isDate($0.startsAt, inSameDayAs: date(2026, 11, 2)) })
    }

    func testDashboardProjectionSkippedOccurrenceSuppressesMovedOverride() throws {
        let item = recurringItem(frequency: .weekly, anchor: date(2026, 11, 2))
        let originalDate = date(2026, 11, 9)
        var movedItem = item
        movedItem.title = "Flyttat men överhoppat"
        movedItem.startsAt = date(2026, 11, 12, 12, 0)
        movedItem.recurrenceFrequency = .none
        movedItem.isRecurringYearly = false
        let override = FamilyOccurrenceOverride(
            seriesID: item.id, occurrenceDate: originalDate, item: movedItem
        )
        let skipped = FamilyOccurrenceException(seriesID: item.id, occurrenceDate: originalDate)

        let projected = DashboardViewModel.project(
            [item], from: date(2026, 11, 1), skipping: [skipped], overrides: [override]
        )

        XCTAssertFalse(projected.contains { $0.title == "Flyttat men överhoppat" })
        XCTAssertFalse(projected.contains { calendar.isDate($0.startsAt, inSameDayAs: originalDate) })
        XCTAssertTrue(projected.contains { calendar.isDate($0.startsAt, inSameDayAs: date(2026, 11, 2)) })
    }

    func testSkippedWeeklyOccurrenceAdvancesToNextWeek() throws {
        let anchor = date(2026, 11, 23)
        let item = recurringItem(frequency: .weekly, anchor: anchor)
        let exception = FamilyOccurrenceException(
            seriesID: item.id, occurrenceDate: anchor
        )

        let projected = DashboardViewModel.project(
            [item], from: anchor, skipping: [exception]
        )

        let occurrence = try XCTUnwrap(projected.first)
        XCTAssertTrue(calendar.isDate(occurrence.startsAt, inSameDayAs: date(2026, 11, 30)))
    }
    func testYearlyLeapDayProjectionClampsInNonLeapYearsAndReturnsOnLeapYears() throws {
        let item = recurringItem(frequency: .yearly, anchor: date(2024, 2, 29))
        let nonLeap = DashboardViewModel.project(
            [item], from: date(2025, 1, 1, 8, 0)
        )
        let nonLeapOccurrence = try XCTUnwrap(nonLeap.first)
        XCTAssertTrue(calendar.isDate(nonLeapOccurrence.startsAt, inSameDayAs: date(2025, 2, 28)))
        XCTAssertEqual(calendar.component(.hour, from: nonLeapOccurrence.startsAt), 9)
        XCTAssertEqual(calendar.component(.minute, from: nonLeapOccurrence.startsAt), 15)

        let afterNonLeapOccurrence = DashboardViewModel.project(
            [item], from: date(2025, 3, 1, 8, 0)
        )
        let followingAnnualOccurrence = try XCTUnwrap(afterNonLeapOccurrence.first)
        XCTAssertTrue(calendar.isDate(followingAnnualOccurrence.startsAt, inSameDayAs: date(2026, 2, 28)))

        let afterSecondNonLeapOccurrence = DashboardViewModel.project(
            [item], from: date(2027, 3, 1, 8, 0)
        )
        let nextAnnualOccurrence = try XCTUnwrap(afterSecondNonLeapOccurrence.first)
        XCTAssertTrue(calendar.isDate(nextAnnualOccurrence.startsAt, inSameDayAs: date(2028, 2, 29)))
    }

    func testEditingSingleOccurrenceCreatesOverrideWithoutChangingSeries() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenRecurrenceViewModel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        store.createFamily(name: "Familjen", ownerName: "Test")
        let anchor = date(2026, 11, 2, 9, 15)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [3600],
            location: nil, recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let model = FamilyCalendarViewModel(store: store)
        await model.load()

        let originalOccurrence = date(2026, 11, 23, 9, 15)
        let movedDate = date(2026, 11, 24, 11, 45)
        let saved = await model.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalOccurrence,
            title: "Veckomöte – flyttat", details: "Ny tid", location: nil,
            startsAt: movedDate, kind: .event, memberIDs: [],
            isForEveryone: true, responsibleMemberID: nil, reminderOffsets: [1800]
        )

        XCTAssertTrue(saved)
        XCTAssertEqual(store.items.count, 1, "The original recurring series must remain stored")
        XCTAssertEqual(store.items.first?.startsAt, anchor, "Editing one occurrence must not move the series anchor")
        XCTAssertEqual(store.items.first?.recurrenceFrequency, .weekly)
        XCTAssertEqual(store.occurrenceOverrides.count, 1)

        let upcoming = DashboardViewModel.project(
            store.items, from: date(2026, 11, 17, 8, 0),
            skipping: store.skippedOccurrences, overrides: store.occurrenceOverrides
        )
        let movedOccurrence = try XCTUnwrap(upcoming.first)
        XCTAssertEqual(movedOccurrence.title, "Veckomöte – flyttat")
        XCTAssertEqual(movedOccurrence.startsAt, movedDate)
        XCTAssertEqual(movedOccurrence.reminderOffsets, [1800])

        let followingWeek = DashboardViewModel.project(
            store.items, from: date(2026, 11, 25, 8, 0),
            skipping: store.skippedOccurrences, overrides: store.occurrenceOverrides
        )
        let regularOccurrence = try XCTUnwrap(followingWeek.first)
        XCTAssertEqual(regularOccurrence.title, "Veckomöte")
        XCTAssertTrue(calendar.isDate(regularOccurrence.startsAt, inSameDayAs: date(2026, 11, 30)))
    }

    func testOccurrenceOverrideCanMoveBackToItsOriginalDate() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenRestoreOriginalOccurrence-\\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        store.createFamily(name: "Familjen", ownerName: "Test")
        let anchor = date(2026, 11, 2, 9, 15)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [3600],
            location: nil, recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let originalDate = date(2026, 11, 23, 9, 15)
        var movedItem = series
        movedItem.title = "Flyttat möte"
        movedItem.startsAt = date(2026, 11, 24, 11, 0)
        movedItem.recurrenceFrequency = .none
        movedItem.isRecurringYearly = false
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: movedItem
        )
        XCTAssertEqual(store.occurrenceOverrides.count, 1)

        movedItem.startsAt = originalDate
        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate, item: movedItem
        )

        XCTAssertEqual(store.occurrenceOverrides.count, 1)
        XCTAssertEqual(store.occurrenceOverrides.first?.item.startsAt, originalDate)
        XCTAssertNil(store.persistenceError)
    }

    func testOccurrenceOverrideRejectsDateAlreadyUsedByRegularSeriesOccurrence() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenRecurringDateCollision-\\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        store.createFamily(name: "Familjen", ownerName: "Test")
        let anchor = date(2026, 11, 2, 9, 15)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [3600],
            location: nil, recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let movedItem = FamilyItem(
            id: series.id, familyID: series.familyID, title: "Flyttat möte",
            details: nil, startsAt: date(2026, 11, 30, 11, 0), endsAt: nil,
            kind: .event, memberID: nil, isRecurringYearly: false,
            reminderOffsets: [1800], recurrenceFrequency: .none
        )

        store.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: date(2026, 11, 23, 9, 15),
            item: movedItem
        )

        XCTAssertTrue(store.occurrenceOverrides.isEmpty)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(store.items.first?.startsAt, anchor)
    }

    func testSavingOccurrenceOverrideKeepsCurrentlyDisplayedCalendarWindow() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenCalendarWindow-(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        store.createFamily(name: "Familjen", ownerName: "Test")
        let anchor = date(2026, 11, 2, 9, 15)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [3600],
            location: nil, recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let model = FamilyCalendarViewModel(store: store)
        let monthStart = date(2026, 11, 1, 0, 0)
        let monthEnd = date(2026, 11, 30, 23, 59)
        await model.load(from: monthStart, through: monthEnd)

        let originalDate = date(2026, 11, 23, 9, 15)
        let movedDate = date(2026, 11, 24, 11, 45)
        let saved = await model.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate,
            title: "Veckomöte – flyttat", details: "Ny tid", location: "Hudiksvall",
            startsAt: movedDate, kind: .event, memberIDs: [],
            isForEveryone: true, responsibleMemberID: nil, reminderOffsets: [1800]
        )

        XCTAssertTrue(saved)
        XCTAssertTrue(model.items.contains {
            $0.title == "Veckomöte – flyttat" && $0.startsAt == movedDate
        })
        XCTAssertEqual(model.items.filter { $0.id == series.id }.count, 5)
    }

    func testSkippingMovedOccurrenceRemovesOverrideAndKeepsSeries() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenSkipMovedOccurrence-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        store.createFamily(name: "Familjen", ownerName: "Test")
        let anchor = date(2026, 11, 2, 9, 15)
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: anchor,
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [3600],
            location: nil, recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        let model = FamilyCalendarViewModel(store: store)
        await model.load()

        let originalDate = date(2026, 11, 23, 9, 15)
        let movedDate = date(2026, 11, 24, 11, 45)
        let saved = await model.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalDate,
            title: "Veckomöte – flyttat", details: nil, location: nil,
            startsAt: movedDate, kind: .event, memberIDs: [],
            isForEveryone: true, responsibleMemberID: nil, reminderOffsets: [1800]
        )
        XCTAssertTrue(saved)

        let movedOccurrence = try XCTUnwrap(DashboardViewModel.projectOccurrences(
            store.items, from: date(2026, 11, 24, 0, 0),
            through: date(2026, 11, 24, 23, 59),
            skipping: store.skippedOccurrences, overrides: store.occurrenceOverrides
        ).first)
        store.skipOccurrence(of: movedOccurrence)

        XCTAssertTrue(store.occurrenceOverrides.isEmpty)
        XCTAssertEqual(store.skippedOccurrences.count, 1)
        XCTAssertEqual(store.skippedOccurrences.first?.seriesID, series.id)
        XCTAssertEqual(store.skippedOccurrences.first?.occurrenceDate, originalDate)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.recurrenceFrequency, .weekly)

        let nextReminder = try XCTUnwrap(LocalReminderScheduler.makeCandidates(
            for: store.items, now: date(2026, 11, 24, 0, 0),
            skipping: store.skippedOccurrences, overrides: store.occurrenceOverrides
        ).first)
        XCTAssertEqual(nextReminder.item.title, "Veckomöte")
        XCTAssertTrue(calendar.isDate(nextReminder.item.startsAt, inSameDayAs: date(2026, 11, 30)))
        XCTAssertEqual(nextReminder.offset, 3600)
    }

    func testMovedMonthlyOccurrenceIsNotReintroducedAfterItsNewDatePasses() throws {
        let item = recurringItem(frequency: .monthly, anchor: date(2027, 1, 31))
        let originalOccurrence = date(2027, 2, 28)
        let movedDate = date(2027, 2, 26, 10, 30)
        var movedItem = item
        movedItem.title = "Månadsrutin – flyttad"
        movedItem.startsAt = movedDate
        let override = FamilyOccurrenceOverride(
            seriesID: item.id, occurrenceDate: originalOccurrence, item: movedItem
        )

        let beforeMovedDate = DashboardViewModel.project(
            [item], from: date(2027, 2, 1, 8, 0), overrides: [override]
        )
        let moved = try XCTUnwrap(beforeMovedDate.first)
        XCTAssertEqual(moved.title, "Månadsrutin – flyttad")
        XCTAssertEqual(moved.startsAt, movedDate)

        let afterMovedDate = DashboardViewModel.project(
            [item], from: date(2027, 2, 27, 8, 0), overrides: [override]
        )
        let nextRegular = try XCTUnwrap(afterMovedDate.first)
        XCTAssertEqual(nextRegular.title, "Återkommande aktivitet")
        XCTAssertTrue(calendar.isDate(nextRegular.startsAt, inSameDayAs: date(2027, 3, 31)))
    }


    func testWeeklyProjectionPreservesLocalTimeAcrossSpringDSTTransition() throws {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(stockholm.date(from: DateComponents(
                year: year, month: month, day: day, hour: hour, minute: minute
            )))
        }

        // Sweden moves from CET to CEST on 28 March 2027.
        let anchor = try localDate(2027, 3, 22, 9, 15)
        let reference = try localDate(2027, 3, 23, 8, 0)
        let item = recurringItem(frequency: .weekly, anchor: anchor)
        let projected = try XCTUnwrap(DashboardViewModel.project([item], from: reference, timeZone: stockholm.timeZone).first)
        let parts = stockholm.dateComponents([.year, .month, .day, .hour, .minute], from: projected.startsAt)

        XCTAssertEqual(parts.year, 2027)
        XCTAssertEqual(parts.month, 3)
        XCTAssertEqual(parts.day, 29)
        XCTAssertEqual(parts.hour, 9)
        XCTAssertEqual(parts.minute, 15)
        XCTAssertEqual(stockholm.timeZone.secondsFromGMT(for: anchor), 3600)
        XCTAssertEqual(stockholm.timeZone.secondsFromGMT(for: projected.startsAt), 7200)
    }

    func testWeeklyProjectionPreservesLocalTimeAcrossAutumnDSTTransition() throws {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(stockholm.date(from: DateComponents(
                year: year, month: month, day: day, hour: hour, minute: minute
            )))
        }

        // Sweden moves from CEST to CET on 31 October 2027.
        let anchor = try localDate(2027, 10, 25, 9, 15)
        let reference = try localDate(2027, 10, 26, 8, 0)
        let item = recurringItem(frequency: .weekly, anchor: anchor)
        let projected = try XCTUnwrap(DashboardViewModel.project([item], from: reference, timeZone: stockholm.timeZone).first)
        let parts = stockholm.dateComponents([.year, .month, .day, .hour, .minute], from: projected.startsAt)

        XCTAssertEqual(parts.year, 2027)
        XCTAssertEqual(parts.month, 11)
        XCTAssertEqual(parts.day, 1)
        XCTAssertEqual(parts.hour, 9)
        XCTAssertEqual(parts.minute, 15)
        XCTAssertEqual(stockholm.timeZone.secondsFromGMT(for: anchor), 7200)
        XCTAssertEqual(stockholm.timeZone.secondsFromGMT(for: projected.startsAt), 3600)
    }


    func testBirthdayAgeUsesProjectedOccurrenceYearForLeapDayBirthdays() throws {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        func localDate(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
            try XCTUnwrap(stockholm.date(from: DateComponents(year: year, month: month, day: day)))
        }

        let birthDate = try localDate(2008, 2, 29)
        let nonLeapOccurrence = try localDate(2025, 2, 28)
        let leapOccurrence = try localDate(2028, 2, 29)

        XCTAssertEqual(BirthdayDateLogic.age(
            for: birthDate, at: nonLeapOccurrence, calendar: stockholm
        ), 17)
        XCTAssertEqual(BirthdayDateLogic.age(
            for: birthDate, at: leapOccurrence, calendar: stockholm
        ), 20)
        XCTAssertNil(BirthdayDateLogic.age(
            for: birthDate, at: try localDate(2008, 2, 29), calendar: stockholm
        ))
    }

    func testMonthlyProjectionWorksMoreThanTwentyYearsAfterAnchor() throws {
        let item = recurringItem(frequency: .monthly, anchor: date(2026, 1, 31))
        let projected = DashboardViewModel.project(
            [item], from: date(2050, 4, 1, 8, 0)
        )
        let occurrence = try XCTUnwrap(projected.first)
        XCTAssertTrue(calendar.isDate(occurrence.startsAt, inSameDayAs: date(2050, 4, 30)))
        XCTAssertEqual(calendar.component(.hour, from: occurrence.startsAt), 9)
        XCTAssertEqual(calendar.component(.minute, from: occurrence.startsAt), 15)
    }

    func testYearlyProjectionWorksMoreThanTwentyYearsAfterAnchor() throws {
        let item = recurringItem(frequency: .yearly, anchor: date(2024, 6, 15))
        let projected = DashboardViewModel.project(
            [item], from: date(2050, 1, 1, 8, 0)
        )
        let occurrence = try XCTUnwrap(projected.first)
        XCTAssertTrue(calendar.isDate(occurrence.startsAt, inSameDayAs: date(2050, 6, 15)))
    }

    func testWeeklyProjectionCanAdvancePastMoreThanFourHundredSkippedOccurrences() throws {
        let anchor = date(2020, 1, 6)
        let item = recurringItem(frequency: .weekly, anchor: anchor)
        let exceptions = (0..<405).map { offset in
            FamilyOccurrenceException(
                seriesID: item.id,
                occurrenceDate: calendar.date(byAdding: .day, value: offset * 7, to: anchor)!
            )
        }
        let projected = DashboardViewModel.project(
            [item], from: anchor, skipping: exceptions
        )
        let occurrence = try XCTUnwrap(projected.first)
        let expected = calendar.date(byAdding: .day, value: 406 * 7, to: anchor)!
        XCTAssertEqual(occurrence.startsAt, expected)
    }

    func testProjectedOccurrencesHaveUniqueCalendarRowIdentityWithinSameSeries() throws {
        let item = recurringItem(frequency: .weekly, anchor: date(2026, 11, 2))
        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2026, 11, 1, 0, 0), through: date(2026, 11, 30, 23, 59)
        )

        XCTAssertGreaterThan(projected.count, 1)
        XCTAssertTrue(projected.allSatisfy { $0.id == item.id })
        let identities = projected.map(\.calendarOccurrenceIdentity)
        XCTAssertEqual(Set(identities).count, projected.count)
    }

    func testCalendarProjectionKeepsLaterOccurrencesAfterEarlierMovedOverride() throws {
        let item = recurringItem(frequency: .weekly, anchor: date(2026, 11, 2))
        let originalDate = date(2026, 11, 23, 9, 15)
        var movedItem = item
        movedItem.title = "Flyttat möte"
        movedItem.startsAt = date(2026, 11, 20, 11, 0)
        movedItem.recurrenceFrequency = .none
        movedItem.isRecurringYearly = false
        let override = FamilyOccurrenceOverride(
            seriesID: item.id, occurrenceDate: originalDate, item: movedItem
        )

        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2026, 11, 1, 0, 0),
            through: date(2026, 11, 30, 23, 59), overrides: [override]
        )

        XCTAssertEqual(projected.count, 5)
        XCTAssertEqual(projected.filter { $0.title == "Flyttat möte" }.count, 1)
        XCTAssertTrue(projected.contains {
            calendar.isDate($0.startsAt, inSameDayAs: date(2026, 11, 30))
                && $0.title == item.title
        })
        XCTAssertFalse(projected.contains {
            calendar.isDate($0.startsAt, inSameDayAs: originalDate)
        })
    }

    func testCalendarProjectionKeepsOverrideMovedBeforeItsOriginalDate() throws {
        let item = recurringItem(frequency: .weekly, anchor: date(2026, 11, 2))
        let originalDate = date(2026, 11, 23, 9, 15)
        let movedDate = date(2026, 11, 20, 11, 0)
        var movedItem = item
        movedItem.title = "Flyttat möte"
        movedItem.startsAt = movedDate
        movedItem.recurrenceFrequency = .none
        movedItem.isRecurringYearly = false
        let override = FamilyOccurrenceOverride(
            seriesID: item.id, occurrenceDate: originalDate, item: movedItem
        )

        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2026, 11, 1, 0, 0),
            through: date(2026, 11, 30, 23, 59), overrides: [override]
        )

        XCTAssertTrue(projected.contains {
            $0.title == "Flyttat möte" && $0.startsAt == movedDate
        })
        XCTAssertFalse(projected.contains {
            calendar.isDate($0.startsAt, inSameDayAs: originalDate)
        })
        XCTAssertTrue(projected.contains {
            $0.title == item.title
                && calendar.isDate($0.startsAt, inSameDayAs: date(2026, 11, 30))
        })
    }

    func testMonthlyProjectionDoesNotAdvancePastRequestedWindow() throws {
        let item = recurringItem(frequency: .monthly, anchor: date(2027, 1, 31))
        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2027, 1, 1, 0, 0),
            through: date(2027, 1, 15, 23, 59)
        )
        XCTAssertTrue(projected.isEmpty)
    }

    func testYearlyProjectionDoesNotAdvancePastRequestedWindow() throws {
        let item = recurringItem(frequency: .yearly, anchor: date(2024, 2, 29))
        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2027, 1, 1, 0, 0),
            through: date(2027, 1, 31, 23, 59)
        )
        XCTAssertTrue(projected.isEmpty)
    }

    func testCalendarProjectionReturnsEveryWeeklyOccurrenceInDisplayedMonth() throws {
        let item = recurringItem(frequency: .weekly, anchor: date(2026, 11, 2))
        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2026, 11, 1, 0, 0),
            through: date(2026, 11, 30, 23, 59)
        )
        XCTAssertEqual(projected.count, 5)
        for day in [2, 9, 16, 23, 30] {
            XCTAssertTrue(projected.contains { calendar.isDate($0.startsAt, inSameDayAs: date(2026, 11, day)) })
        }
    }

    func testCalendarProjectionIncludesMovedOverrideAndSuppressesOriginalDate() throws {
        let item = recurringItem(frequency: .weekly, anchor: date(2026, 11, 2))
        let originalDate = date(2026, 11, 9)
        let movedDate = date(2026, 11, 12, 12, 0)
        var movedItem = item
        movedItem.title = "Flyttat möte"
        movedItem.startsAt = movedDate
        movedItem.recurrenceFrequency = .none
        movedItem.isRecurringYearly = false
        let override = FamilyOccurrenceOverride(
            seriesID: item.id, occurrenceDate: originalDate, item: movedItem
        )

        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2026, 11, 1, 0, 0),
            through: date(2026, 11, 30, 23, 59), overrides: [override]
        )
        XCTAssertEqual(projected.filter { $0.title == "Flyttat möte" }.count, 1)
        XCTAssertFalse(projected.contains { calendar.isDate($0.startsAt, inSameDayAs: originalDate) })
        XCTAssertTrue(projected.contains { calendar.isDate($0.startsAt, inSameDayAs: date(2026, 11, 16)) })
    }

    func testCalendarProjectionAppliesSkippedOccurrenceWithinDisplayedMonth() throws {
        let anchor = date(2026, 11, 2)
        let item = recurringItem(frequency: .weekly, anchor: anchor)
        let skipped = FamilyOccurrenceException(
            seriesID: item.id, occurrenceDate: date(2026, 11, 9)
        )
        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2026, 11, 1, 0, 0),
            through: date(2026, 11, 30, 23, 59), skipping: [skipped]
        )
        XCTAssertEqual(projected.count, 4)
        XCTAssertFalse(projected.contains { calendar.isDate($0.startsAt, inSameDayAs: date(2026, 11, 9)) })
    }


    func testCalendarProjectionClampsMonthlyOccurrenceAndReturnsToAnchorDay() throws {
        let item = recurringItem(frequency: .monthly, anchor: date(2027, 1, 31))
        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2027, 2, 1, 0, 0),
            through: date(2027, 3, 31, 23, 59)
        )

        XCTAssertEqual(projected.count, 2)
        XCTAssertTrue(calendar.isDate(projected[0].startsAt, inSameDayAs: date(2027, 2, 28)))
        XCTAssertTrue(calendar.isDate(projected[1].startsAt, inSameDayAs: date(2027, 3, 31)))
        XCTAssertEqual(calendar.component(.hour, from: projected[0].startsAt), 9)
        XCTAssertEqual(calendar.component(.minute, from: projected[0].startsAt), 15)
    }


    func testYearlyLeapDayProjectionUsesStoredRecurrenceTimeZone() throws {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(stockholm.date(from: DateComponents(
                year: year, month: month, day: day, hour: hour, minute: minute
            )))
        }

        var item = recurringItem(frequency: .yearly, anchor: try localDate(2024, 2, 29, 9, 15))
        item.recurrenceTimeZoneIdentifier = "Europe/Stockholm"

        let nextFromJanuary = DashboardViewModel.project(
            [item], from: try localDate(2025, 1, 1, 8, 0),
            timeZone: TimeZone(secondsFromGMT: 0)!
        )
        let nonLeapOccurrence = try XCTUnwrap(nextFromJanuary.first)
        let nonLeapParts = stockholm.dateComponents(
            [.year, .month, .day, .hour, .minute], from: nonLeapOccurrence.startsAt
        )
        XCTAssertEqual(nonLeapParts.year, 2025)
        XCTAssertEqual(nonLeapParts.month, 2)
        XCTAssertEqual(nonLeapParts.day, 28)
        XCTAssertEqual(nonLeapParts.hour, 9)
        XCTAssertEqual(nonLeapParts.minute, 15)

        let nextFromMarch = DashboardViewModel.project(
            [item], from: try localDate(2025, 3, 1, 8, 0),
            timeZone: TimeZone(secondsFromGMT: 0)!
        )
        let followingOccurrence = try XCTUnwrap(nextFromMarch.first)
        let followingParts = stockholm.dateComponents(
            [.year, .month, .day, .hour, .minute], from: followingOccurrence.startsAt
        )
        XCTAssertEqual(followingParts.year, 2026)
        XCTAssertEqual(followingParts.month, 2)
        XCTAssertEqual(followingParts.day, 28)
        XCTAssertEqual(followingParts.hour, 9)
        XCTAssertEqual(followingParts.minute, 15)

        let nextLeapYear = DashboardViewModel.project(
            [item], from: try localDate(2027, 3, 1, 8, 0),
            timeZone: TimeZone(secondsFromGMT: 0)!
        )
        let leapOccurrence = try XCTUnwrap(nextLeapYear.first)
        let leapParts = stockholm.dateComponents(
            [.year, .month, .day, .hour, .minute], from: leapOccurrence.startsAt
        )
        XCTAssertEqual(leapParts.year, 2028)
        XCTAssertEqual(leapParts.month, 2)
        XCTAssertEqual(leapParts.day, 29)
        XCTAssertEqual(leapParts.hour, 9)
        XCTAssertEqual(leapParts.minute, 15)
    }

    func testCalendarProjectionKeepsYearlyLeapDayClamping() throws {
        let item = recurringItem(frequency: .yearly, anchor: date(2024, 2, 29))
        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2025, 1, 1, 0, 0),
            through: date(2028, 3, 1, 23, 59)
        )

        XCTAssertEqual(projected.count, 4)
        for expected in [
            date(2025, 2, 28), date(2026, 2, 28),
            date(2027, 2, 28), date(2028, 2, 29)
        ] {
            XCTAssertTrue(projected.contains {
                calendar.isDate($0.startsAt, inSameDayAs: expected)
            })
        }
    }

    func testCalendarWeeklyProjectionPreservesLocalTimeAcrossSpringDST() throws {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(stockholm.date(from: DateComponents(
                year: year, month: month, day: day, hour: hour, minute: minute
            )))
        }

        let item = recurringItem(frequency: .weekly, anchor: try localDate(2027, 3, 22, 9, 15))
        let projected = DashboardViewModel.projectOccurrences(
            [item], from: try localDate(2027, 3, 23, 8, 0),
            through: try localDate(2027, 4, 5, 23, 59),
            timeZone: stockholm.timeZone
        )

        XCTAssertEqual(projected.count, 2)
        let first = stockholm.dateComponents([.year, .month, .day, .hour, .minute], from: projected[0].startsAt)
        let second = stockholm.dateComponents([.year, .month, .day, .hour, .minute], from: projected[1].startsAt)
        XCTAssertEqual(first.day, 29)
        XCTAssertEqual(second.day, 5)
        XCTAssertEqual(first.hour, 9)
        XCTAssertEqual(second.hour, 9)
        XCTAssertEqual(first.minute, 15)
        XCTAssertEqual(second.minute, 15)
        XCTAssertEqual(stockholm.timeZone.secondsFromGMT(for: projected[0].startsAt), 7200)
    }


    func testCalendarProjectionDoesNotShowOverrideForInvalidSeriesDate() throws {
        let item = recurringItem(frequency: .weekly, anchor: date(2026, 11, 2))
        var invalidOverrideItem = item
        invalidOverrideItem.title = "Ogiltig flytt"
        invalidOverrideItem.startsAt = date(2026, 11, 12, 12, 0)
        invalidOverrideItem.recurrenceFrequency = .none
        invalidOverrideItem.isRecurringYearly = false
        let invalidOverride = FamilyOccurrenceOverride(
            seriesID: item.id, occurrenceDate: date(2026, 11, 10),
            item: invalidOverrideItem
        )

        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2026, 11, 1, 0, 0),
            through: date(2026, 11, 30, 23, 59), overrides: [invalidOverride]
        )

        XCTAssertFalse(projected.contains { $0.title == "Ogiltig flytt" })
        XCTAssertEqual(projected.count, 5)
    }

    func testCalendarProjectionSkippedOccurrenceSuppressesItsMovedOverride() throws {
        let item = recurringItem(frequency: .weekly, anchor: date(2026, 11, 2))
        let originalDate = date(2026, 11, 9)
        var movedItem = item
        movedItem.title = "Flyttat men överhoppat"
        movedItem.startsAt = date(2026, 11, 12, 12, 0)
        movedItem.recurrenceFrequency = .none
        movedItem.isRecurringYearly = false
        let override = FamilyOccurrenceOverride(
            seriesID: item.id, occurrenceDate: originalDate, item: movedItem
        )
        let skipped = FamilyOccurrenceException(
            seriesID: item.id, occurrenceDate: originalDate
        )

        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2026, 11, 1, 0, 0),
            through: date(2026, 11, 30, 23, 59),
            skipping: [skipped], overrides: [override]
        )

        XCTAssertFalse(projected.contains { $0.title == "Flyttat men överhoppat" })
        XCTAssertFalse(projected.contains { calendar.isDate($0.startsAt, inSameDayAs: originalDate) })
        XCTAssertEqual(projected.count, 4)
    }


    func testCalendarProjectionValidatesOverrideByOriginalCalendarDayNotClockTime() throws {
        let item = recurringItem(frequency: .weekly, anchor: date(2026, 11, 2, 9, 15))
        let originalDateWithLaterTime = date(2026, 11, 9, 17, 0)
        var movedItem = item
        movedItem.title = "Flyttat möte"
        movedItem.startsAt = date(2026, 11, 12, 12, 0)
        movedItem.recurrenceFrequency = .none
        movedItem.isRecurringYearly = false
        let override = FamilyOccurrenceOverride(
            seriesID: item.id, occurrenceDate: originalDateWithLaterTime, item: movedItem
        )

        let projected = DashboardViewModel.projectOccurrences(
            [item], from: date(2026, 11, 1, 0, 0),
            through: date(2026, 11, 30, 23, 59), overrides: [override]
        )

        XCTAssertTrue(projected.contains { $0.title == "Flyttat möte" })
        XCTAssertFalse(projected.contains {
            calendar.isDate($0.startsAt, inSameDayAs: date(2026, 11, 9))
        })
    }

}
