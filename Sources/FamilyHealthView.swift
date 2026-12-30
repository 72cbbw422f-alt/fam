import SwiftUI

private enum HealthArea: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case appointments = "Appointments"
    case medication = "Prescriptions & medication"
    case followUps = "Follow-ups"
    case information = "Health information"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: return String(localized: "Overview")
        case .appointments: return String(localized: "Appointments")
        case .medication: return String(localized: "Prescriptions & medication")
        case .followUps: return String(localized: "Follow-ups")
        case .information: return String(localized: "Health information")
        }
    }
}

private enum HealthEditorRoute: Identifiable {
    case record(HealthRecord?)
    case prescription(HealthPrescription?)
    case pickup(MedicationPickup?)
    case information(HealthProfileInformation?)
    case reminder(HealthReminder?)

    var id: String {
        switch self {
        case .record(let value): return "record-\(value?.id.uuidString ?? "new")"
        case .prescription(let value): return "prescription-\(value?.id.uuidString ?? "new")"
        case .pickup(let value): return "pickup-\(value?.id.uuidString ?? "new")"
        case .information(let value): return "information-\(value?.id.uuidString ?? "new")"
        case .reminder(let value): return "reminder-\(value?.id.uuidString ?? "new")"
        }
    }
}

struct FamilyHealthView: View {
    @StateObject private var store = FamilyStore.shared
    @State private var selectedArea: HealthArea = .overview
    @State private var activeEditor: HealthEditorRoute?

    private var upcomingRecords: [HealthRecord] {
        store.healthRecords
            .filter {
                $0.visibility == .sharedSummary
                    && $0.startsAt >= Calendar.current.startOfDay(for: .now)
                    && ($0.status == .planned || $0.status == .awaiting)
            }
            .sorted { $0.startsAt < $1.startsAt }
    }

    private var pendingRenewals: [HealthPrescription] {
        store.healthPrescriptions.filter {
            $0.visibility == .sharedSummary
                && ($0.renewalStatus == .due || $0.renewalStatus == .requested)
        }
    }

    private var pendingPickups: [MedicationPickup] {
        store.medicationPickups
            .filter { $0.visibility == .sharedSummary && $0.status == .planned }
            .sorted { $0.dueAt < $1.dueAt }
    }

