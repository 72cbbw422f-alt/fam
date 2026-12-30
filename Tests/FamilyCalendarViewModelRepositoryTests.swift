import XCTest
@testable import Familjen

@MainActor
final class FamilyCalendarViewModelRepositoryTests: XCTestCase {
    private final class FakeCalendarRepository: CalendarRepository {
        var current: FamilyCalendarSnapshot
        var nextFailure: RepositoryFailure?
        var savedItemArguments: (title: String, date: Date, memberIDs: [UUID], location: String?, latitude: Double?, longitude: Double?, frequency: FamilyRecurrenceFrequency)?
        var savedOverride: (seriesID: UUID, date: Date, item: FamilyItem)?
        var skippedID: UUID?
        var deletedID: UUID?
        var mutationCount = 0
        var delayNextSnapshot = false
        var delayedSnapshotContinuation: CheckedContinuation<FamilyCalendarSnapshot, Never>?
        var onDelayedSnapshotStarted: (() -> Void)?
        var delayNextSave = false
        var delayedSaveContinuation: CheckedContinuation<Void, Never>?
        var onDelayedSaveStarted: (() -> Void)?

        init(snapshot: FamilyCalendarSnapshot) {
            current = snapshot
        }

        func snapshot() async -> FamilyCalendarSnapshot {
            let captured = current
            guard delayNextSnapshot else { return captured }
            delayNextSnapshot = false
            return await withCheckedContinuation { continuation in
                delayedSnapshotContinuation = continuation
                onDelayedSnapshotStarted?()
            }
        }

        func resumeDelayedSnapshot(with snapshot: FamilyCalendarSnapshot) {
            delayedSnapshotContinuation?.resume(returning: snapshot)
            delayedSnapshotContinuation = nil
        }

        func resumeDelayedSave() {
            delayedSaveContinuation?.resume()
            delayedSaveContinuation = nil
        }

        func saveCalendarItem(id: UUID?, title: String, details: String?, startsAt: Date,
                              kind: FamilyItemKind, memberIDs: [UUID], isForEveryone: Bool,
                              responsibleMemberID: UUID?, recurring: Bool, reminderOffsets: [Int],
                              location: String?, latitude: Double?, longitude: Double?,
                              recurrenceFrequency: FamilyRecurrenceFrequency) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            if delayNextSave {
                delayNextSave = false
                await withCheckedContinuation { continuation in
                    delayedSaveContinuation = continuation
                    onDelayedSaveStarted?()
                }
            }
            savedItemArguments = (title, startsAt, memberIDs, location, latitude, longitude, recurrenceFrequency)
            return complete()
        }

