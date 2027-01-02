import SwiftUI
import UserNotifications

struct RootView: View {
    @StateObject private var store = FamilyStore.shared

    var body: some View {
        ZStack {
            FamiljenTheme.paper
                .ignoresSafeArea(.all)

            Group {
                if store.family == nil {
                    FamilyOnboardingView()
                } else {
                    FamilyTabShell()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FamiljenTheme.paper.ignoresSafeArea(.all))
        .animation(.easeInOut(duration: 0.2), value: store.family != nil)
    }
}

private struct FamilyTabShell: View {
    private enum Tab: Int, CaseIterable {
        case overview, calendar, health, birthdays, shopping, more

        var title: String {
            switch self {
            case .overview: return "Översikt"
            case .calendar: return "Kalender"
            case .health: return "Hälsa"
            case .birthdays: return "Födelsedagar"
            case .shopping: return "Inköpslista"
            case .more: return "Mer"
            }
        }

        var symbol: String {
            switch self {
            case .overview: return "house.fill"
            case .calendar: return "calendar"
            case .health: return "heart.fill"
            case .birthdays: return "gift"
            case .shopping: return "cart"
            case .more: return "ellipsis"
            }
        }
    }

    @State private var selectedTab: Tab = .overview
    @State private var navigationIDs: [Tab: UUID] = [
        .overview: UUID(), .calendar: UUID(), .health: UUID(),
        .birthdays: UUID(), .shopping: UUID(), .more: UUID()
    ]

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch selectedTab {
                case .overview:
                    DashboardView()
                        .id(navigationIDs[.overview])
                case .calendar:
                    FamilyCalendarView()
                        .id(navigationIDs[.calendar])
                case .health:
                    FamilyHealthView()
                        .id(navigationIDs[.health])
                case .birthdays:
                    FamilyBirthdaysView()
                        .id(navigationIDs[.birthdays])
                case .shopping:
                    ShoppingListView()
                        .id(navigationIDs[.shopping])
                case .more:
                    FamilyMoreView()
                        .id(navigationIDs[.more])
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            tabBar
        }
        .background(FamiljenTheme.paper.ignoresSafeArea())
        .tint(FamiljenTheme.navy)
        .onReceive(NotificationCenter.default.publisher(for: FamiljenNotificationRouter.openHealthReminder)) { _ in
            withAnimation(.easeInOut(duration: 0.16)) { selectedTab = .health }
        }
        .onReceive(NotificationCenter.default.publisher(for: FamiljenNotificationRouter.openCalendarItem)) { _ in
            withAnimation(.easeInOut(duration: 0.16)) { selectedTab = .calendar }
        }
        .task {
            UNUserNotificationCenter.current().delegate = FamiljenNotificationRouter.shared
            // A notification can arrive before FamilyTabShell subscribes to
            // NotificationCenter (for example while onboarding is visible).
            // Recover the retained route so the calendar mounts and consumes it.
            if FamiljenNotificationRouter.shared.hasPendingCalendarItemRoute {
                withAnimation(.easeInOut(duration: 0.16)) { selectedTab = .calendar }
            }
            if FamiljenNotificationRouter.shared.hasPendingHealthReminderRoute {
                withAnimation(.easeInOut(duration: 0.16)) { selectedTab = .health }
            }
            await requestNotificationPermissionOnFirstLaunch()
        }
    }

    @MainActor
    private func requestNotificationPermissionOnFirstLaunch() async {
        let key = "familjen.didAskForNotificationPermission"
        let store = FamilyStore.shared
        if !UserDefaults.standard.bool(forKey: key) {
            UserDefaults.standard.set(true, forKey: key)
            let granted = await LocalReminderScheduler.requestPermission()
            UserDefaults.standard.set(granted, forKey: "familjen.localRemindersEnabled")
        }
        guard UserDefaults.standard.bool(forKey: "familjen.localRemindersEnabled") else { return }
        await LocalReminderScheduler.schedule(
            for: store.items,
            skipping: store.skippedOccurrences,
            overrides: store.occurrenceOverrides,
            healthReminders: store.healthReminders
        )
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.rawValue) { tab in
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        // Recreate the selected tab's navigation tree. This also
                        // pops to its root when the user taps the active tab again.
                        navigationIDs[tab] = UUID()
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 23, weight: selectedTab == tab ? .semibold : .regular))
                            .frame(height: 27)
                        Text(tab.title)
                            .font(.system(size: 11, weight: selectedTab == tab ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.76)
                            .allowsTightening(true)
                    }
                    .foregroundStyle(selectedTab == tab ? FamiljenTheme.navy : FamiljenTheme.muted)
                    .frame(maxWidth: .infinity)
                    .frame(height: 66)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, 5)
        .padding(.top, 9)
        .padding(.bottom, 7)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20)
                .fill(.white)
                .shadow(color: FamiljenTheme.navy.opacity(0.09), radius: 14, x: 0, y: -4)
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(FamiljenTheme.sand.opacity(0.7))
                .frame(height: 0.7)
        }
    }
}
