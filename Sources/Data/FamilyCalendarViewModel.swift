import Combine
import Foundation

@MainActor
final class FamilyCalendarViewModel: ObservableObject {
    @Published private(set) var items: [FamilyItem] = []
    @Published private(set) var sourceItems: [FamilyItem] = []
    @Published private(set) var skippedOccurrences: [FamilyOccurrenceException] = []
    @Published private(set) var occurrenceOverrides: [FamilyOccurrenceOverride] = []
    @Published private(set) var members: [FamilyMember] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    private let repository: any CalendarRepository
    private var loadGeneration: UInt64 = 0
    private var snapshotGeneration: UInt64 = 0
    private var mutationTail: Task<Bool, Never>?
    private var pendingMutationCount = 0
    @Published private(set) var isSaving = false

    init(store: (any FamilyRepository)? = nil, repository: (any CalendarRepository)? = nil) {
        let resolvedStore = store ?? FamilyRepositoryFactory.makeDefault()
        self.repository = repository ?? LocalCalendarRepositoryAdapter(store: resolvedStore)
    }

    func load() async {
        loadGeneration &+= 1
        let generation = loadGeneration
        isLoading = true
        snapshotGeneration &+= 1
        let snapshotRequest = snapshotGeneration
        let snapshot = await repository.snapshot()
        guard generation == loadGeneration else { return }
        if snapshotRequest == snapshotGeneration {
            apply(snapshot)
        }
        // A newer mutation refresh may supersede this read; do not leave
        // the loading indicator stuck once this load has completed.
        isLoading = false
    }

    private func refreshSnapshot() async {
        snapshotGeneration &+= 1
        let request = snapshotGeneration
        let snapshot = await repository.snapshot()
        guard request == snapshotGeneration else { return }
        apply(snapshot)
    }

    private func apply(_ snapshot: FamilyCalendarSnapshot) {
        members = snapshot.members
        skippedOccurrences = snapshot.skippedOccurrences
        occurrenceOverrides = snapshot.occurrenceOverrides
        sourceItems = snapshot.items.filter { !snapshot.personalHealthCalendarItemIDs.contains($0.id) }
        items = DashboardViewModel.project(
            sourceItems, from: .now, skipping: skippedOccurrences, overrides: occurrenceOverrides
        )
    }

    // The local adapter has no remote observation yet. The lifecycle methods
    // remain explicit so a future CloudKit-backed repository can own it.
    func startRealtimeIfNeeded() async {}
    func stopRealtime() async {}

    func save(id: UUID?, title: String, details: String?, startsAt: Date, kind: FamilyItemKind,
              memberID: UUID?, isRecurringYearly: Bool, reminderOffsets: [Int]) async -> Bool {
        await save(id: id, title: title, details: details, startsAt: startsAt, kind: kind,
                   memberIDs: memberID.map { [$0] } ?? [], isForEveryone: false,
                   responsibleMemberID: nil, isRecurringYearly: isRecurringYearly,
                   reminderOffsets: reminderOffsets, location: nil)
    }

    func save(id: UUID?, title: String, details: String?, startsAt: Date, kind: FamilyItemKind,
              memberIDs: [UUID], isForEveryone: Bool, responsibleMemberID: UUID?,
              isRecurringYearly: Bool, reminderOffsets: [Int], location: String?,
              latitude: Double? = nil, longitude: Double? = nil,
              recurrenceFrequency: FamilyRecurrenceFrequency = .none) async -> Bool {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 160 else {
            errorMessage = "Ange en rubrik på 1–160 tecken."
            return false
        }
        return await performMutation { [repository] in
            let snapshot = await repository.snapshot()
            let effectiveFrequency = recurrenceFrequency == .none && isRecurringYearly ? .yearly : recurrenceFrequency
            let persistedDate = self.preservedRecurringDate(
                id: id, proposedDate: startsAt, recurring: effectiveFrequency != .none,
                recurrenceFrequency: effectiveFrequency, items: snapshot.items
            )
            return await repository.saveCalendarItem(
                id: id, title: clean, details: details, startsAt: persistedDate, kind: kind,
                memberIDs: memberIDs, isForEveryone: isForEveryone,
                responsibleMemberID: responsibleMemberID, recurring: isRecurringYearly,
                reminderOffsets: reminderOffsets, location: location, latitude: latitude,
                longitude: longitude, recurrenceFrequency: effectiveFrequency
            )
        }
    }