        func saveOccurrenceOverride(seriesID: UUID, occurrenceDate: Date, item: FamilyItem) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            savedOverride = (seriesID, occurrenceDate, item)
            return complete()
        }

        func skipOccurrence(of item: FamilyItem) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            skippedID = item.id
            return complete()
        }

        func deleteItem(_ item: FamilyItem) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            deletedID = item.id
            return complete()
        }

        private func complete() -> Result<RepositoryMutationReceipt, RepositoryFailure> {
            if let nextFailure {
                self.nextFailure = nil
                return .failure(nextFailure)
            }
            mutationCount += 1
            return .success(RepositoryMutationReceipt(
                localRevision: Int64(mutationCount), syncDisposition: .localOnly
            ))
        }
    }

    private func makeItem(id: UUID = UUID(), familyID: UUID, title: String,
                          date: Date = Date(timeIntervalSince1970: 1_800_000_000),
                          members: [UUID] = [], recurring: FamilyRecurrenceFrequency = .none) -> FamilyItem {
        FamilyItem(id: id, familyID: familyID, title: title, details: nil,
                   startsAt: date, endsAt: nil, kind: .event, memberID: nil,
                   isRecurringYearly: recurring == .yearly, reminderOffsets: [],
                   memberIDs: members, isForEveryone: members.isEmpty,
                   recurrenceFrequency: recurring)
    }

    private func makeSnapshot(items: [FamilyItem] = [], members: [FamilyMember] = [],
                              skipped: [FamilyOccurrenceException] = [],
                              overrides: [FamilyOccurrenceOverride] = [],
                              privateIDs: Set<UUID> = []) -> FamilyCalendarSnapshot {
        FamilyCalendarSnapshot(items: items, members: members, skippedOccurrences: skipped,
                               occurrenceOverrides: overrides, personalHealthCalendarItemIDs: privateIDs)
    }

    func testLoadUsesRepositorySnapshotAndExcludesPersonalHealthCalendarItems() async {
        let familyID = UUID()
        let visible = makeItem(familyID: familyID, title: "Familjeaktivitet")
        let privateHealth = makeItem(familyID: familyID, title: "Privat vårdbesök")
        let member = FamilyMember(id: UUID(), familyID: familyID, displayName: "Vuxen",
                                  role: .owner, linkedUserID: nil)
        let skipped = FamilyOccurrenceException(seriesID: visible.id, occurrenceDate: visible.startsAt)
        let repository = FakeCalendarRepository(snapshot: makeSnapshot(
            items: [visible, privateHealth], members: [member], skipped: [skipped],
            privateIDs: [privateHealth.id]
        ))
        let model = FamilyCalendarViewModel(repository: repository)

        await model.load()

        XCTAssertEqual(model.sourceItems.map(\\.id), [visible.id])
        XCTAssertEqual(model.members, [member])
        XCTAssertEqual(model.skippedOccurrences, [skipped])
    }

    func testSavePassesLocationCoordinatesAndRecurrenceToRepository() async {
        let repository = FakeCalendarRepository(snapshot: makeSnapshot())
        let model = FamilyCalendarViewModel(repository: repository)
        let date = Date(timeIntervalSince1970: 1_900_000_000)
        let memberID = UUID()

        let saved = await model.save(
            id: nil, title: "  Fotboll  ", details: "Träning", startsAt: date,
            kind: .activity, memberIDs: [memberID], isForEveryone: false,
            responsibleMemberID: nil, isRecurringYearly: false,
            reminderOffsets: [3600], location: "Planen", latitude: 61.7,
            longitude: 17.1, recurrenceFrequency: .weekly
        )

        XCTAssertTrue(saved)
        XCTAssertEqual(repository.savedItemArguments?.title, "Fotboll")
        XCTAssertEqual(repository.savedItemArguments?.date, date)
        XCTAssertEqual(repository.savedItemArguments?.memberIDs, [memberID])
        XCTAssertEqual(repository.savedItemArguments?.location, "Planen")
        XCTAssertEqual(repository.savedItemArguments?.latitude, 61.7)
        XCTAssertEqual(repository.savedItemArguments?.longitude, 17.1)
        XCTAssertEqual(repository.savedItemArguments?.frequency, .weekly)
        XCTAssertNil(model.errorMessage)
    }

    func testFailedSaveShowsTypedRepositoryFailure() async {
        let repository = FakeCalendarRepository(snapshot: makeSnapshot())
        repository.nextFailure = .unavailable
        let model = FamilyCalendarViewModel(repository: repository)

        let saved = await model.save(
            id: nil, title: "Möte", details: nil, startsAt: .now, kind: .event,
            memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            isRecurringYearly: false, reminderOffsets: [], location: nil
        )

        XCTAssertFalse(saved)
        XCTAssertEqual(model.errorMessage, "Kalendern är tillfälligt otillgänglig.")
    }

    func testOccurrenceOverrideUsesSeriesAndValidSnapshotMembers() async {
        let familyID = UUID()
        let member = FamilyMember(id: UUID(), familyID: familyID, displayName: "Vuxen",
                                  role: .member, linkedUserID: nil)
        let series = makeItem(familyID: familyID, title: "Återkommande", members: [member.id], recurring: .weekly)
        let repository = FakeCalendarRepository(snapshot: makeSnapshot(items: [series], members: [member]))
        let model = FamilyCalendarViewModel(repository: repository)
        let date = Date(timeIntervalSince1970: 1_900_000_000)

        let saved = await model.saveOccurrenceOverride(
            seriesID: series.id, occurrenceDate: date, title: "  Flyttat  ",
            details: "Ny tid", location: "Hallen", startsAt: date, kind: .activity,
            memberIDs: [member.id, UUID()], isForEveryone: false,
            responsibleMemberID: member.id, reminderOffsets: [1800]
        )

        XCTAssertTrue(saved)
        XCTAssertEqual(repository.savedOverride?.seriesID, series.id)
        XCTAssertEqual(repository.savedOverride?.date, date)
        XCTAssertEqual(repository.savedOverride?.item.title, "Flyttat")
        XCTAssertEqual(repository.savedOverride?.item.memberIDs, [member.id])
        XCTAssertEqual(repository.savedOverride?.item.responsibleMemberID, member.id)
        XCTAssertEqual(repository.savedOverride?.item.location, "Hallen")
    }

    func testOlderLoadCannotOverwriteNewerCalendarSnapshot() async {
        let familyID = UUID()
        let olderItem = makeItem(familyID: familyID, title: "Äldre")
        let newerItem = makeItem(familyID: familyID, title: "Nyare")
        let repository = FakeCalendarRepository(snapshot: makeSnapshot(items: [olderItem]))
        let model = FamilyCalendarViewModel(repository: repository)
        let started = expectation(description: "Delayed calendar snapshot started")
        repository.delayNextSnapshot = true
        repository.onDelayedSnapshotStarted = { started.fulfill() }

        let olderLoad = Task { await model.load() }
        await fulfillment(of: [started], timeout: 1)

        repository.current = makeSnapshot(items: [newerItem])
        await model.load()
        repository.resumeDelayedSnapshot(with: makeSnapshot(items: [olderItem]))
        await olderLoad.value

        XCTAssertEqual(model.sourceItems.map(\\.title), ["Nyare"])
        XCTAssertFalse(model.isLoading)
    }

    func testLoadSupersededByMutationRefreshDoesNotLeaveLoadingActive() async {
        let repository = FakeCalendarRepository(snapshot: makeSnapshot())
        let model = FamilyCalendarViewModel(repository: repository)
        let started = expectation(description: "Initial load started")
        repository.delayNextSnapshot = true
        repository.onDelayedSnapshotStarted = { started.fulfill() }
        let pendingLoad = Task { await model.load() }
        await fulfillment(of: [started], timeout: 1)

        let saved = await model.save(
            id: nil, title: "Ny aktivitet", details: nil, startsAt: .now, kind: .event,
            memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
            isRecurringYearly: false, reminderOffsets: [], location: nil
        )
        XCTAssertTrue(saved)
        XCTAssertFalse(model.isLoading)

        repository.resumeDelayedSnapshot(with: makeSnapshot())
        await pendingLoad.value
        XCTAssertFalse(model.isLoading)
    }

    func testConcurrentCalendarSavesAreQueuedInsteadOfDropped() async {
        let repository = FakeCalendarRepository(snapshot: makeSnapshot())
        let model = FamilyCalendarViewModel(repository: repository)
        let firstStarted = expectation(description: "First calendar save started")
        repository.delayNextSave = true
        repository.onDelayedSaveStarted = { firstStarted.fulfill() }
        let date = Date(timeIntervalSince1970: 1_900_000_000)

        let first = Task {
            await model.save(
                id: nil, title: "Första", details: nil, startsAt: date, kind: .event,
                memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
                isRecurringYearly: false, reminderOffsets: [], location: nil
            )
        }
        await fulfillment(of: [firstStarted], timeout: 1)
        let second = Task {
            await model.save(
                id: nil, title: "Andra", details: nil, startsAt: date, kind: .event,
                memberIDs: [], isForEveryone: true, responsibleMemberID: nil,
                isRecurringYearly: false, reminderOffsets: [], location: nil
            )
        }

        XCTAssertTrue(model.isSaving)
        XCTAssertEqual(repository.mutationCount, 0)
        repository.resumeDelayedSave()
        let firstSucceeded = await first.value
        let secondSucceeded = await second.value
        XCTAssertTrue(firstSucceeded)
        XCTAssertTrue(secondSucceeded)
        XCTAssertEqual(repository.mutationCount, 2)
        XCTAssertFalse(model.isSaving)
    }

    func testSkipAndDeleteAreForwardedToRepository() async {
        let item = makeItem(familyID: UUID(), title: "Aktivitet")
        let repository = FakeCalendarRepository(snapshot: makeSnapshot(items: [item]))
        let model = FamilyCalendarViewModel(repository: repository)

        await model.skipOccurrence(item)
        await model.delete(item)

        XCTAssertEqual(repository.skippedID, item.id)
        XCTAssertEqual(repository.deletedID, item.id)
        XCTAssertEqual(repository.mutationCount, 2)
    }
}