    private var activeReminders: [HealthReminder] {
        store.healthReminders
            .filter { $0.visibility == .sharedSummary && $0.isEnabled && $0.firesAt > .now }
            .sorted { $0.firesAt < $1.firesAt }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    introduction
                    areaPicker
                    selectedContent
                    privacyNote
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 38)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .background(FamiljenTheme.paper.ignoresSafeArea())
            .navigationTitle("Health")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    addMenu
                }
            }
            .refreshable { store.refresh() }
            .sheet(item: $activeEditor) { route in
                NavigationStack {
                    editor(for: route)
                }
                .tint(FamiljenTheme.navy)
            }
        }
        .tint(FamiljenTheme.navy)
    }

    private var introduction: some View {
        HStack(spacing: 13) {
            CategoryIcon(kind: .healthVisit, size: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text("Family health")
                    .familjenScaledFont(size: 23, weight: .semibold, design: .serif)
                    .foregroundStyle(FamiljenTheme.ink)
                Text("Appointments, prescriptions and follow-ups in one place.")
                    .familjenScaledFont(size: 14)
                    .foregroundStyle(FamiljenTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 19).stroke(FamiljenTheme.sand.opacity(0.7), lineWidth: 1))
    }

    private var areaPicker: some View {
        Picker("Health area", selection: $selectedArea) {
            ForEach(HealthArea.allCases) { area in
                Text(area.title).tag(area)
            }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(.white, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .accessibilityLabel("Choose health area")
    }

    @ViewBuilder
    private var selectedContent: some View {
        switch selectedArea {
        case .overview:
            overviewContent
        case .appointments:
            recordsContent(types: [.appointment], heading: "Appointments", subtitle: "Planned appointments and previous care contacts")
        case .medication:
            medicationContent
        case .followUps:
            recordsContent(types: [.followUp, .testResult, .referral, .careContact, .note], heading: "Follow-ups", subtitle: "Test results, referrals, follow-up visits and personal notes")
        case .information:
            informationContent
        }
    }

    private var overviewContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                metricCard("\(upcomingRecords.count)", label: "Visits", symbol: "calendar")
                metricCard("\(pendingRenewals.count)", label: "Prescriptions", symbol: "doc.text")
                metricCard("\(pendingPickups.count)", label: "To collect", symbol: "pills")
            }
            sectionHeader("Upcoming health items", subtitle: "Shared overview and your recorded items")
            if upcomingRecords.isEmpty && pendingRenewals.isEmpty && pendingPickups.isEmpty && activeReminders.isEmpty {
                emptyCard("No upcoming health items", detail: "Appointments, prescriptions and reminders you add will appear here.")
            } else {
                VStack(spacing: 0) {
                    ForEach(upcomingRecords.prefix(5)) { record in
                        Button { activeEditor = .record(record) } label: { recordRow(record) }
                            .buttonStyle(.plain)
                        rowDivider
                    }
                    ForEach(pendingRenewals.prefix(4)) { prescription in
                        Button { activeEditor = .prescription(prescription) } label: { prescriptionRow(prescription) }
                            .buttonStyle(.plain)
                        rowDivider
                    }
                    ForEach(pendingPickups.prefix(4)) { pickup in
                        Button { activeEditor = .pickup(pickup) } label: { pickupRow(pickup) }
                            .buttonStyle(.plain)
                        rowDivider
                    }
                    ForEach(activeReminders.prefix(4)) { reminder in
                        Button { activeEditor = .reminder(reminder) } label: { reminderRow(reminder) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 13)
                .background(.white, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            }
        }
    }

    private var medicationContent: some View {
        VStack(alignment: .leading, spacing: 15) {
            sectionHeader("Prescriptions", subtitle: "Validity and renewals are managed separately from collection")
            actionButton("Add prescription", symbol: "plus") { activeEditor = .prescription(nil) }
            if store.healthPrescriptions.isEmpty {
                emptyCard("No prescriptions recorded", detail: "Add medication and track prescription validity and refills.")
            } else {
                VStack(spacing: 0) {
                    ForEach(store.healthPrescriptions.sorted { $0.medicationName.localizedCaseInsensitiveCompare($1.medicationName) == .orderedAscending }) { item in
                        Button { activeEditor = .prescription(item) } label: {
                            prescriptionRow(item)
                        }
                        .buttonStyle(.plain)
                        rowDivider
                    }
                }
                .padding(.horizontal, 13)
                .background(.white, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            }

            sectionHeader("Collection", subtitle: "Separate items for medication that needs to be collected")
            actionButton("Record collection", symbol: "plus") { activeEditor = .pickup(nil) }
            let allPendingPickups = store.medicationPickups
                .filter { $0.status == .planned }
                .sorted { $0.dueAt < $1.dueAt }
            if allPendingPickups.isEmpty {
                emptyCard("Nothing to collect", detail: "Planned collections will appear here.")
            } else {
                VStack(spacing: 0) {
                    ForEach(allPendingPickups) { item in
                        Button { activeEditor = .pickup(item) } label: {
                            pickupRow(item)
                        }
                        .buttonStyle(.plain)
                        rowDivider
                    }
                }
                .padding(.horizontal, 13)
                .background(.white, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            }
        }
    }

    private var informationContent: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader("Health information", subtitle: "Viktig information kopplad till varje familjemedlem")
            actionButton("Add information", symbol: "plus") { activeEditor = .information(nil) }
            if store.healthProfileInformation.isEmpty {
                emptyCard("No health information recorded", detail: "Keep allergies, intolerances and important healthcare contacts here.")
            } else {
                VStack(spacing: 0) {
                    ForEach(store.healthProfileInformation) { item in
                        Button { activeEditor = .information(item) } label: {
                            informationRow(item)
                        }
                        .buttonStyle(.plain)
                        rowDivider
                    }
                }
                .padding(.horizontal, 13)
                .background(.white, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            }
        }
    }

    private func recordsContent(types: Set<HealthRecordType>, heading: String, subtitle: String) -> some View {
        let records = store.healthRecords.filter { types.contains($0.type) }.sorted { $0.startsAt > $1.startsAt }
        return VStack(alignment: .leading, spacing: 13) {
            sectionHeader(heading, subtitle: subtitle)
            actionButton(heading == "Appointments" ? "Add appointment" : "Add follow-up", symbol: "plus") {
                activeEditor = .record(HealthRecord(
                    familyID: store.family?.id ?? UUID(),
                    memberID: store.members.first?.id ?? UUID(),
                    type: heading == "Appointments" ? .appointment : .followUp,
                    title: "", startsAt: .now
                ))
            }
            if records.isEmpty {
                emptyCard("No recorded items", detail: "Recorded items will appear here and can be opened to edit.")
            } else {
                VStack(spacing: 0) {
                    ForEach(records) { record in
                        Button { activeEditor = .record(record) } label: {
                            recordRow(record)
                        }
                        .buttonStyle(.plain)
                        rowDivider
                    }
                }
                .padding(.horizontal, 13)
                .background(.white, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            }
        }
    }

    private var privacyNote: some View {
        Label("Private entries are not shown in the shared overview. Visibility settings are saved with each entry. Individual sign-in and per-person access controls are not yet active in this local-first version.", systemImage: "lock.shield")
            .familjenScaledFont(size: 12)
            .foregroundStyle(FamiljenTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    private var addMenu: some View {
        Menu {
            Button("Appointments", systemImage: "stethoscope") {
                activeEditor = .record(HealthRecord(
                    familyID: store.family?.id ?? UUID(), memberID: store.members.first?.id ?? UUID(),
                    type: .appointment, title: "", startsAt: .now
                ))
            }
            Button("Follow-up", systemImage: "list.clipboard") {
                activeEditor = .record(HealthRecord(
                    familyID: store.family?.id ?? UUID(), memberID: store.members.first?.id ?? UUID(),
                    type: .followUp, title: "", startsAt: .now
                ))
            }
            Button("Prescriptions", systemImage: "doc.text") { activeEditor = .prescription(nil) }
            Button("Medication to collect", systemImage: "pills") { activeEditor = .pickup(nil) }
            Button("Health information", systemImage: "heart.text.square") { activeEditor = .information(nil) }
            Button("Personal reminder", systemImage: "bell.badge") { activeEditor = .reminder(nil) }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(FamiljenTheme.navy)
        }
        .accessibilityLabel("Add health item")
    }

    @ViewBuilder
    private func editor(for route: HealthEditorRoute) -> some View {
        switch route {
        case .record(let value):
            HealthRecordEditorView(store: store, record: value)
        case .prescription(let value):
            HealthPrescriptionEditorView(store: store, prescription: value)
        case .pickup(let value):
            MedicationPickupEditorView(store: store, pickup: value)
        case .information(let value):
            HealthInformationEditorView(store: store, information: value)
        case .reminder(let value):
            HealthReminderEditorView(store: store, reminder: value)
        }
    }

    private func metricCard(_ value: String, label: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: symbol).foregroundStyle(FamiljenTheme.champagneDeep)
            Text(value).familjenScaledFont(size: 24, weight: .semibold, design: .serif).foregroundStyle(FamiljenTheme.ink)
            Text(label).familjenScaledFont(size: 12, weight: .medium).foregroundStyle(FamiljenTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.white, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(FamiljenTheme.sand.opacity(0.65), lineWidth: 1))
    }

    private func sectionHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).familjenScaledFont(size: 20, weight: .semibold, design: .serif).foregroundStyle(FamiljenTheme.ink)
            Text(subtitle).familjenScaledFont(size: 13).foregroundStyle(FamiljenTheme.muted)
        }
    }

    private func actionButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .familjenScaledFont(size: 14, weight: .semibold)
                .foregroundStyle(FamiljenTheme.navy)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.white, in: Capsule())
                .overlay(Capsule().stroke(FamiljenTheme.sand, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func emptyCard(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).familjenScaledFont(size: 15, weight: .semibold).foregroundStyle(FamiljenTheme.ink)
            Text(detail).familjenScaledFont(size: 13).foregroundStyle(FamiljenTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background(.white, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private func recordRow(_ item: HealthRecord) -> some View {
        HStack(alignment: .top, spacing: 11) {
            CategoryIcon(kind: item.type == .appointment ? .healthVisit : .event, size: 38)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).familjenScaledFont(size: 15, weight: .semibold).foregroundStyle(FamiljenTheme.ink)
                Text("\(item.type.title) · \(memberName(item.memberID))")
                    .familjenScaledFont(size: 12, weight: .medium).foregroundStyle(FamiljenTheme.muted)
                Text(item.startsAt.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(Locale.current)))
                    .familjenScaledFont(size: 13, weight: .semibold).foregroundStyle(FamiljenTheme.navy)
                if let location = item.location, !location.isEmpty {
                    Text(location).familjenScaledFont(size: 12).foregroundStyle(FamiljenTheme.muted)
                }
            }
            Spacer(minLength: 0)
            visibilityLabel(item.visibility)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func prescriptionRow(_ item: HealthPrescription) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "pills.fill").font(.system(size: 20)).foregroundStyle(FamiljenTheme.champagneDeep).frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.medicationName).familjenScaledFont(size: 15, weight: .semibold).foregroundStyle(FamiljenTheme.ink)
                Text(memberName(item.memberID)).familjenScaledFont(size: 12).foregroundStyle(FamiljenTheme.muted)
                if let date = item.renewalDueAt {
                    Text("Renew: \(date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale.current)))")
                        .familjenScaledFont(size: 12, weight: .medium).foregroundStyle(FamiljenTheme.navy)
                }
                Text(String(localized: "Remaining refills:") + " \(item.remainingRepeats.map { String($0) } ?? String(localized: "Not specified"))")
                    .familjenScaledFont(size: 12).foregroundStyle(FamiljenTheme.muted)
            }
            Spacer(minLength: 0)
            Text(item.renewalStatus == .due ? "Renew" : item.renewalStatus == .requested ? "Requested" : "Prescriptions")
                .familjenScaledFont(size: 11, weight: .semibold).foregroundStyle(FamiljenTheme.navy)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func pickupRow(_ item: MedicationPickup) -> some View {
        HStack(spacing: 11) {
            Image(systemName: "bag").font(.system(size: 20)).foregroundStyle(FamiljenTheme.champagneDeep).frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.medicationName).familjenScaledFont(size: 15, weight: .semibold).foregroundStyle(FamiljenTheme.ink)
                Text("\(memberName(item.memberID)) · Collect by \(item.dueAt.formatted(.dateTime.day().month(.abbreviated).locale(Locale.current)))")
                    .familjenScaledFont(size: 12).foregroundStyle(FamiljenTheme.muted)
            }
            Spacer()
            Text(item.status == .collected ? "Collected" : "To collect")
                .familjenScaledFont(size: 11, weight: .semibold).foregroundStyle(FamiljenTheme.navy)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func informationRow(_ item: HealthProfileInformation) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: item.type == .allergy ? "allergens" : "heart.text.square")
                .font(.system(size: 20)).foregroundStyle(FamiljenTheme.champagneDeep).frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).familjenScaledFont(size: 15, weight: .semibold).foregroundStyle(FamiljenTheme.ink)
                Text("\(item.type.title) · \(memberName(item.memberID))")
                    .familjenScaledFont(size: 12).foregroundStyle(FamiljenTheme.muted)
                if let details = item.details, !details.isEmpty {
                    Text(details).familjenScaledFont(size: 12).foregroundStyle(FamiljenTheme.muted).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            visibilityLabel(item.visibility)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func reminderRow(_ item: HealthReminder) -> some View {
        HStack(spacing: 11) {
            Image(systemName: "bell").foregroundStyle(FamiljenTheme.champagneDeep).frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).familjenScaledFont(size: 14, weight: .semibold).foregroundStyle(FamiljenTheme.ink)
                Text("\(memberName(item.memberID)) · \(item.firesAt.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Locale.current)))")
                    .familjenScaledFont(size: 12).foregroundStyle(FamiljenTheme.muted)
            }
            Spacer()
        }
        .padding(.vertical, 11)
    }

    private func visibilityLabel(_ visibility: HealthVisibility) -> some View {
        Text(visibility.title)
            .familjenScaledFont(size: 10, weight: .medium)
            .foregroundStyle(FamiljenTheme.muted)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(FamiljenTheme.paper, in: Capsule())
    }

    private func memberName(_ id: UUID) -> String {
        store.members.first(where: { $0.id == id })?.displayName ?? "Unknown profile"
    }

    private var rowDivider: some View {
        Divider().overlay(FamiljenTheme.sand).padding(.leading, 49)
    }
}