    func saveOccurrenceOverride(seriesID: UUID, occurrenceDate: Date, title: String,
                                 details: String?, location: String?, latitude: Double? = nil,
                                 longitude: Double? = nil, startsAt: Date, kind: FamilyItemKind,
                                 memberIDs: [UUID], isForEveryone: Bool,
                                 responsibleMemberID: UUID?, reminderOffsets: [Int]) async -> Bool {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 160 else {
            errorMessage = "Aktiviteten kunde inte hittas."
            return false
        }
        return await performMutation { [repository] in
            let snapshot = await repository.snapshot()
            guard let series = snapshot.items.first(where: { $0.id == seriesID }) else {
                return .failure(.validation("Aktiviteten kunde inte hittas."))
            }
            let validIDs = memberIDs.filter { id in snapshot.members.contains(where: { $0.id == id }) }
            let override = FamilyItem(
                id: series.id, familyID: series.familyID, title: clean,
                details: details, startsAt: startsAt, endsAt: nil, kind: kind,
                memberID: nil, isRecurringYearly: false, reminderOffsets: reminderOffsets,
                memberIDs: isForEveryone ? [] : validIDs, isForEveryone: isForEveryone,
                responsibleMemberID: responsibleMemberID, location: location,
                latitude: latitude, longitude: longitude, recurrenceFrequency: .none
            )
            return await repository.saveOccurrenceOverride(
                seriesID: seriesID, occurrenceDate: occurrenceDate, item: override
            )
        }
    }

    static func filteredItems(_ items: [FamilyItem], selectedMemberIDs: Set<UUID>) -> [FamilyItem] {
        guard !selectedMemberIDs.isEmpty else { return items }
        return items.filter { item in
            item.isForEveryone || !Set(item.memberIDs).isDisjoint(with: selectedMemberIDs)
        }
    }

    func skipOccurrence(_ item: FamilyItem) async {
        _ = await performMutation { [repository] in await repository.skipOccurrence(of: item) }
    }

    func delete(_ item: FamilyItem) async {
        _ = await performMutation { [repository] in await repository.deleteItem(item) }
    }

    private func performMutation(
        _ operation: @escaping @MainActor () async -> Result<RepositoryMutationReceipt, RepositoryFailure>
    ) async -> Bool {
        // Keep calendar writes and prerequisite snapshots in FIFO order.
        let previous = mutationTail
        pendingMutationCount += 1
        isSaving = true

        let task = Task { @MainActor [weak self] in
            if let previous { _ = await previous.value }
            guard let self else { return false }
            let result = await operation()
            let succeeded: Bool
            switch result {
            case .success:
                self.errorMessage = nil
                succeeded = true
            case .failure(let failure):
                self.errorMessage = Self.message(for: failure)
                succeeded = false
            }
            await self.refreshSnapshot()
            self.pendingMutationCount -= 1
            self.isSaving = self.pendingMutationCount > 0
            return succeeded
        }
        mutationTail = task
        return await task.value
    }

    private static func message(for failure: RepositoryFailure) -> String {
        switch failure {
        case .persistence(let message), .validation(let message), .unknown(let message):
            return message
        case .notConfigured:
            return "Kalendern är inte konfigurerad."
        case .permissionDenied:
            return "Du saknar behörighet att ändra kalendern."
        case .unavailable:
            return "Kalendern är tillfälligt otillgänglig."
        case .conflict:
            return "Kalendern har ändrats på en annan enhet. Uppdatera och försök igen."
        }
    }

    // Keep the series anchor stable when the user only changes the time
    // on a projected occurrence. A deliberately changed calendar day becomes
    // the new anchor for the series.
    private func preservedRecurringDate(id: UUID?, proposedDate: Date, recurring: Bool,
                                        recurrenceFrequency: FamilyRecurrenceFrequency,
                                        items: [FamilyItem]) -> Date {
        guard recurring, let id,
              let original = items.first(where: { $0.id == id }) else {
            return proposedDate
        }
        let frequency = recurrenceFrequency == .none && original.isRecurringYearly
            ? FamilyRecurrenceFrequency.yearly : recurrenceFrequency
        guard frequency != .none else { return proposedDate }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let projected = DashboardViewModel.project([original], from: .now).first,
              calendar.isDate(proposedDate, inSameDayAs: projected.startsAt) else {
            return proposedDate
        }

        let originalParts = calendar.dateComponents([.year, .month, .day], from: original.startsAt)
        let editedParts = calendar.dateComponents([.hour, .minute, .second], from: proposedDate)
        var components = DateComponents()
        components.hour = editedParts.hour
        components.minute = editedParts.minute
        components.second = editedParts.second
        components.year = originalParts.year
        components.month = originalParts.month
        components.day = originalParts.day
        return calendar.date(from: components) ?? original.startsAt
    }
}
