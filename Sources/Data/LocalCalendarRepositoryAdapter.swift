import Foundation

/// Narrow asynchronous boundary for calendar reads and commands.
/// The local adapter intentionally reports local-only persistence, not remote sync.
@MainActor
protocol CalendarRepository: AnyObject {
    func snapshot() async -> FamilyCalendarSnapshot
    func saveCalendarItem(id: UUID?, title: String, details: String?, startsAt: Date,
                          kind: FamilyItemKind, memberIDs: [UUID], isForEveryone: Bool,
                          responsibleMemberID: UUID?, recurring: Bool, reminderOffsets: [Int],
                          location: String?, latitude: Double?, longitude: Double?,
                          recurrenceFrequency: FamilyRecurrenceFrequency) async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    func saveOccurrenceOverride(seriesID: UUID, occurrenceDate: Date, item: FamilyItem) async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    func skipOccurrence(of item: FamilyItem) async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    func deleteItem(_ item: FamilyItem) async -> Result<RepositoryMutationReceipt, RepositoryFailure>
}

struct FamilyCalendarSnapshot {
    let items: [FamilyItem]
    let members: [FamilyMember]
    let skippedOccurrences: [FamilyOccurrenceException]
    let occurrenceOverrides: [FamilyOccurrenceOverride]
    /// IDs of calendar items backed by personal health records. These items
    /// must remain excluded from the family calendar projection.
    let personalHealthCalendarItemIDs: Set<UUID>
}

@MainActor
final class LocalCalendarRepositoryAdapter: CalendarRepository {
    private let store: any FamilyRepository
    private var localRevision: Int64 = 0

    init(store: any FamilyRepository) {
        self.store = store
    }

    func snapshot() async -> FamilyCalendarSnapshot {
        FamilyCalendarSnapshot(
            items: store.items,
            members: store.members,
            skippedOccurrences: store.skippedOccurrences,
            occurrenceOverrides: store.occurrenceOverrides,
            personalHealthCalendarItemIDs: Set(
                store.healthRecords
                    .filter { $0.visibility == .personal }
                    .compactMap(\\.calendarItemID)
            )
        )
    }

    func saveCalendarItem(id: UUID?, title: String, details: String?, startsAt: Date,
                          kind: FamilyItemKind, memberIDs: [UUID], isForEveryone: Bool,
                          responsibleMemberID: UUID?, recurring: Bool, reminderOffsets: [Int],
                          location: String?, latitude: Double?, longitude: Double?,
                          recurrenceFrequency: FamilyRecurrenceFrequency) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        store.saveCalendarItem(
            id: id, title: title, details: details, startsAt: startsAt, kind: kind,
            memberIDs: memberIDs, isForEveryone: isForEveryone,
            responsibleMemberID: responsibleMemberID, recurring: recurring,
            reminderOffsets: reminderOffsets, location: location, latitude: latitude,
            longitude: longitude, recurrenceFrequency: recurrenceFrequency
        )
        return finishMutation()
    }

    func saveOccurrenceOverride(seriesID: UUID, occurrenceDate: Date, item: FamilyItem) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        store.saveOccurrenceOverride(seriesID: seriesID, occurrenceDate: occurrenceDate, item: item)
        return finishMutation()
    }

    func skipOccurrence(of item: FamilyItem) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        store.skipOccurrence(of: item)
        return finishMutation()
    }

    func deleteItem(_ item: FamilyItem) async -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        store.deleteItem(item)
        return finishMutation()
    }

    private func finishMutation() -> Result<RepositoryMutationReceipt, RepositoryFailure> {
        guard store.persistenceError == nil else {
            return .failure(.persistence(store.persistenceError ?? "Local persistence failed."))
        }
        localRevision += 1
        return .success(RepositoryMutationReceipt(
            localRevision: localRevision,
            syncDisposition: .localOnly
        ))
    }
}
