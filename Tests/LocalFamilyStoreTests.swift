import XCTest
@testable import Familjen

@MainActor
final class LocalFamilyStoreTests: XCTestCase {
    private func makeStore() throws -> (LocalFamilyStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json")), directory)
    }

    func testPersistenceFailureIsExposedInsteadOfSilentlyIgnored() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenPersistenceFailure-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let blockingFile = directory.appendingPathComponent("not-a-directory")
        try Data("keep this file".utf8).write(to: blockingFile)
        let snapshotURL = blockingFile.appendingPathComponent("snapshot.json")
        let store = LocalFamilyStore(fileURL: snapshotURL)

        XCTAssertNotNil(store.persistenceError)
        store.createFamily(name: "Familjen", ownerName: "Niklas")

        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: blockingFile, encoding: .utf8), "keep this file")
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshotURL.path))
    }

    func testFamilyMemberProfileIconIsBackwardCompatibleAndPersists() throws {
        let familyID = UUID()
        let memberID = UUID()
        let legacyJSON = """
        {
          "id": "\(memberID.uuidString)",
          "family_id": "\(familyID.uuidString)",
          "display_name": "Villemo",
          "role": "member"
        }
        """
        let legacy = try JSONDecoder().decode(FamilyMember.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacy.symbolName)
        XCTAssertEqual(legacy.resolvedSymbolName, "person.crop.circle")

        var updated = legacy
        updated.symbolName = "heart.fill"
        let encoded = try JSONEncoder().encode(updated)
        let decoded = try JSONDecoder().decode(FamilyMember.self, from: encoded)
        XCTAssertEqual(decoded.symbolName, "heart.fill")
        XCTAssertEqual(decoded.resolvedSymbolName, "heart.fill")
    }

    func testFamilyProfilesAndShoppingItemsSurviveReload() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Barnprofil")
        let child = try XCTUnwrap(store.members.first(where: { $0.role == .child }))
        store.updateMemberSymbol(id: child.id, symbolName: "heart.fill")
        store.addShoppingItem("Mjölk")
        guard let family = store.family else {
            return XCTFail("Family should be created")
        }

        XCTAssertEqual(family.name, "Familjen")
        XCTAssertEqual(store.members.count, 2)
        XCTAssertEqual(store.shoppingItems.map(\.title), ["Mjölk"])

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.family, family)
        XCTAssertEqual(reloaded.members, store.members)
        XCTAssertEqual(reloaded.members.first(where: { $0.id == child.id })?.symbolName, "heart.fill")
        XCTAssertEqual(reloaded.shoppingItems, store.shoppingItems)
    }


    func testFailedGiftAndChristmasGiftCreationRollsBackInMemoryState() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        store.saveItem(id: nil, title: "Födelsedag", details: nil,
                       startsAt: Date(timeIntervalSince1970: 1_800_000_000),
                       kind: .birthday, memberID: member.id, recurring: true, reminderOffsets: [])
        let birthday = try XCTUnwrap(store.items.first)
        let originalIdeas = store.giftIdeas
        let originalChristmasGifts = store.christmasGifts

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        store.addGiftIdea(memberID: member.id, birthdayItemID: birthday.id,
                          title: "Hörlurar", note: nil)
        store.addChristmasGift(recipient: "Cleo", title: "Bok",
                               note: nil, responsibleMemberID: member.id)

        XCTAssertEqual(store.giftIdeas, originalIdeas)
        XCTAssertEqual(store.christmasGifts, originalChristmasGifts)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

    func testFailedMessageCreationAndReadUpdateRollBack() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.sendMessage("Vi ses", conversationID: "family", kind: .family)
        let originalMessages = store.messages
        let originalJournal = store.syncJournal

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        store.sendMessage("Ny text", conversationID: "family", kind: .family)
        XCTAssertEqual(store.messages, originalMessages)
        XCTAssertEqual(store.syncJournal, originalJournal,
                       "A rejected message write must not leave a phantom sync mutation.")

        store.markConversationRead("family")
        XCTAssertEqual(store.messages, originalMessages)
        XCTAssertEqual(store.syncJournal, originalJournal,
                       "A rejected read-state write must not alter pending sync mutations.")
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

    func testFailedFamilyCreationRollsBackInMemoryState() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        store.createFamily(name: "Familjen", ownerName: "Niklas")

        XCTAssertNil(store.family)
        XCTAssertTrue(store.members.isEmpty)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

    func testFailedFamilyRenameRollsBackInMemoryName() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let originalFamily = try XCTUnwrap(store.family)
        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        store.renameFamily(name: "Nytt namn")

        XCTAssertEqual(store.family, originalFamily)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

    func testFailedMemberCreationRollsBackInMemoryProfile() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let originalMembers = store.members
        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        store.addChild(name: "Cleo")
        store.addMember(name: "Villemo", role: .member)

        XCTAssertEqual(store.members, originalMembers)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

    func testDeletingMemberPreservesCalendarItemsAndClearsAssignment() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let child = try XCTUnwrap(store.members.first(where: { $0.role == .child }))
        let date = Date(timeIntervalSince1970: 1_800_000_000)

        store.saveItem(id: nil, title: "Tandläkare", details: "Årlig kontroll", startsAt: date,
                       kind: .dentist, memberID: child.id, recurring: false, reminderOffsets: [3600])
        let originalItem = try XCTUnwrap(store.items.first)

        store.deleteMember(id: child.id)

        XCTAssertFalse(store.members.contains(where: { $0.id == child.id }))
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.id, originalItem.id)
        XCTAssertEqual(store.items.first?.title, "Tandläkare")
        XCTAssertNil(store.items.first?.memberID)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.items.count, 1)
        XCTAssertEqual(reloaded.items.first?.id, originalItem.id)
        XCTAssertNil(reloaded.items.first?.memberID)
    }

    func testDeletingMemberCleansGiftReferencesAndPreservesChristmasGift() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let child = try XCTUnwrap(store.members.first(where: { $0.role == .child }))
        let date = Date(timeIntervalSince1970: 1_800_000_000)

        store.saveItem(id: nil, title: "Cleo fyller år", details: nil, startsAt: date,
                       kind: .birthday, memberID: child.id, recurring: true, reminderOffsets: [])
        let birthday = try XCTUnwrap(store.items.first(where: { $0.kind == .birthday }))
        store.addGiftIdea(memberID: child.id, birthdayItemID: birthday.id,
                          title: "Hörlurar", note: "Rosa")
        store.addChristmasGift(recipient: "Cleo", title: "Bok",
                               note: "Behåll mottagaren", responsibleMemberID: child.id)

        store.deleteMember(id: child.id)

        XCTAssertTrue(store.giftIdeas.isEmpty)
        XCTAssertEqual(store.christmasGifts.count, 1)
        XCTAssertEqual(store.christmasGifts.first?.recipient, "Cleo")
        XCTAssertEqual(store.christmasGifts.first?.title, "Bok")
        XCTAssertNil(store.christmasGifts.first?.responsibleMemberID)
        XCTAssertTrue(store.items.contains(where: { $0.id == birthday.id }))
        XCTAssertNil(store.items.first(where: { $0.id == birthday.id })?.memberID)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(reloaded.giftIdeas.isEmpty)
        XCTAssertEqual(reloaded.christmasGifts.count, 1)
        XCTAssertEqual(reloaded.christmasGifts.first?.recipient, "Cleo")
        XCTAssertNil(reloaded.christmasGifts.first?.responsibleMemberID)
        XCTAssertTrue(reloaded.items.contains(where: { $0.id == birthday.id }))
    }

    func testSkippingOneMonthlyOccurrencePersistsWithoutDeletingSeries() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let anchorDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 31, hour: 9)))
        store.saveCalendarItem(
            id: nil, title: "Månadsmöte", details: nil, startsAt: anchorDate,
            kind: .event, memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], location: nil, recurrenceFrequency: .monthly
        )
        let series = try XCTUnwrap(store.items.first)
        let firstOccurrence = try XCTUnwrap(DashboardViewModel.project([series], from: calendar.startOfDay(for: anchorDate)).first)

        store.skipOccurrence(of: firstOccurrence)

        XCTAssertEqual(store.items.count, 1, "The recurring series must remain stored")
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.items.count, 1)
        XCTAssertEqual(reloaded.skippedOccurrences.count, 1)
        let next = try XCTUnwrap(DashboardViewModel.project(reloaded.items, from: calendar.startOfDay(for: anchorDate), skipping: reloaded.skippedOccurrences).first)
        let expectedNext = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 2, day: 28, hour: 9)))
        XCTAssertTrue(calendar.isDate(next.startsAt, inSameDayAs: expectedNext))
    }

    func testSkippingWeeklyOccurrenceProjectsFollowingWeek() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 9)))
        let item = FamilyItem(id: UUID(), familyID: UUID(), title: "Veckomöte",
                              details: nil, startsAt: anchor, endsAt: nil, kind: .event,
                              memberID: nil, isRecurringYearly: false, reminderOffsets: [],
                              recurrenceFrequency: .weekly)
        let exception = FamilyOccurrenceException(seriesID: item.id, occurrenceDate: anchor)
        let projected = try XCTUnwrap(DashboardViewModel.project([item], from: anchor, skipping: [exception]).first)
        XCTAssertTrue(calendar.isDate(projected.startsAt, inSameDayAs: calendar.date(byAdding: .day, value: 7, to: anchor)!))
    }

    func testSkippingYearlyLeapDayAdvancesToNextValidYear() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 2, day: 29, hour: 9)))
        let item = FamilyItem(id: UUID(), familyID: UUID(), title: "Årsdag",
                              details: nil, startsAt: anchor, endsAt: nil, kind: .birthday,
                              memberID: nil, isRecurringYearly: true, reminderOffsets: [])
        let exception = FamilyOccurrenceException(seriesID: item.id, occurrenceDate: anchor)
        let projected = try XCTUnwrap(DashboardViewModel.project([item], from: anchor, skipping: [exception]).first)
        let parts = calendar.dateComponents([.year, .month, .day], from: projected.startsAt)
        XCTAssertEqual(parts.year, 2025)
        XCTAssertEqual(parts.month, 2)
        XCTAssertEqual(parts.day, 28)
    }

    func testOccurrenceOverrideAcceptsOriginalDateWithDifferentClockTime() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let seriesStart = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 4, day: 5, hour: 9)))
        let originalDay = calendar.startOfDay(for: seriesStart)
        let occurrenceDate = try XCTUnwrap(calendar.date(byAdding: .hour, value: 3, to: seriesStart))
        let movedDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 4, day: 6, hour: 11)))

        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: seriesStart,
            kind: .event, memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], location: nil, recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        var editedOccurrence = series
        editedOccurrence.recurrenceFrequency = .none
        editedOccurrence.isRecurringYearly = false
        editedOccurrence.startsAt = movedDate

        store.saveOccurrenceOverride(seriesID: series.id, occurrenceDate: occurrenceDate, item: editedOccurrence)

        XCTAssertNil(store.persistenceError)
        XCTAssertEqual(store.occurrenceOverrides.count, 1)
        XCTAssertTrue(calendar.isDate(store.occurrenceOverrides.first?.occurrenceDate ?? .distantPast,
                                      inSameDayAs: originalDay))
    }

    func testEditingRecurringSeriesClockTimePreservesValidSkippedOccurrence() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let seriesStart = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 4, day: 5, hour: 9)))
        let skippedDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 4, day: 12, hour: 9)))
        let editedSeriesStart = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 4, day: 5, hour: 10)))

        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: seriesStart,
            kind: .event, memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], location: nil, recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        var skippedOccurrence = series
        skippedOccurrence.startsAt = skippedDate
        store.skipOccurrence(of: skippedOccurrence)
        XCTAssertEqual(store.skippedOccurrences.count, 1)

        store.saveCalendarItem(
            id: series.id, title: series.title, details: series.details, startsAt: editedSeriesStart,
            kind: series.kind, memberIDs: series.memberIDs, isForEveryone: series.isForEveryone,
            responsibleMemberID: series.responsibleMemberID, recurring: false,
            reminderOffsets: series.reminderOffsets, location: series.location,
            latitude: series.latitude, longitude: series.longitude,
            recurrenceFrequency: .weekly
        )

        XCTAssertNil(store.persistenceError)
        XCTAssertEqual(store.skippedOccurrences.count, 1,
                       "A valid exception must survive a clock-time edit to the series.")
        XCTAssertTrue(calendar.isDate(store.skippedOccurrences.first?.occurrenceDate ?? .distantPast,
                                      inSameDayAs: skippedDate))
    }

    func testSkippingOccurrenceWithLaterSameDayClockTimeUsesCorrectSeriesDate() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let seriesStart = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 4, day: 5, hour: 9)))
        let laterSameDay = try XCTUnwrap(calendar.date(byAdding: .hour, value: 3, to: seriesStart))
        store.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil, startsAt: seriesStart,
            kind: .event, memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], location: nil, recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(store.items.first)
        var displayedOccurrence = series
        displayedOccurrence.startsAt = laterSameDay

        store.skipOccurrence(of: displayedOccurrence)

        XCTAssertNil(store.persistenceError)
        XCTAssertEqual(store.skippedOccurrences.count, 1)
        XCTAssertTrue(calendar.isDate(store.skippedOccurrences.first?.occurrenceDate ?? .distantPast,
                                      inSameDayAs: seriesStart))
    }

    func testDeletingRecurringSeriesAlsoDeletesItsExceptions() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(id: nil, title: "Möte", details: nil, startsAt: start,
                               kind: .event, memberIDs: [], isForEveryone: true,
                               responsibleMemberID: nil, recurring: false, reminderOffsets: [],
                               location: nil, recurrenceFrequency: .weekly)
        let series = try XCTUnwrap(store.items.first)
        store.skipOccurrence(of: series)
        XCTAssertEqual(store.skippedOccurrences.count, 1)
        store.deleteItem(series)
        XCTAssertTrue(store.skippedOccurrences.isEmpty)
    }

    func testConsecutiveMonthlySkipsAdvanceAcrossShortMonth() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 31, hour: 9)))
        let february = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 2, day: 28, hour: 9)))
        let march = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 31, hour: 9)))
        let item = FamilyItem(id: UUID(), familyID: UUID(), title: "Månadsrutin",
                              details: nil, startsAt: anchor, endsAt: nil, kind: .event,
                              memberID: nil, isRecurringYearly: false, reminderOffsets: [],
                              recurrenceFrequency: .monthly)
        let exceptions = [
            FamilyOccurrenceException(seriesID: item.id, occurrenceDate: anchor),
            FamilyOccurrenceException(seriesID: item.id, occurrenceDate: february)
        ]

        let projected = try XCTUnwrap(DashboardViewModel.project([item], from: anchor, skipping: exceptions).first)
        XCTAssertTrue(calendar.isDate(projected.startsAt, inSameDayAs: march))
    }

    func testCalendarItemCanBeCreatedUpdatedAndDeleted() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")

        let date = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveItem(id: nil, title: "Tandläkare", details: nil, startsAt: date,
                       kind: .dentist, memberID: nil, recurring: false, reminderOffsets: [60])
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.reminderOffsets, [60])
        let id = try XCTUnwrap(store.items.first?.id)

        store.saveItem(id: id, title: "Tandläkare – ändrad", details: "Kontroll",
                       startsAt: date.addingTimeInterval(3600), kind: .dentist,
                       memberID: nil, recurring: false, reminderOffsets: [15])
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.title, "Tandläkare – ändrad")
        XCTAssertEqual(store.items.first?.details, "Kontroll")
        XCTAssertEqual(store.items.first?.reminderOffsets, [15])
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.items.first?.reminderOffsets, [15])

        if let item = store.items.first { store.deleteItem(item) }
        XCTAssertTrue(store.items.isEmpty)
    }

    func testFailedCalendarWritesRollBackCreateUpdateAndDeleteInMemoryChanges() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveItem(id: nil, title: "Tandläkare", details: nil, startsAt: date,
                       kind: .dentist, memberID: nil, recurring: false, reminderOffsets: [60])
        let originalItems = store.items
        let originalItem = try XCTUnwrap(originalItems.first)

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        store.saveItem(id: originalItem.id, title: "Ändrad titel", details: nil,
                       startsAt: date.addingTimeInterval(3600), kind: .dentist,
                       memberID: nil, recurring: false, reminderOffsets: [15])
        XCTAssertEqual(store.items, originalItems)
        XCTAssertNotNil(store.persistenceError)

        store.deleteItem(originalItem)
        XCTAssertEqual(store.items, originalItems)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

    func testFailedProfileDeletionRollsBackCalendarAssignments() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let child = try XCTUnwrap(store.members.first(where: { $0.role == .child }))
        store.saveItem(id: nil, title: "Tandläkare", details: nil,
                       startsAt: Date(timeIntervalSince1970: 1_800_000_000),
                       kind: .dentist, memberID: child.id, recurring: false, reminderOffsets: [])
        let originalMembers = store.members
        let originalItems = store.items
        let originalJournal = store.syncJournal

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        store.deleteMember(id: child.id)

        XCTAssertEqual(store.members, originalMembers)
        XCTAssertEqual(store.items, originalItems)
        XCTAssertEqual(store.syncJournal, originalJournal)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

    func testCalendarLocationPersistsAndOlderItemsRemainCompatible() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.saveCalendarItem(
            id: nil, title: "Läkarbesök", details: "Ta med legitimation",
            startsAt: Date(timeIntervalSince1970: 1_800_000_000), kind: .healthVisit,
            memberIDs: [], isForEveryone: false, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], location: "Hudiksvalls sjukhus"
        )

        let saved = try XCTUnwrap(store.items.first)
        XCTAssertEqual(saved.location, "Hudiksvalls sjukhus")
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.items.first?.location, "Hudiksvalls sjukhus")

        let legacyJSON = """
        {
          "id": "\(UUID().uuidString)",
          "family_id": "\(UUID().uuidString)",
          "title": "Äldre bokning",
          "starts_at": 0,
          "kind": "appointment"
        }
        """
        let legacyItem = try JSONDecoder().decode(FamilyItem.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacyItem.location)
    }

    func testCalendarViewModelReportsFailedSaveAndDeleteWithoutClosingEditor() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let futureDate = Date(timeIntervalSince1970: 1_900_000_000)
        store.saveItem(id: nil, title: "Tandläkare", details: nil, startsAt: futureDate,
                       kind: .dentist, memberID: nil, recurring: false, reminderOffsets: [])
        let originalItem = try XCTUnwrap(store.items.first)

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        let viewModel = FamilyCalendarViewModel(store: store)
        let saved = await viewModel.save(
            id: originalItem.id, title: "Ändrad bokning", details: nil,
            startsAt: futureDate.addingTimeInterval(3600), kind: .dentist,
            memberIDs: [], isForEveryone: false, responsibleMemberID: nil,
            isRecurringYearly: false, reminderOffsets: [], location: "Hudiksvall"
        )
        XCTAssertFalse(saved)
        XCTAssertEqual(store.items, [originalItem])
        XCTAssertNotNil(viewModel.errorMessage)

        await viewModel.delete(originalItem)
        XCTAssertEqual(store.items, [originalItem])
        XCTAssertEqual(viewModel.items, [originalItem])
        XCTAssertNotNil(viewModel.errorMessage)
    }

    func testRepositoryFactoryUsesLocalImplementationUntilCloudIsConfigured() {
        let repository = FamilyRepositoryFactory.makeDefault()
        XCTAssertTrue(repository is LocalFamilyStore)
    }

    func testOwnerCannotBeRenamedOrDeletedAndInvalidProfilesAreRejected() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let owner = try XCTUnwrap(store.members.first)
        store.renameMember(id: owner.id, name: "Ändrat namn")
        store.deleteMember(id: owner.id)
        store.addChild(name: "   ")
        store.addChild(name: String(repeating: "x", count: 81))
        store.addMember(name: "   ")
        XCTAssertEqual(store.members.count, 1)
        XCTAssertEqual(store.members.first?.displayName, "Niklas")
        XCTAssertEqual(store.members.first?.role, .owner)
    }

    func testShoppingListIgnoresItemsFromAnotherFamilyAndCannotMutateThem() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addShoppingItem("Mjölk")
        let currentItem = try XCTUnwrap(store.shoppingItems.first)
        let foreignListID = UUID()

        let snapshotURL = directory.appendingPathComponent("snapshot.json")
        let data = try Data(contentsOf: snapshotURL)
        var snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var shoppingItems = try XCTUnwrap(snapshot["shoppingItems"] as? [[String: Any]])
        shoppingItems[0]["list_id"] = foreignListID.uuidString
        snapshot["shoppingItems"] = shoppingItems
        let modifiedData = try JSONSerialization.data(withJSONObject: snapshot)
        try modifiedData.write(to: snapshotURL)

        let reloaded = LocalFamilyStore(fileURL: snapshotURL)
        let model = ShoppingListViewModel(store: reloaded)
        await model.load()
        XCTAssertTrue(model.items.isEmpty)

        reloaded.setShoppingItem(currentItem.id, checked: true)
        reloaded.deleteShoppingItem(currentItem.id)
        reloaded.clearCompletedShoppingItems()
        reloaded.clearAllShoppingItems()

        XCTAssertEqual(reloaded.shoppingItems.count, 1)
        XCTAssertEqual(reloaded.shoppingItems.first?.listID, foreignListID)
        XCTAssertEqual(reloaded.shoppingItems.first?.isChecked, false)
    }

    func testShoppingItemCanBeCheckedAndDeleted() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addShoppingItem("Mjölk")
        let item = try XCTUnwrap(store.shoppingItems.first)
        store.setShoppingItem(item.id, checked: true)
        XCTAssertEqual(store.shoppingItems.first?.isChecked, true)
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.shoppingItems.first?.isChecked, true)
        store.deleteShoppingItem(item.id)
        XCTAssertTrue(store.shoppingItems.isEmpty)
    }

    func testMessagesPersistAndConversationReadStateUpdates() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.sendMessage("Vi ses klockan fem", conversationID: "family", kind: .family)
        XCTAssertEqual(store.messages.count, 1)
        XCTAssertEqual(store.messages.first?.text, "Vi ses klockan fem")
        XCTAssertNil(store.messages.first?.readAt)
        store.markConversationRead("family")
        XCTAssertNotNil(store.messages.first?.readAt)
        let familyMessageEntry = try XCTUnwrap(store.syncJournal.entries.first {
            $0.recordType == CloudKitRecordIdentity.RecordType.message
                && $0.recordName == CloudKitRecordIdentity.recordName(
                    type: CloudKitRecordIdentity.RecordType.message,
                    id: try XCTUnwrap(store.messages.first?.id)
                )
        })
        let payload = try XCTUnwrap(familyMessageEntry.payload)
        let payloadObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: payload) as? [String: Any]
        )
        XCTAssertNotNil(payloadObject["read_at"] as? NSNumber)
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.messages.count, 1)
        XCTAssertNotNil(reloaded.messages.first?.readAt)
    }

    func testMarkingConversationReadOnlyUpdatesMessagesInThatConversation() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addMember(name: "Villemo", role: .member)
        let familyID = try XCTUnwrap(store.family?.id)
        let ownerID = try XCTUnwrap(store.members.first(where: { $0.role == .owner })?.id)
        let otherID = try XCTUnwrap(store.members.first(where: { $0.displayName == "Villemo" })?.id)

        store.sendMessage("Till familjen", conversationID: "family", kind: .family)
        store.sendMessage("Privat meddelande", conversationID: otherID.uuidString, kind: .direct)
        let familyMessageID = try XCTUnwrap(store.messages.first(where: { $0.conversationID == "family" })?.id)
        let directMessageID = try XCTUnwrap(store.messages.first(where: { $0.conversationID == otherID.uuidString })?.id)

        store.markConversationRead("family")

        XCTAssertNotNil(store.messages.first(where: { $0.id == familyMessageID })?.readAt)
        XCTAssertNil(store.messages.first(where: { $0.id == directMessageID })?.readAt)
        let messageEntries = store.syncJournal.entries.filter {
            $0.recordType == CloudKitRecordIdentity.RecordType.message
        }
        XCTAssertEqual(messageEntries.count, 1)
        let syncedMessagePayload = try XCTUnwrap(messageEntries.first?.payload)
        let syncedMessage = try XCTUnwrap(
            JSONSerialization.jsonObject(with: syncedMessagePayload) as? [String: Any]
        )
        XCTAssertEqual(syncedMessage["conversation_id"] as? String, "family")
        XCTAssertNotNil(syncedMessage["read_at"] as? NSNumber)

        // Direct-message read state is local-only and must not enter the family outbox.
        store.markConversationRead(otherID.uuidString)
        XCTAssertNotNil(store.messages.first(where: { $0.id == directMessageID })?.readAt)
        let entriesAfterDirectRead = store.syncJournal.entries.filter {
            $0.recordType == CloudKitRecordIdentity.RecordType.message
        }
        XCTAssertEqual(entriesAfterDirectRead.count, 1)
        XCTAssertEqual(entriesAfterDirectRead.first?.payload, syncedMessagePayload)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertNotNil(reloaded.messages.first(where: { $0.id == familyMessageID })?.readAt)
        XCTAssertNotNil(reloaded.messages.first(where: { $0.id == directMessageID })?.readAt)
        XCTAssertEqual(reloaded.family?.id, familyID)
        XCTAssertEqual(reloaded.members.first(where: { $0.id == ownerID })?.role, .owner)
    }

    func testInvalidFamilyAndOwnerNamesDoNotCreateFamily() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "   ", ownerName: "Niklas")
        XCTAssertNil(store.family)
        store.createFamily(name: "Familjen", ownerName: String(repeating: "x", count: 81))
        XCTAssertNil(store.family)
    }

    func testObservableFamilyStoreFacadeReflectsMutations() throws {
        let (repository, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FamilyStore(repository: repository)
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        XCTAssertEqual(store.family?.name, "Familjen")
        XCTAssertEqual(store.members.map(\.displayName), ["Niklas", "Cleo"])
    }


    func testRecurringLeapDayBirthdayProjectsToFebruary28InNonLeapYear() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let birthDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2000, month: 2, day: 29, hour: 9)))
        let familyID = UUID()
        let birthday = FamilyItem(id: UUID(), familyID: familyID, title: "Födelsedag",
                                  details: nil, startsAt: birthDate, endsAt: nil,
                                  kind: .birthday, memberID: nil, isRecurringYearly: true,
                                  reminderOffsets: [])
        let referenceDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 1, day: 1)))
        let projected = try XCTUnwrap(DashboardViewModel.project([birthday], from: referenceDate).first)
        let parts = calendar.dateComponents([.year, .month, .day, .hour], from: projected.startsAt)
        XCTAssertEqual(parts.year, 2025)
        XCTAssertEqual(parts.month, 2)
        XCTAssertEqual(parts.day, 28)
        XCTAssertEqual(parts.hour, 9)
    }

    func testRecurringBirthdayProjectsIntoNextYearWhenThisYearsDateHasPassed() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let birthDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 1990, month: 3, day: 12, hour: 8)))
        let birthday = FamilyItem(id: UUID(), familyID: UUID(), title: "Födelsedag",
                                  details: nil, startsAt: birthDate, endsAt: nil,
                                  kind: .birthday, memberID: nil, isRecurringYearly: true,
                                  reminderOffsets: [])
        let referenceDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 16)))
        let projected = try XCTUnwrap(DashboardViewModel.project([birthday], from: referenceDate).first)
        let parts = calendar.dateComponents([.year, .month, .day], from: projected.startsAt)
        XCTAssertEqual(parts.year, 2027)
        XCTAssertEqual(parts.month, 3)
        XCTAssertEqual(parts.day, 12)
    }


    func testYearlyRecurringEventProjectsAndKeepsOriginalAnchorYearWhenEdited() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let originalDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 6, day: 12, hour: 18)))
        store.saveItem(id: nil, title: "Sommarfest", details: nil, startsAt: originalDate,
                       kind: .event, memberID: nil, recurring: true, reminderOffsets: [])
        let originalItem = try XCTUnwrap(store.items.first)
        let referenceDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 16)))
        let projected = try XCTUnwrap(DashboardViewModel.project([originalItem], from: referenceDate).first)
        let projectedParts = calendar.dateComponents([.year, .month, .day], from: projected.startsAt)
        XCTAssertEqual(projectedParts.year, 2027)
        XCTAssertEqual(projectedParts.month, 6)
        XCTAssertEqual(projectedParts.day, 12)

        let editedDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 6, day: 12, hour: 19)))
        let viewModel = FamilyCalendarViewModel(store: store)
        let saved = await viewModel.save(id: originalItem.id, title: originalItem.title, details: nil,
                                         startsAt: editedDate, kind: .event, memberID: nil,
                                         isRecurringYearly: true, reminderOffsets: [])

        XCTAssertTrue(saved)
        let persisted = try XCTUnwrap(store.items.first?.startsAt)
        let persistedParts = calendar.dateComponents([.year, .month, .day, .hour], from: persisted)
        XCTAssertEqual(persistedParts.year, 2024)
        XCTAssertEqual(persistedParts.month, 6)
        XCTAssertEqual(persistedParts.day, 12)
        XCTAssertEqual(persistedParts.hour, 19)
    }

    func testWeeklyAndMonthlySeriesKeepTheirOriginalAnchorWhenTimeIsEdited() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current

        for frequency in [FamilyRecurrenceFrequency.weekly, .monthly] {
            let (store, directory) = try makeStore()
            defer { try? FileManager.default.removeItem(at: directory) }
            store.createFamily(name: "Familjen", ownerName: "Niklas")

            let anchor = try XCTUnwrap(calendar.date(from: DateComponents(
                year: 2030, month: frequency == .weekly ? 4 : 1,
                day: frequency == .weekly ? 3 : 31, hour: 9
            )))
            store.saveCalendarItem(
                id: nil, title: "Återkommande aktivitet", details: nil, startsAt: anchor,
                kind: .event, memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
                recurring: false, reminderOffsets: [], location: nil, recurrenceFrequency: frequency
            )
            let series = try XCTUnwrap(store.items.first)
            let editedDate = try XCTUnwrap(calendar.date(bySettingHour: 11, minute: 30, second: 0, of: anchor))
            let viewModel = FamilyCalendarViewModel(store: store)

            let saved = await viewModel.save(
                id: series.id, title: series.title, details: nil, startsAt: editedDate,
                kind: .event, memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
                isRecurringYearly: false, reminderOffsets: [], location: nil,
                recurrenceFrequency: frequency
            )

            XCTAssertTrue(saved, "Expected \(frequency.rawValue) series edit to save")
            let persisted = try XCTUnwrap(store.items.first)
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: persisted.startsAt)
            XCTAssertEqual(parts.year, 2030)
            XCTAssertEqual(parts.month, frequency == .weekly ? 4 : 1)
            XCTAssertEqual(parts.day, frequency == .weekly ? 3 : 31)
            XCTAssertEqual(parts.hour, 11)
            XCTAssertEqual(parts.minute, 30)
            XCTAssertEqual(persisted.recurrenceFrequency, frequency)
        }
    }

    func testEditingOneWeeklyOccurrenceDoesNotChangeTheSeriesOrNextOccurrence() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2030, month: 4, day: 3, hour: 9)))
        let nextWeek = try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: anchor))
        let series = FamilyItem(
            id: UUID(), familyID: UUID(), title: "Veckomöte", details: nil,
            startsAt: anchor, endsAt: nil, kind: .event, memberID: nil,
            isRecurringYearly: false, reminderOffsets: [], recurrenceFrequency: .weekly
        )
        let changedOccurrence = FamilyItem(
            id: series.id, familyID: series.familyID, title: "Veckomöte – flyttat",
            details: "Gäller bara detta tillfälle", startsAt: anchor.addingTimeInterval(2 * 60 * 60),
            endsAt: nil, kind: .event, memberID: nil, isRecurringYearly: false,
            reminderOffsets: [], recurrenceFrequency: FamilyRecurrenceFrequency.none
        )
        let override = FamilyOccurrenceOverride(
            seriesID: series.id, occurrenceDate: anchor, item: changedOccurrence
        )

        let edited = try XCTUnwrap(DashboardViewModel.project(
            [series], from: anchor, overrides: [override]
        ).first)
        XCTAssertEqual(edited.title, "Veckomöte – flyttat")
        XCTAssertEqual(edited.startsAt, changedOccurrence.startsAt)

        let following = try XCTUnwrap(DashboardViewModel.project(
            [series], from: nextWeek, overrides: [override]
        ).first)
        XCTAssertEqual(following.title, "Veckomöte")
        XCTAssertEqual(following.startsAt, nextWeek)
        XCTAssertEqual(series.startsAt, anchor)
        XCTAssertEqual(series.recurrenceFrequency, .weekly)
    }

    func testCorruptedSnapshotIsPreservedForRecovery() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenCorruptTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("snapshot.json")
        try Data("not valid json".utf8).write(to: fileURL)
        let store = LocalFamilyStore(fileURL: fileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertNotNil(store.persistenceError)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(files.count, 1)
        XCTAssertTrue(files[0].hasPrefix("snapshot.json.corrupt-"))
        let recoveryURL = directory.appendingPathComponent(files[0])
        let recoveredData = try Data(contentsOf: recoveryURL)
        XCTAssertEqual(String(data: recoveredData, encoding: .utf8), "not valid json")

        // A decode failure must not silently permit a fresh empty store to
        // overwrite or obscure the preserved original family data.
        store.createFamily(name: "Ny familj", ownerName: "Ägare")
        XCTAssertNil(store.family)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertEqual(try Data(contentsOf: recoveryURL), recoveredData)
    }


    func testShoppingItemsCannotBeCreatedWithoutAFamily() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.addShoppingItem("Mjölk")
        XCTAssertTrue(store.shoppingItems.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("snapshot.json").path))
    }


    func testCreatingFamilyAgainDoesNotEraseExistingData() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        store.addShoppingItem("Mjölk")
        let originalFamily = store.family
        let originalMembers = store.members
        let originalShoppingItems = store.shoppingItems
        store.createFamily(name: "En annan familj", ownerName: "Villemo")
        XCTAssertEqual(store.family, originalFamily)
        XCTAssertEqual(store.members, originalMembers)
        XCTAssertEqual(store.shoppingItems, originalShoppingItems)
    }


    func testLegacySnapshotDefaultsCollaborationCollectionsToEmpty() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenLegacyCollaboration-\\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let familyID = UUID()
        let memberID = UUID()
        let legacySnapshot = """
        {
          "family": { "id": "\\(familyID.uuidString)", "name": "Äldre familj" },
          "members": [{
            "id": "\\(memberID.uuidString)",
            "family_id": "\\(familyID.uuidString)",
            "display_name": "Ägare",
            "role": "owner"
          }],
          "items": [],
          "shoppingItems": [],
          "notifications": []
        }
        """
        let fileURL = directory.appendingPathComponent("snapshot.json")
        try Data(legacySnapshot.utf8).write(to: fileURL)

        let store = LocalFamilyStore(fileURL: fileURL)

        XCTAssertEqual(store.family?.name, "Äldre familj")
        XCTAssertTrue(store.invitations.isEmpty)
        XCTAssertTrue(store.adultMembershipLinks.isEmpty)
        XCTAssertTrue(store.healthAccessGrants.isEmpty)
        XCTAssertNil(store.persistenceError)
    }

    func testLegacySnapshotWithoutMessagesLoadsAsEmptyConversationHistory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenLegacyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let fileURL = directory.appendingPathComponent("snapshot.json")
        let legacySnapshot = """
        {
          "family": null,
          "members": [],
          "items": [],
          "shoppingItems": [],
          "notifications": []
        }
        """
        try Data(legacySnapshot.utf8).write(to: fileURL)

        let store = LocalFamilyStore(fileURL: fileURL)

        XCTAssertNil(store.family)
        XCTAssertTrue(store.members.isEmpty)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(store.shoppingItems.isEmpty)
        XCTAssertTrue(store.notifications.isEmpty)
        XCTAssertTrue(store.messages.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
    }


    func testLegacySnapshotLoadsSingleMemberCalendarItemAndDefaultsNewCollections() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FamiljenLegacyCalendar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let familyID = UUID()
        let memberID = UUID()
        let itemID = UUID()
        let legacySnapshot = """
        {
          "family": { "id": "\(familyID.uuidString)", "name": "Äldre familj" },
          "members": [{
            "id": "\(memberID.uuidString)",
            "family_id": "\(familyID.uuidString)",
            "display_name": "Barn",
            "role": "child"
          }],
          "items": [{
            "id": "\(itemID.uuidString)",
            "family_id": "\(familyID.uuidString)",
            "title": "Gammal kalenderpost",
            "starts_at": 850000000,
            "kind": "event",
            "member_id": "\(memberID.uuidString)",
            "is_recurring_yearly": false
          }],
          "shoppingItems": [],
          "notifications": []
        }
        """
        let fileURL = directory.appendingPathComponent("snapshot.json")
        try Data(legacySnapshot.utf8).write(to: fileURL)

        let store = LocalFamilyStore(fileURL: fileURL)

        XCTAssertEqual(store.family?.name, "Äldre familj")
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.memberIDs, [memberID])
        XCTAssertEqual(store.items.first?.recurrenceFrequency, .none)
        XCTAssertNil(store.items.first?.recurrenceTimeZoneIdentifier)
        XCTAssertTrue(store.skippedOccurrences.isEmpty)
        XCTAssertTrue(store.occurrenceOverrides.isEmpty)
        XCTAssertTrue(store.giftIdeas.isEmpty)
        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertTrue(store.messages.isEmpty)
        XCTAssertNil(store.persistenceError)
    }

    func testEditingProjectedBirthdayKeepsOriginalBirthYear() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let birthDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 1990, month: 3, day: 12, hour: 8)))
        store.saveItem(id: nil, title: "Födelsedag", details: nil, startsAt: birthDate,
                       kind: .birthday, memberID: nil, recurring: true, reminderOffsets: [])
        let item = try XCTUnwrap(store.items.first)
        let projectedDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 12, hour: 9)))

        let viewModel = FamilyCalendarViewModel(store: store)
        let saved = await viewModel.save(id: item.id, title: item.title, details: nil,
                                         startsAt: projectedDate, kind: .birthday, memberID: nil,
                                         isRecurringYearly: true, reminderOffsets: [])

        XCTAssertTrue(saved)
        let persisted = try XCTUnwrap(store.items.first?.startsAt)
        let parts = calendar.dateComponents([.year, .month, .day, .hour], from: persisted)
        XCTAssertEqual(parts.year, 1990)
        XCTAssertEqual(parts.month, 3)
        XCTAssertEqual(parts.day, 12)
        XCTAssertEqual(parts.hour, 9)
    }

    func testSavingUnchangedProjectedLeapDayKeepsFebruary29BirthDate() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let birthDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2000, month: 2, day: 29, hour: 9)))
        store.saveItem(id: nil, title: "Födelsedag", details: nil, startsAt: birthDate,
                       kind: .birthday, memberID: nil, recurring: true, reminderOffsets: [])
        let item = try XCTUnwrap(store.items.first)
        let projectedDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 2, day: 28, hour: 9)))

        let viewModel = FamilyCalendarViewModel(store: store)
        let saved = await viewModel.save(id: item.id, title: item.title, details: nil,
                                         startsAt: projectedDate, kind: .birthday, memberID: nil,
                                         isRecurringYearly: true, reminderOffsets: [])

        XCTAssertTrue(saved)
        let persisted = try XCTUnwrap(store.items.first?.startsAt)
        let parts = calendar.dateComponents([.year, .month, .day, .hour], from: persisted)
        XCTAssertEqual(parts.year, 2000)
        XCTAssertEqual(parts.month, 2)
        XCTAssertEqual(parts.day, 29)
        XCTAssertEqual(parts.hour, 9)
    }


    func testFamilyItemDecodesLegacySingleMemberAndRoundTripsMultipleMembers() throws {
        let firstID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let secondID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let familyID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let itemID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
        let legacyJSON = """
        {
          "id": "\(itemID.uuidString)",
          "family_id": "\(familyID.uuidString)",
          "title": "Tandläkare",
          "starts_at": 0,
          "kind": "dentist",
          "member_id": "\(firstID.uuidString)",
          "is_recurring_yearly": false,
          "reminder_offsets": []
        }
        """
        let decoder = JSONDecoder()
        let legacyItem = try decoder.decode(FamilyItem.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(legacyItem.memberIDs, [firstID])
        XCTAssertEqual(legacyItem.memberID, firstID)
        XCTAssertFalse(legacyItem.isForEveryone)
        XCTAssertNil(legacyItem.responsibleMemberID)

        let multiMemberItem = FamilyItem(
            id: itemID, familyID: familyID, title: "Skolavslutning",
            details: nil, startsAt: Date(timeIntervalSince1970: 0), endsAt: nil,
            kind: .event, memberID: nil, isRecurringYearly: false,
            reminderOffsets: [], memberIDs: [firstID, secondID],
            isForEveryone: false, responsibleMemberID: firstID
        )
        let encoded = try JSONEncoder().encode(multiMemberItem)
        let decoded = try decoder.decode(FamilyItem.self, from: encoded)
        XCTAssertEqual(decoded.memberIDs, [firstID, secondID])
        XCTAssertEqual(decoded.memberID, firstID)
        XCTAssertEqual(decoded.responsibleMemberID, firstID)
        XCTAssertFalse(decoded.isForEveryone)
    }

    func testFamilyWideCalendarItemIsDistinctFromUnassignedItem() throws {
        let familyID = UUID()
        let date = Date(timeIntervalSince1970: 0)
        let unassigned = FamilyItem(
            id: UUID(), familyID: familyID, title: "Preliminärt",
            details: nil, startsAt: date, endsAt: nil, kind: .appointment,
            memberID: nil, isRecurringYearly: false, reminderOffsets: []
        )
        let familyWide = FamilyItem(
            id: UUID(), familyID: familyID, title: "Familjemiddag",
            details: nil, startsAt: date, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            isForEveryone: true
        )
        XCTAssertTrue(unassigned.memberIDs.isEmpty)
        XCTAssertFalse(unassigned.isForEveryone)
        XCTAssertTrue(familyWide.memberIDs.isEmpty)
        XCTAssertTrue(familyWide.isForEveryone)
    }



    func testSavingMultipleCalendarParticipantsAndResponsibleAdultPersists() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        store.addMember(name: "Villemo", role: .member)
        let child = try XCTUnwrap(store.members.first(where: { $0.role == .child }))
        let adult = try XCTUnwrap(store.members.first(where: { $0.displayName == "Villemo" }))

        store.saveCalendarItem(
            id: nil, title: "Skolavslutning", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000), kind: .event,
            memberIDs: [child.id, adult.id, child.id], isForEveryone: false,
            responsibleMemberID: adult.id, recurring: false, reminderOffsets: []
        )

        let saved = try XCTUnwrap(store.items.first)
        XCTAssertEqual(saved.memberIDs, [child.id, adult.id])
        XCTAssertEqual(saved.responsibleMemberID, adult.id)
        XCTAssertFalse(saved.isForEveryone)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.items.first?.memberIDs, [child.id, adult.id])
        XCTAssertEqual(reloaded.items.first?.responsibleMemberID, adult.id)
    }

    func testFamilyWideAssignmentClearsParticipantsButKeepsResponsibleAdult() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        let child = try XCTUnwrap(store.members.first(where: { $0.role == .child }))
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))

        store.saveCalendarItem(
            id: nil, title: "Utflykt", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000), kind: .trip,
            memberIDs: [child.id], isForEveryone: true,
            responsibleMemberID: owner.id, recurring: false, reminderOffsets: []
        )

        let saved = try XCTUnwrap(store.items.first)
        XCTAssertTrue(saved.memberIDs.isEmpty)
        XCTAssertTrue(saved.isForEveryone)
        XCTAssertEqual(saved.responsibleMemberID, owner.id)
    }

    func testCalendarPersonFilterMatchesAnySelectedPersonAndFamilyWideItems() throws {
        let familyID = UUID()
        let firstID = UUID()
        let secondID = UUID()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let forFirst = FamilyItem(
            id: UUID(), familyID: familyID, title: "Besök",
            details: nil, startsAt: date, endsAt: nil, kind: .healthVisit,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            memberIDs: [firstID]
        )
        let forSecond = FamilyItem(
            id: UUID(), familyID: familyID, title: "Träning",
            details: nil, startsAt: date, endsAt: nil, kind: .activity,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            memberIDs: [secondID]
        )
        let forEveryone = FamilyItem(
            id: UUID(), familyID: familyID, title: "Middag",
            details: nil, startsAt: date, endsAt: nil, kind: .event,
            memberID: nil, isRecurringYearly: false, reminderOffsets: [],
            isForEveryone: true
        )
        let unassigned = FamilyItem(
            id: UUID(), familyID: familyID, title: "Preliminärt",
            details: nil, startsAt: date, endsAt: nil, kind: .appointment,
            memberID: nil, isRecurringYearly: false, reminderOffsets: []
        )

        let filtered = FamilyCalendarViewModel.filteredItems(
            [forFirst, forSecond, forEveryone, unassigned],
            selectedMemberIDs: [secondID]
        )
        XCTAssertEqual(Set(filtered.map(\.id)), Set([forSecond.id, forEveryone.id]))
        XCTAssertEqual(
            FamilyCalendarViewModel.filteredItems(
                [forFirst, forSecond, forEveryone, unassigned], selectedMemberIDs: []
            ).count,
            4
        )
    }



    func testDeletingMemberRemovesOnlyTheirCalendarAssignmentAndResponsibility() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addChild(name: "Cleo")
        store.addMember(name: "Villemo", role: .member)
        let child = try XCTUnwrap(store.members.first(where: { $0.role == .child }))
        let adult = try XCTUnwrap(store.members.first(where: { $0.displayName == "Villemo" }))

        store.saveCalendarItem(
            id: nil, title: "Familjeaktivitet", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000), kind: .event,
            memberIDs: [child.id, adult.id], isForEveryone: false,
            responsibleMemberID: child.id, recurring: false, reminderOffsets: []
        )
        store.deleteMember(id: child.id)

        let saved = try XCTUnwrap(store.items.first)
        XCTAssertEqual(saved.memberIDs, [adult.id])
        XCTAssertNil(saved.responsibleMemberID)
        XCTAssertEqual(saved.title, "Familjeaktivitet")
        let childDeletion = try XCTUnwrap(store.syncJournal.entries.first {
            $0.recordType == CloudKitRecordIdentity.RecordType.member
                && $0.operation == .delete
                && $0.recordName == CloudKitRecordIdentity.recordName(
                    type: CloudKitRecordIdentity.RecordType.member, id: child.id
                )
        })
        XCTAssertEqual(childDeletion.familyScope, CloudKitRecordIdentity.familyScope(try XCTUnwrap(store.family).id))
        let updatedCalendarEntry = try XCTUnwrap(store.syncJournal.entries.first {
            $0.recordType == CloudKitRecordIdentity.RecordType.calendarItem
                && $0.operation == .upsert
                && $0.recordName == CloudKitRecordIdentity.recordName(
                    type: CloudKitRecordIdentity.RecordType.calendarItem, id: saved.id
                )
        })
        let updatedCalendarPayload = try XCTUnwrap(updatedCalendarEntry.payload)
        let updatedCalendar = try XCTUnwrap(
            JSONSerialization.jsonObject(with: updatedCalendarPayload) as? [String: Any]
        )
        XCTAssertEqual(updatedCalendar["member_ids"] as? [String], [adult.id.uuidString])
        XCTAssertNil(updatedCalendar["responsible_member_id"] as? String)

        store.deleteMember(id: adult.id)
        let afterSecondRemoval = try XCTUnwrap(store.items.first)
        XCTAssertTrue(afterSecondRemoval.memberIDs.isEmpty)
        XCTAssertNil(afterSecondRemoval.responsibleMemberID)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(reloaded.items.first?.memberIDs.isEmpty == true)
        XCTAssertNil(reloaded.items.first?.responsibleMemberID)
    }


    func testWeeklyRecurrenceProjectsNextWeekAndKeepsTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9, minute: 30)))
        let reference = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 12)))
        let item = FamilyItem(id: UUID(), familyID: UUID(), title: "Veckomöte",
                              details: nil, startsAt: anchor, endsAt: nil, kind: .event,
                              memberID: nil, isRecurringYearly: false, reminderOffsets: [],
                              recurrenceFrequency: .weekly)
        let projected = try XCTUnwrap(DashboardViewModel.project([item], from: reference).first)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: projected.startsAt)
        XCTAssertEqual(parts.year, 2026)
        XCTAssertEqual(parts.month, 11)
        XCTAssertEqual(parts.day, 23)
        XCTAssertEqual(parts.hour, 9)
        XCTAssertEqual(parts.minute, 30)
    }

    func testMonthlyRecurrenceClampsDayToLastDayOfShortMonth() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 31, hour: 8)))
        let reference = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 2, day: 1)))
        let item = FamilyItem(id: UUID(), familyID: UUID(), title: "Månadsrutin",
                              details: nil, startsAt: anchor, endsAt: nil, kind: .event,
                              memberID: nil, isRecurringYearly: false, reminderOffsets: [],
                              recurrenceFrequency: .monthly)
        let projected = try XCTUnwrap(DashboardViewModel.project([item], from: reference).first)
        let parts = calendar.dateComponents([.year, .month, .day, .hour], from: projected.startsAt)
        XCTAssertEqual(parts.year, 2026)
        XCTAssertEqual(parts.month, 2)
        XCTAssertEqual(parts.day, 28)
        XCTAssertEqual(parts.hour, 8)
    }

    func testMonthlyRecurrenceFrequencyPersistsAcrossReload() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.saveCalendarItem(
            id: nil, title: "Månadsrutin", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000), kind: .event,
            memberIDs: [], isForEveryone: false, responsibleMemberID: nil,
            recurring: false, reminderOffsets: [], location: nil,
            recurrenceFrequency: .monthly
        )
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.items.first?.recurrenceFrequency, .monthly)
        XCTAssertFalse(reloaded.items.first?.isRecurringYearly ?? true)
    }


    func testBirthdayGiftIdeasPersistAndSupportUpdateAndDelete() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        store.saveItem(id: nil, title: "Födelsedag", details: nil,
                       startsAt: Date(timeIntervalSince1970: 1_800_000_000),
                       kind: .birthday, memberID: member.id, recurring: true,
                       reminderOffsets: [])
        let birthday = try XCTUnwrap(store.items.first)

        store.addGiftIdea(memberID: member.id, birthdayItemID: birthday.id,
                          title: "  Hörlurar  ", note: "  Svarta  ")
        var idea = try XCTUnwrap(store.giftIdeas.first)
        XCTAssertEqual(idea.title, "Hörlurar")
        XCTAssertEqual(idea.note, "Svarta")

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.giftIdeas, store.giftIdeas)

        idea.isOrdered = true
        idea.note = "Önskar sig trådlösa"
        store.updateGiftIdea(idea)
        let updatedStore = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(updatedStore.giftIdeas.first?.isOrdered, true)
        XCTAssertEqual(updatedStore.giftIdeas.first?.note, "Önskar sig trådlösa")

        store.deleteGiftIdea(idea.id)
        let deletedStore = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(deletedStore.giftIdeas.isEmpty)
    }

    func testGiftIdeasMustBelongToTheBirthdayMemberAndKeepTheirAssociation() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let owner = try XCTUnwrap(store.members.first)
        store.addMember(name: "Villemo")
        let other = try XCTUnwrap(store.members.first(where: { $0.displayName == "Villemo" }))

        store.saveCalendarItem(
            id: nil, title: "Niklas", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .birthday, memberIDs: [owner.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: true, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first(where: { $0.kind == .birthday }))
        store.addGiftIdea(memberID: other.id, birthdayItemID: birthday.id,
                          title: "Fel persons present", note: nil)
        XCTAssertTrue(store.giftIdeas.isEmpty)

        store.addGiftIdea(memberID: owner.id, birthdayItemID: birthday.id,
                          title: "Bok", note: nil)
        let idea = try XCTUnwrap(store.giftIdeas.first)
        let reassigned = GiftIdea(
            id: idea.id, memberID: other.id, birthdayItemID: birthday.id,
            title: "Omfördelad", note: nil, isOrdered: false, createdAt: idea.createdAt
        )
        store.updateGiftIdea(reassigned)

        XCTAssertEqual(store.giftIdeas.first?.memberID, owner.id)
        XCTAssertEqual(store.giftIdeas.first?.title, "Bok")
    }

    func testChangingBirthdayMembersRemovesOnlyIdeasForRemovedMembers() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let first = try XCTUnwrap(store.members.first)
        store.addMember(name: "Villemo")
        let second = try XCTUnwrap(store.members.first(where: { $0.displayName == "Villemo" }))

        let date = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Gemensam födelsedag", details: nil, startsAt: date,
            kind: .birthday, memberIDs: [first.id, second.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: true, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first(where: { $0.kind == .birthday }))
        store.addGiftIdea(memberID: first.id, birthdayItemID: birthday.id,
                          title: "Niklas present", note: nil)
        store.addGiftIdea(memberID: second.id, birthdayItemID: birthday.id,
                          title: "Villemos present", note: nil)

        store.saveCalendarItem(
            id: birthday.id, title: birthday.title, details: nil, startsAt: date,
            kind: .birthday, memberIDs: [second.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: true, reminderOffsets: []
        )

        XCTAssertEqual(store.giftIdeas.map(\\.memberID), [second.id])
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.giftIdeas.map(\\.memberID), [second.id])
    }

    func testConvertingBirthdayToAnotherEventRemovesGiftIdeas() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        store.saveCalendarItem(
            id: nil, title: "Födelsedag", details: nil, startsAt: date,
            kind: .birthday, memberIDs: [member.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: true, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first(where: { $0.kind == .birthday }))
        store.addGiftIdea(memberID: member.id, birthdayItemID: birthday.id,
                          title: "Presentidé", note: nil)

        store.saveCalendarItem(
            id: birthday.id, title: "Vanlig aktivitet", details: nil, startsAt: date,
            kind: .event, memberIDs: [member.id], isForEveryone: false,
            responsibleMemberID: nil, recurring: false, reminderOffsets: []
        )

        XCTAssertTrue(store.giftIdeas.isEmpty)
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(reloaded.giftIdeas.isEmpty)
    }

    func testGiftIdeasRejectBlankTitlesAndNonBirthdayItems() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        store.saveItem(id: nil, title: "Möte", details: nil,
                       startsAt: Date(timeIntervalSince1970: 1_800_000_000),
                       kind: .event, memberID: member.id, recurring: false,
                       reminderOffsets: [])
        let event = try XCTUnwrap(store.items.first)

        store.addGiftIdea(memberID: member.id, birthdayItemID: event.id,
                          title: "Present", note: nil)
        store.addGiftIdea(memberID: member.id, birthdayItemID: event.id,
                          title: "   ", note: nil)
        XCTAssertTrue(store.giftIdeas.isEmpty)
    }


    func testChristmasGiftListPersistsAndSupportsUpdateAndDelete() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let owner = try XCTUnwrap(store.members.first)
        store.addChristmasGift(recipient: "Cleo", title: "  Hörlurar  ",
                               note: "  Rosa  ", responsibleMemberID: owner.id)
        var gift = try XCTUnwrap(store.christmasGifts.first)
        XCTAssertEqual(gift.title, "Hörlurar")
        XCTAssertEqual(gift.note, "Rosa")
        XCTAssertEqual(gift.responsibleMemberID, owner.id)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.christmasGifts, store.christmasGifts)

        gift.status = .purchased
        gift.note = "Svarta"
        store.updateChristmasGift(gift)
        let updated = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(updated.christmasGifts.first?.status, .purchased)
        XCTAssertEqual(updated.christmasGifts.first?.note, "Svarta")

        store.deleteChristmasGift(gift.id)
        let deleted = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(deleted.christmasGifts.isEmpty)
    }

    func testChristmasGiftListRejectsBlankRecipientAndTitle() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let owner = try XCTUnwrap(store.members.first)
        store.addChristmasGift(recipient: "Cleo", title: "   ", note: nil, responsibleMemberID: owner.id)
        store.addChristmasGift(recipient: "   ", title: "Bok", note: nil, responsibleMemberID: owner.id)
        XCTAssertTrue(store.christmasGifts.isEmpty)
    }



    func testShoppingCategoriesAndCheckedItemsPersistAndLegacyItemsDecode() throws {
        let familyID = UUID()
        let itemID = UUID()
        let legacyJSON = """
        {
          "id": "\(itemID.uuidString)",
          "list_id": "\(familyID.uuidString)",
          "title": "Mjölk",
          "is_checked": false,
          "created_at": 1767261600
        }
        """
        let legacyItem = try JSONDecoder().decode(ShoppingItem.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacyItem.category)
        XCTAssertEqual(legacyItem.title, "Mjölk")

        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addShoppingItem("Äpplen", category: .fruitVegetables)
        let item = try XCTUnwrap(store.shoppingItems.first)
        XCTAssertEqual(item.category, .fruitVegetables)

        store.setShoppingItem(item.id, checked: true)
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.shoppingItems.first?.category, .fruitVegetables)
        XCTAssertEqual(reloaded.shoppingItems.first?.isChecked, true)
    }

    func testShoppingSuggestionsMatchSwedishTextAndAssignCategory() {
        let suggestions = ShoppingItemSuggestion.matching("mjöl")
        XCTAssertTrue(suggestions.contains { $0.title == "Mjölk" && $0.category == .dairy })
        XCTAssertTrue(suggestions.contains { $0.title == "Mjöl" && $0.category == .pantry })
    }

    func testShoppingSuggestionsExcludeExistingItemsAndIgnoreCase() {
        let suggestions = ShoppingItemSuggestion.matching("MJÖL", excluding: ["mjölk"])
        XCTAssertFalse(suggestions.contains { $0.title == "Mjölk" })
        XCTAssertTrue(suggestions.contains { $0.title == "Mjöl" })
    }

    func testSeasonalSceneResolverCoversSeasonAndHolidayBoundaries() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        }

        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2026, 11, 28), calendar: calendar), .winter)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2026, 11, 29), calendar: calendar), .advent)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2026, 12, 13), calendar: calendar), .lucia)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2026, 12, 24), calendar: calendar), .christmas)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 1, 6), calendar: calendar), .christmas)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 1, 7), calendar: calendar), .winter)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 3, 1), calendar: calendar), .spring)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 6, 1), calendar: calendar), .summer)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2027, 9, 1), calendar: calendar), .autumn)
    }

    func testAdventCandleCountAdvancesOnEachSunday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        }

        XCTAssertEqual(SeasonalSceneResolver.adventLitCount(for: date(2026, 11, 28), calendar: calendar), 0)
        XCTAssertEqual(SeasonalSceneResolver.adventLitCount(for: date(2026, 11, 29), calendar: calendar), 1)
        XCTAssertEqual(SeasonalSceneResolver.adventLitCount(for: date(2026, 12, 5), calendar: calendar), 1)
        XCTAssertEqual(SeasonalSceneResolver.adventLitCount(for: date(2026, 12, 6), calendar: calendar), 2)
        XCTAssertEqual(SeasonalSceneResolver.adventLitCount(for: date(2026, 12, 13), calendar: calendar), 3)
        XCTAssertEqual(SeasonalSceneResolver.adventLitCount(for: date(2026, 12, 20), calendar: calendar), 4)

        // First Advent falls on different November/December dates depending on year.
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2024, 11, 30), calendar: calendar), .winter)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2024, 12, 1), calendar: calendar), .advent)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2025, 11, 29), calendar: calendar), .winter)
        XCTAssertEqual(SeasonalSceneResolver.scene(for: date(2025, 11, 30), calendar: calendar), .advent)
        XCTAssertEqual(SeasonalSceneResolver.adventLitCount(for: date(2025, 11, 30), calendar: calendar), 1)
    }


    func testClearShoppingItemsRemovesAllItemsAndPersists() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addShoppingItem("Mjölk", category: .dairy)
        store.addShoppingItem("Bröd", category: .pantry)
        let checked = try XCTUnwrap(store.shoppingItems.first)
        store.setShoppingItem(checked.id, checked: true)

        store.clearAllShoppingItems()

        XCTAssertTrue(store.shoppingItems.isEmpty)
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(reloaded.shoppingItems.isEmpty)
    }

    func testClearCompletedShoppingItemsKeepsActiveItemsAndPersists() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addShoppingItem("Mjölk", category: .dairy)
        store.addShoppingItem("Bröd", category: .pantry)
        let checked = try XCTUnwrap(store.shoppingItems.first)
        store.setShoppingItem(checked.id, checked: true)

        store.clearCompletedShoppingItems()

        XCTAssertEqual(store.shoppingItems.map(\.title), ["Bröd"])
        XCTAssertFalse(store.shoppingItems.contains(where: \.isChecked))
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.shoppingItems.map(\.title), ["Bröd"])
    }


    func testFailedBulkShoppingClearRollsBackInMemoryItems() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addShoppingItem("Mjölk", category: .dairy)
        store.addShoppingItem("Bröd", category: .pantry)
        let originalItems = store.shoppingItems

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        store.clearAllShoppingItems()

        XCTAssertEqual(store.shoppingItems, originalItems)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

    func testFailedShoppingItemCreationRollsBackInMemoryItems() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let originalItems = store.shoppingItems

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        store.addShoppingItem("Mjölk", category: .dairy)

        XCTAssertEqual(store.shoppingItems, originalItems)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

    func testFailedShoppingItemCheckRollsBackInMemoryState() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addShoppingItem("Mjölk", category: .dairy)
        let item = try XCTUnwrap(store.shoppingItems.first)
        let originalItems = store.shoppingItems

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        store.setShoppingItem(item.id, checked: true)

        XCTAssertEqual(store.shoppingItems, originalItems)
        XCTAssertEqual(store.shoppingItems.first?.isChecked, false)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

    func testShoppingSuggestionCatalogHasUniqueEntriesAndBroadCoverage() {
        let catalog = ShoppingItemSuggestion.catalog
        XCTAssertGreaterThan(catalog.count, 300)
        XCTAssertEqual(Set(catalog.map(\.id)).count, catalog.count)
        XCTAssertTrue(catalog.contains { $0.title == "Havredryck" && $0.category == .dairy })
        XCTAssertTrue(catalog.contains { $0.title == "Hundmat" && $0.category == .household })
        XCTAssertTrue(catalog.contains { $0.title == "Ahlgrens bilar" && $0.category == .candy })
        XCTAssertTrue(catalog.contains { $0.title == "OLW grillchips" && $0.category == .snacks })
        XCTAssertTrue(catalog.contains { $0.title == "Coca-Cola Zero" && $0.category == .beverages })
        XCTAssertTrue(catalog.contains { $0.title == "Magnum Mandel" && $0.category == .iceCream })
        XCTAssertTrue(catalog.contains { $0.title == "Kanelbullar" && $0.category == .bakery })
    }


    func testFavoriteShoppingItemsRequireAnInitializedFamily() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        store.setShoppingItemFavorite("Mjölk", isFavorite: true)
        XCTAssertTrue(store.favoriteShoppingItemTitles.isEmpty)

        store.createFamily(name: "Familjen", ownerName: "Niklas")
        XCTAssertTrue(store.favoriteShoppingItemTitles.isEmpty)

        store.setShoppingItemFavorite("Mjölk", isFavorite: true)
        XCTAssertEqual(store.favoriteShoppingItemTitles, ["Mjölk"])
    }

    func testFavoriteShoppingItemsPersistAndCanBeRemoved() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.setShoppingItemFavorite("Coca-Cola", isFavorite: true)
        store.setShoppingItemFavorite("Mjölk", isFavorite: true)
        store.setShoppingItemFavorite("coca-cola", isFavorite: true)

        XCTAssertEqual(store.favoriteShoppingItemTitles, ["Coca-Cola", "Mjölk"])

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.favoriteShoppingItemTitles, ["Coca-Cola", "Mjölk"])

        reloaded.setShoppingItemFavorite("Coca-Cola", isFavorite: false)
        XCTAssertEqual(reloaded.favoriteShoppingItemTitles, ["Mjölk"])

        let reloadedAgain = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloadedAgain.favoriteShoppingItemTitles, ["Mjölk"])
    }


    func testDeletingBirthdayUsesStoredKindWhenViewCopyIsStale() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        store.saveItem(
            id: nil, title: "Födelsedag", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .birthday, memberID: member.id, recurring: true, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first(where: { $0.kind == .birthday }))
        store.addGiftIdea(memberID: member.id, birthdayItemID: birthday.id,
                          title: "Presentidé", note: nil)

        var staleViewCopy = birthday
        staleViewCopy.kind = .event
        store.deleteItem(staleViewCopy)

        XCTAssertFalse(store.items.contains(where: { $0.id == birthday.id }))
        XCTAssertTrue(store.giftIdeas.isEmpty)
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(reloaded.giftIdeas.isEmpty)
    }

    func testDeletingBirthdayRemovesItsGiftIdeasAndPersistsCleanup() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        store.saveItem(
            id: nil, title: member.displayName, details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .birthday, memberID: member.id, recurring: true, reminderOffsets: []
        )
        let birthday = try XCTUnwrap(store.items.first(where: { $0.kind == .birthday }))
        store.addGiftIdea(
            memberID: member.id, birthdayItemID: birthday.id,
            title: "Presentidé", note: "Till födelsedagen"
        )
        XCTAssertEqual(store.giftIdeas.count, 1)

        store.deleteItem(birthday)

        XCTAssertFalse(store.items.contains(where: { $0.id == birthday.id }))
        XCTAssertTrue(store.giftIdeas.isEmpty)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertFalse(reloaded.items.contains(where: { $0.id == birthday.id }))
        XCTAssertTrue(reloaded.giftIdeas.isEmpty)
    }


    func testSavingStaleHealthRecordPreservesItsCanonicalCalendarLink() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let member = try XCTUnwrap(store.members.first)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let originalCalendarID = UUID()
        let record = HealthRecord(
            familyID: try XCTUnwrap(store.family).id, memberID: member.id,
            type: .appointment, title: "Vårdbesök", startsAt: date,
            calendarItemID: originalCalendarID
        )
        store.saveHealthRecord(record)
        XCTAssertEqual(store.healthRecords.first?.calendarItemID, originalCalendarID)
        XCTAssertTrue(store.items.contains(where: { $0.id == originalCalendarID }))

        var staleCopy = record
        staleCopy.calendarItemID = UUID()
        staleCopy.title = "Uppdaterat vårdbesök"
        store.saveHealthRecord(staleCopy)

        XCTAssertEqual(store.healthRecords.count, 1)
        XCTAssertEqual(store.healthRecords.first?.calendarItemID, originalCalendarID)
        XCTAssertEqual(store.items.filter { $0.kind == .healthVisit }.map(\.id), [originalCalendarID])
        XCTAssertEqual(store.items.first(where: { $0.id == originalCalendarID })?.title,
                       "Uppdaterat vårdbesök")
    }

    func testSavingHealthRecordRejectsMemberFromAnotherFamily() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let otherFamilyMemberID = UUID()
        let record = HealthRecord(
            familyID: try XCTUnwrap(store.family).id, memberID: otherFamilyMemberID,
            type: .appointment, title: "Felaktig koppling",
            startsAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        store.saveHealthRecord(record)

        XCTAssertTrue(store.healthRecords.isEmpty)
        XCTAssertTrue(store.items.isEmpty)
    }


    func testHealthReminderCannotBeRetargetedByStaleEdit() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addMember(name: "Villemo")
        let owner = try XCTUnwrap(store.members.first)
        let otherMember = try XCTUnwrap(store.members.first(where: { $0.id != owner.id }))
        let familyID = try XCTUnwrap(store.family).id
        let reminder = HealthReminder(
            familyID: familyID, memberID: owner.id, targetType: .custom,
            targetID: nil, title: "Vårdpåminnelse",
            firesAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        store.saveHealthReminder(reminder)
        XCTAssertEqual(store.healthReminders.count, 1)

        var staleCopy = reminder
        staleCopy.memberID = otherMember.id
        staleCopy.title = "Felaktigt flyttad"
        store.saveHealthReminder(staleCopy)

        XCTAssertEqual(store.healthReminders.count, 1)
        XCTAssertEqual(store.healthReminders.first?.memberID, owner.id)
        XCTAssertEqual(store.healthReminders.first?.title, "Vårdpåminnelse")
    }


    func testPrescriptionAndPickupCannotChangeMemberThroughStaleCopies() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addMember(name: "Villemo")
        let owner = try XCTUnwrap(store.members.first)
        let otherMember = try XCTUnwrap(store.members.first(where: { $0.id != owner.id }))
        let familyID = try XCTUnwrap(store.family).id
        let date = Date(timeIntervalSince1970: 1_800_000_000)

        let prescription = HealthPrescription(
            familyID: familyID, memberID: owner.id, medicationName: "Läkemedel"
        )
        store.saveHealthPrescription(prescription)
        var stalePrescription = prescription
        stalePrescription.memberID = otherMember.id
        stalePrescription.medicationName = "Felaktigt flyttat recept"
        store.saveHealthPrescription(stalePrescription)

        XCTAssertEqual(store.healthPrescriptions.count, 1)
        XCTAssertEqual(store.healthPrescriptions.first?.memberID, owner.id)
        XCTAssertEqual(store.healthPrescriptions.first?.medicationName, "Läkemedel")

        let pickup = MedicationPickup(
            familyID: familyID, memberID: owner.id, prescriptionID: prescription.id,
            medicationName: "Läkemedel", dueAt: date
        )
        store.saveMedicationPickup(pickup)
        var stalePickup = pickup
        stalePickup.memberID = otherMember.id
        stalePickup.medicationName = "Felaktigt flyttad uthämtning"
        store.saveMedicationPickup(stalePickup)

        XCTAssertEqual(store.medicationPickups.count, 1)
        XCTAssertEqual(store.medicationPickups.first?.memberID, owner.id)
        XCTAssertEqual(store.medicationPickups.first?.prescriptionID, prescription.id)
        XCTAssertEqual(store.medicationPickups.first?.medicationName, "Läkemedel")
    }


    func testCorruptSnapshotCanBeRestoredFromValidatedArchive() throws {
        let (sourceStore, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        sourceStore.createFamily(name: "Familjen", ownerName: "Niklas")
        sourceStore.addChild(name: "Cleo")
        let archive = try FamilyLocalMigrationArchive.capture(from: sourceStore)
        let archiveURL = directory.appendingPathComponent("family-recovery.json")
        try archive.writeAtomically(to: archiveURL)

        let snapshotURL = directory.appendingPathComponent("damaged-store.json")
        try Data("{ broken json".utf8).write(to: snapshotURL)
        let damagedStore = LocalFamilyStore(fileURL: snapshotURL)
        XCTAssertNotNil(damagedStore.persistenceError)
        XCTAssertNil(damagedStore.family)

        try damagedStore.restoreFromArchive(at: archiveURL)

        XCTAssertEqual(damagedStore.family?.id, sourceStore.family?.id)
        XCTAssertEqual(damagedStore.members.map(\.displayName), ["Niklas", "Cleo"])
        XCTAssertNil(damagedStore.persistenceError)

        let reloaded = LocalFamilyStore(fileURL: snapshotURL)
        XCTAssertEqual(reloaded.family?.id, sourceStore.family?.id)
        XCTAssertEqual(reloaded.members.map(\.displayName), ["Niklas", "Cleo"])
    }

    func testRecoveryArchiveRestoresHealthShoppingGiftsAndCalendarData() throws {
        let (source, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        source.createFamily(name: "Familjen", ownerName: "Niklas")
        source.addChild(name: "Cleo")
        let member = try XCTUnwrap(source.members.first)
        let child = try XCTUnwrap(source.members.first(where: { $0.role == .child }))
        let date = Date(timeIntervalSince1970: 1_800_000_000)

        source.saveCalendarItem(
            id: nil, title: "Födelsedag", details: "Fira", startsAt: date,
            kind: .birthday, memberIDs: [child.id], isForEveryone: false,
            responsibleMemberID: member.id, recurring: false, reminderOffsets: [],
            location: "Hemma", latitude: nil, longitude: nil,
            recurrenceFrequency: .none
        )
        let birthday = try XCTUnwrap(source.items.first)
        source.addShoppingItem("Mjölk", category: .dairy)
        source.addGiftIdea(memberID: child.id, birthdayItemID: birthday.id,
                           title: "Bok", note: "Favoritförfattaren")
        source.addChristmasGift(recipient: "Cleo", title: "Pussel",
                                note: "Julklapp", responsibleMemberID: member.id)

        let record = HealthRecord(
            familyID: try XCTUnwrap(source.family).id, memberID: child.id,
            type: .appointment, title: "Vårdbesök", startsAt: date
        )
        source.saveHealthRecord(record)
        let prescription = HealthPrescription(
            familyID: try XCTUnwrap(source.family).id, memberID: child.id,
            medicationName: "Ordinerat läkemedel"
        )
        source.saveHealthPrescription(prescription)
        let pickup = MedicationPickup(
            familyID: try XCTUnwrap(source.family).id, memberID: child.id,
            prescriptionID: prescription.id, medicationName: prescription.medicationName,
            dueAt: date
        )
        source.saveMedicationPickup(pickup)
        let profileInformation = HealthProfileInformation(
            familyID: try XCTUnwrap(source.family).id, memberID: child.id,
            type: .allergy, title: "Allergi", details: "Exempel"
        )
        source.saveHealthProfileInformation(profileInformation)
        let reminder = HealthReminder(
            familyID: try XCTUnwrap(source.family).id, memberID: child.id,
            targetType: .custom, title: "Egen påminnelse", firesAt: date
        )
        source.saveHealthReminder(reminder)

        let archive = try FamilyLocalMigrationArchive.capture(from: source)
        let archiveURL = directory.appendingPathComponent("complete-recovery.json")
        try archive.writeAtomically(to: archiveURL)
        let damagedURL = directory.appendingPathComponent("damaged-complete.json")
        try Data("{ damaged".utf8).write(to: damagedURL)
        let restored = LocalFamilyStore(fileURL: damagedURL)
        try restored.restoreFromArchive(at: archiveURL)

        XCTAssertEqual(restored.family, source.family)
        XCTAssertEqual(restored.members, source.members)
        XCTAssertEqual(restored.items, source.items)
        XCTAssertEqual(restored.shoppingItems, source.shoppingItems)
        XCTAssertEqual(restored.giftIdeas, source.giftIdeas)
        XCTAssertEqual(restored.christmasGifts, source.christmasGifts)
        XCTAssertEqual(restored.healthRecords, source.healthRecords)
        XCTAssertEqual(restored.healthPrescriptions, source.healthPrescriptions)
        XCTAssertEqual(restored.medicationPickups, source.medicationPickups)
        XCTAssertEqual(restored.healthProfileInformation, source.healthProfileInformation)
        XCTAssertEqual(restored.healthReminders, source.healthReminders)

        let reloaded = LocalFamilyStore(fileURL: damagedURL)
        XCTAssertEqual(reloaded.healthRecords, source.healthRecords)
        XCTAssertEqual(reloaded.healthPrescriptions, source.healthPrescriptions)
        XCTAssertEqual(reloaded.medicationPickups, source.medicationPickups)
        XCTAssertEqual(reloaded.healthProfileInformation, source.healthProfileInformation)
        XCTAssertEqual(reloaded.healthReminders, source.healthReminders)
        XCTAssertEqual(reloaded.shoppingItems, source.shoppingItems)
        XCTAssertEqual(reloaded.giftIdeas, source.giftIdeas)
        XCTAssertEqual(reloaded.christmasGifts, source.christmasGifts)
    }

    func testRecoveryArchivePreservesRecurrenceExceptionsAndOverrides() throws {
        let (source, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        source.createFamily(name: "Familjen", ownerName: "Niklas")
        source.saveCalendarItem(
            id: nil, title: "Veckomöte", details: nil,
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            kind: .event, memberIDs: [], isForEveryone: true,
            responsibleMemberID: nil, recurring: false, reminderOffsets: [3600],
            recurrenceFrequency: .weekly
        )
        let series = try XCTUnwrap(source.items.first)
        let originalMovedDate = Calendar.current.date(byAdding: .day, value: 7, to: series.startsAt)!
        let movedDate = Calendar.current.date(byAdding: .day, value: 9, to: series.startsAt)!
        let skippedDate = Calendar.current.date(byAdding: .day, value: 14, to: series.startsAt)!

        source.skipOccurrence(of: {
            var occurrence = series
            occurrence.startsAt = skippedDate
            return occurrence
        }())

        var movedOccurrence = series
        movedOccurrence.title = "Veckomöte – flyttat"
        movedOccurrence.startsAt = movedDate
        movedOccurrence.recurrenceFrequency = .none
        movedOccurrence.isRecurringYearly = false
        source.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: originalMovedDate,
            item: movedOccurrence
        )

        XCTAssertEqual(source.skippedOccurrences.count, 1)
        XCTAssertEqual(source.occurrenceOverrides.count, 1)

        let archive = try FamilyLocalMigrationArchive.capture(from: source)
        let archiveURL = directory.appendingPathComponent("recurrence-recovery.json")
        try archive.writeAtomically(to: archiveURL)
        let damagedURL = directory.appendingPathComponent("damaged-recurrence.json")
        try Data("{ damaged".utf8).write(to: damagedURL)
        let restored = LocalFamilyStore(fileURL: damagedURL)
        try restored.restoreFromArchive(at: archiveURL)

        XCTAssertEqual(restored.items, source.items)
        XCTAssertEqual(restored.skippedOccurrences, source.skippedOccurrences)
        XCTAssertEqual(restored.occurrenceOverrides, source.occurrenceOverrides)

        let reloaded = LocalFamilyStore(fileURL: damagedURL)
        XCTAssertEqual(reloaded.items, source.items)
        XCTAssertEqual(reloaded.skippedOccurrences, source.skippedOccurrences)
        XCTAssertEqual(reloaded.occurrenceOverrides, source.occurrenceOverrides)
    }

    func testRecoveryArchivePreservesMessagesAndConversationReadState() throws {
        let (source, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        source.createFamily(name: "Familjen", ownerName: "Niklas")
        source.sendMessage("Kom ihåg matsäcken", conversationID: "family", kind: .family)
        source.sendMessage("Tandläkartid på torsdag", conversationID: "health", kind: .health)
        source.markConversationRead("family")

        let archive = try FamilyLocalMigrationArchive.capture(from: source)
        let archiveURL = directory.appendingPathComponent("communication-recovery.json")
        try archive.writeAtomically(to: archiveURL)
        let damagedURL = directory.appendingPathComponent("damaged-communication.json")
        try Data("{ damaged".utf8).write(to: damagedURL)
        let restored = LocalFamilyStore(fileURL: damagedURL)
        try restored.restoreFromArchive(at: archiveURL)

        XCTAssertEqual(restored.messages, source.messages)
        XCTAssertEqual(restored.messages.filter { $0.conversationID == "family" }.count, 1)
        XCTAssertNotNil(restored.messages.first { $0.conversationID == "family" }?.readAt)
        XCTAssertNil(restored.messages.first { $0.conversationID == "health" }?.readAt)

        let reloaded = LocalFamilyStore(fileURL: damagedURL)
        XCTAssertEqual(reloaded.messages, source.messages)
    }

    func testRecoveryArchiveRejectsUnsupportedSchemaAndTamperedCollectionCounts() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.addShoppingItem(title: "Mjölk", quantity: 1)
        let archive = try FamilyLocalMigrationArchive.capture(from: store)
        let validData = try archive.encodedData()

        var unsupportedObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: validData) as? [String: Any]
        )
        unsupportedObject["schemaVersion"] = FamilyLocalMigrationArchive.currentSchemaVersion + 1
        let unsupportedData = try JSONSerialization.data(withJSONObject: unsupportedObject)
        XCTAssertThrowsError(try FamilyLocalMigrationArchive.decodeAndValidate(unsupportedData)) { error in
            XCTAssertEqual(
                error as? FamilyLocalMigrationArchive.ValidationError,
                .unsupportedSchemaVersion(FamilyLocalMigrationArchive.currentSchemaVersion + 1)
            )
        }

        var tamperedObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: validData) as? [String: Any]
        )
        var audit = try XCTUnwrap(tamperedObject["audit"] as? [String: Any])
        var recordCounts = try XCTUnwrap(audit["recordCounts"] as? [String: Any])
        recordCounts["shoppingItems"] = 99
        audit["recordCounts"] = recordCounts
        tamperedObject["audit"] = audit
        let tamperedData = try JSONSerialization.data(withJSONObject: tamperedObject)
        XCTAssertThrowsError(try FamilyLocalMigrationArchive.decodeAndValidate(tamperedData)) { error in
            XCTAssertEqual(
                error as? FamilyLocalMigrationArchive.ValidationError,
                .recordCountMismatch("shoppingItems")
            )
        }
    }

    func testRecoveryArchiveRejectsMismatchedFamilyIdentity() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let archive = try FamilyLocalMigrationArchive.capture(from: store)
        let validData = try archive.encodedData()

        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: validData) as? [String: Any]
        )
        object["familyID"] = UUID().uuidString
        let mismatchedData = try JSONSerialization.data(withJSONObject: object)

        XCTAssertThrowsError(
            try FamilyLocalMigrationArchive.decodeAndValidate(mismatchedData)
        ) { error in
            XCTAssertEqual(
                error as? FamilyLocalMigrationArchive.ValidationError,
                .familyIdentityMismatch
            )
        }
    }

    func testInvalidArchiveKeepsCorruptionRecoveryBlocked() throws {
        let (_, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let snapshotURL = directory.appendingPathComponent("damaged-store.json")
        try Data("{ broken snapshot".utf8).write(to: snapshotURL)
        let damagedStore = LocalFamilyStore(fileURL: snapshotURL)
        XCTAssertTrue(damagedStore.recoveryRequired)

        let invalidArchiveURL = directory.appendingPathComponent("invalid-recovery.json")
        try Data("{ not a valid archive".utf8).write(to: invalidArchiveURL)

        XCTAssertThrowsError(try damagedStore.restoreFromArchive(at: invalidArchiveURL))
        XCTAssertTrue(damagedStore.recoveryRequired)
        XCTAssertNotNil(damagedStore.persistenceError)

        damagedStore.createFamily(name: "Should not persist", ownerName: "Test")
        XCTAssertNil(damagedStore.family)
        XCTAssertTrue(damagedStore.recoveryRequired)
    }

    func testArchiveRestoreIsRejectedWhenStoreIsNotCorrupt() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        let archive = try FamilyLocalMigrationArchive.capture(from: store)
        let archiveURL = directory.appendingPathComponent("family-recovery.json")
        try archive.writeAtomically(to: archiveURL)

        XCTAssertThrowsError(try store.restoreFromArchive(at: archiveURL))
        XCTAssertEqual(store.family?.name, "Familjen")
    }

    func testCollaborationRecordsPersistAndCanBeRevokedSafely() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        store.addMember(name: "Vuxen", role: .member)
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let adult = try XCTUnwrap(store.members.first(where: { $0.role == .member }))
        let now = Date()

        let invitation = FamilyInvitation(
            familyID: try XCTUnwrap(store.family).id,
            memberID: adult.id, createdByMemberID: owner.id,
            createdAt: now, expiresAt: now.addingTimeInterval(86_400)
        )
        let link = AdultMembershipLink(
            familyID: try XCTUnwrap(store.family).id, memberID: adult.id,
            participantIdentity: "verified-participant",
            state: .accepted, createdAt: now, updatedAt: now
        )
        let grant = FamilyHealthAccessGrant(
            familyID: try XCTUnwrap(store.family).id,
            subjectMemberID: adult.id, grantedToMemberID: owner.id,
            grantedByMemberID: adult.id, createdAt: now
        )

        try store.saveInvitation(invitation)
        try store.saveAdultMembershipLink(link)
        try store.saveHealthAccessGrant(grant)

        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(reloaded.invitations, [invitation])
        XCTAssertEqual(reloaded.adultMembershipLinks, [link])
        XCTAssertEqual(reloaded.healthAccessGrants, [grant])

        try reloaded.acceptInvitation(id: invitation.id, at: now.addingTimeInterval(60))
        try reloaded.revokeAdultMembershipLink(id: link.id, at: now.addingTimeInterval(120))
        try reloaded.revokeHealthAccessGrant(id: grant.id, at: now.addingTimeInterval(180))

        XCTAssertEqual(reloaded.invitations.first?.status, .accepted)
        XCTAssertEqual(reloaded.adultMembershipLinks.first?.state, .revoked)
        XCTAssertEqual(reloaded.healthAccessGrants.first?.revokedAt, now.addingTimeInterval(180))

        let finalReload = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertEqual(finalReload.invitations.first?.status, .accepted)
        XCTAssertEqual(finalReload.adultMembershipLinks.first?.state, .revoked)
        XCTAssertEqual(finalReload.healthAccessGrants.first?.revokedAt, now.addingTimeInterval(180))
    }

    func testCollaborationStoreRejectsDuplicateAndInvalidRecords() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        let owner = try XCTUnwrap(store.members.first)
        let familyID = try XCTUnwrap(store.family).id
        let now = Date()
        let invalidInvitation = FamilyInvitation(
            familyID: UUID(), memberID: owner.id,
            createdByMemberID: owner.id, createdAt: now,
            expiresAt: now.addingTimeInterval(3600)
        )
        XCTAssertThrowsError(try store.saveInvitation(invalidInvitation))

        let invitation = FamilyInvitation(
            familyID: familyID, memberID: owner.id,
            createdByMemberID: owner.id, createdAt: now,
            expiresAt: now.addingTimeInterval(3600)
        )
        try store.saveInvitation(invitation)
        XCTAssertThrowsError(try store.saveInvitation(invitation)) { error in
            XCTAssertEqual(error as? FamilyCollaborationStoreError, .recordAlreadyExists)
        }
        XCTAssertEqual(store.invitations, [invitation])
    }

    func testFailedCollaborationLifecycleWritesRollBackInMemoryState() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        store.addMember(name: "Vuxen", role: .member)
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let adult = try XCTUnwrap(store.members.first(where: { $0.role == .member }))
        let familyID = try XCTUnwrap(store.family).id
        let now = Date()

        let invitation = FamilyInvitation(
            familyID: familyID, memberID: adult.id,
            createdByMemberID: owner.id, createdAt: now,
            expiresAt: now.addingTimeInterval(86_400)
        )
        let link = AdultMembershipLink(
            familyID: familyID, memberID: adult.id,
            participantIdentity: "rollback-participant",
            state: .accepted, createdAt: now, updatedAt: now
        )
        let grant = FamilyHealthAccessGrant(
            familyID: familyID, subjectMemberID: adult.id,
            grantedToMemberID: owner.id, grantedByMemberID: adult.id,
            createdAt: now
        )
        try store.saveInvitation(invitation)
        try store.saveAdultMembershipLink(link)
        try store.saveHealthAccessGrant(grant)

        let originalInvitations = store.invitations
        let originalLinks = store.adultMembershipLinks
        let originalGrants = store.healthAccessGrants

        // Replace the parent directory with a file so the next atomic write fails.
        try FileManager.default.removeItem(at: directory)
        try Data("preserve this file".utf8).write(to: directory)

        XCTAssertThrowsError(try store.acceptInvitation(
            id: invitation.id, at: now.addingTimeInterval(60)
        ))
        XCTAssertThrowsError(try store.revokeAdultMembershipLink(
            id: link.id, at: now.addingTimeInterval(120)
        ))
        XCTAssertThrowsError(try store.revokeHealthAccessGrant(
            id: grant.id, at: now.addingTimeInterval(180)
        ))

        XCTAssertEqual(store.invitations, originalInvitations)
        XCTAssertEqual(store.adultMembershipLinks, originalLinks)
        XCTAssertEqual(store.healthAccessGrants, originalGrants)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "preserve this file")
    }

    func testDeletingMemberRemovesCollaborationReferencesAndPersistsCleanup() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Ägare")
        store.addMember(name: "Vuxen", role: .member)
        let owner = try XCTUnwrap(store.members.first(where: { $0.role == .owner }))
        let adult = try XCTUnwrap(store.members.first(where: { $0.role == .member }))
        let familyID = try XCTUnwrap(store.family).id
        let now = Date()

        try store.saveInvitation(FamilyInvitation(
            familyID: familyID, memberID: adult.id,
            createdByMemberID: owner.id, createdAt: now,
            expiresAt: now.addingTimeInterval(86_400)
        ))
        try store.saveAdultMembershipLink(AdultMembershipLink(
            familyID: familyID, memberID: adult.id,
            participantIdentity: "participant-to-remove", state: .accepted,
            createdAt: now, updatedAt: now
        ))
        try store.saveHealthAccessGrant(FamilyHealthAccessGrant(
            familyID: familyID, subjectMemberID: adult.id,
            grantedToMemberID: owner.id, grantedByMemberID: adult.id,
            createdAt: now
        ))

        store.deleteMember(id: adult.id)

        XCTAssertTrue(store.invitations.isEmpty)
        XCTAssertTrue(store.adultMembershipLinks.isEmpty)
        XCTAssertTrue(store.healthAccessGrants.isEmpty)
        let reloaded = LocalFamilyStore(fileURL: directory.appendingPathComponent("snapshot.json"))
        XCTAssertTrue(reloaded.invitations.isEmpty)
        XCTAssertTrue(reloaded.adultMembershipLinks.isEmpty)
        XCTAssertTrue(reloaded.healthAccessGrants.isEmpty)
    }


    func testFailedSyncAcknowledgementRollsBackJournal() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.sendMessage("Väntar på synk", conversationID: "family", kind: .family)
        let entry = try XCTUnwrap(store.syncJournal.entries.first)
        let originalJournal = store.syncJournal

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        do {
            try store.acknowledgeSyncMutation(entry.mutationID)
            XCTFail("A failed snapshot write must reject acknowledgement.")
        } catch {
            guard case FamilyRepositoryRecoveryError.writeFailed = error else {
                return XCTFail("Expected writeFailed, got: \\(error)")
            }
        }
        XCTAssertEqual(store.syncJournal, originalJournal)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

    func testFailedSyncFailureMetadataWriteRollsBackJournal() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        store.createFamily(name: "Familjen", ownerName: "Niklas")
        store.sendMessage("Väntar på synk", conversationID: "family", kind: .family)
        let entry = try XCTUnwrap(store.syncJournal.entries.first)
        let originalJournal = store.syncJournal

        try FileManager.default.removeItem(at: directory)
        try Data("blocking file".utf8).write(to: directory)

        do {
            try store.recordSyncMutationFailure(entry.mutationID, message: "Network failure")
            XCTFail("A failed snapshot write must reject failure metadata.")
        } catch {
            guard case FamilyRepositoryRecoveryError.writeFailed = error else {
                return XCTFail("Expected writeFailed, got: \\(error)")
            }
        }
        XCTAssertEqual(store.syncJournal, originalJournal)
        XCTAssertEqual(entry.attemptCount, 0)
        XCTAssertNil(entry.lastError)
        XCTAssertEqual(try String(contentsOf: directory, encoding: .utf8), "blocking file")
    }

}
