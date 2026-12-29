import SwiftUI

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
            case .overview: return String(localized: "Översikt")
            case .calendar: return String(localized: "Kalender")
            case .health: return String(localized: "Hälsa")
            case .birthdays: return String(localized: "Födelsedagar")
            case .shopping: return String(localized: "Inköpslista")
            case .more: return String(localized: "Mer")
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
    @State private var overviewNavigationID = UUID()

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                NavigationSplitView {
                    List {
                        ForEach(Tab.allCases, id: \.rawValue) { tab in
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    if tab == .overview {
                                        overviewNavigationID = UUID()
                                    }
                                    selectedTab = tab
                                }
                            } label: {
                                Label(tab.title, systemImage: tab.symbol)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(
                                selectedTab == tab
                                    ? FamiljenTheme.sand.opacity(0.55)
                                    : Color.clear
                            )
                            .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
                        }
                    }
                    .listStyle(.sidebar)
                    .navigationTitle(String(localized: "Familjen"))
                    .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 260)
                } detail: {
                    selectedContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(FamiljenTheme.paper.ignoresSafeArea())
                }
            } else {
                VStack(spacing: 0) {
                    selectedContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    tabBar
                }
                .background(FamiljenTheme.paper.ignoresSafeArea())
            }
        }
        .tint(FamiljenTheme.navy)
        .onOpenURL { url in
            guard url.scheme == "familjen", url.host == "calendar" else { return }
            withAnimation(.easeInOut(duration: 0.16)) {
                selectedTab = .calendar
            }
        }
        .task {
            await requestNotificationPermissionOnFirstLaunch()
        }
    }

    @ViewBuilder
    private var selectedContent: some View {
        switch selectedTab {
        case .overview:
            DashboardView()
                .id(overviewNavigationID)
        case .calendar:
            FamilyCalendarView()
        case .health:
            FamilyHealthView()
        case .birthdays:
            FamilyBirthdaysView()
        case .shopping:
            ShoppingListView()
        case .more:
            FamilyMoreView()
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
                        if tab == .overview {
                            // Recreate the dashboard navigation stack so this tab
                            // always returns to the overview root, even when it is
                            // already selected and a detail screen is pushed.
                            overviewNavigationID = UUID()
                        }
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 23, weight: selectedTab == tab ? .semibold : .regular))
                            .frame(height: 27)
                        Text(tab.title)
                            .familjenScaledFont(size: 11, weight: selectedTab == tab ? .semibold : .medium))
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
