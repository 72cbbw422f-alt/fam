import SwiftUI
import WidgetKit

private struct CalendarWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: CalendarWidgetSnapshot?
}

private struct CalendarWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> CalendarWidgetEntry {
        CalendarWidgetEntry(date: .now, snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (CalendarWidgetEntry) -> Void) {
        completion(CalendarWidgetEntry(date: .now, snapshot: loadSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CalendarWidgetEntry>) -> Void) {
        let entry = CalendarWidgetEntry(date: .now, snapshot: loadSnapshot())
        let refresh = Calendar.current.date(byAdding: .minute, value: 30, to: .now) ?? .now.addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }

    private func loadSnapshot() -> CalendarWidgetSnapshot? {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: CalendarWidgetSnapshot.appGroupIdentifier
        ) else { return nil }
        let url = container.appendingPathComponent(CalendarWidgetSnapshot.fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CalendarWidgetSnapshot.self, from: data)
    }
}

private struct CalendarFamilyWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CalendarWidgetEntry
    private let navy = Color(red: 0.12, green: 0.17, blue: 0.25)
    private let sand = Color(red: 0.91, green: 0.87, blue: 0.79)

    var body: some View {
        Group {
            if let snapshot = entry.snapshot { content(snapshot) }
            else { emptySetup }
        }
        .containerBackground(sand, for: .widget)
        .widgetURL(URL(string: "familjen://calendar"))
    }

    @ViewBuilder private func content(_ snapshot: CalendarWidgetSnapshot) -> some View {
        switch family {
        case .systemSmall: small(snapshot)
        case .systemLarge: large(snapshot)
        default: medium(snapshot)
        }
    }

    private func small(_ snapshot: CalendarWidgetSnapshot) -> some View {
        let todayEvent = snapshot.todayEvents.first
        let displayedEvent = todayEvent ?? snapshot.upcomingEvents.first
        return VStack(alignment: .leading, spacing: 8) {
            header(todayEvent == nil && displayedEvent != nil ? String(localized: "NÄSTA") : String(localized: "IDAG"))
            Text(Date.now.formatted(.dateTime.locale(Locale.current).day().month(.abbreviated)))
                .font(.system(size: 25, weight: .semibold, design: .rounded)).foregroundStyle(navy)
            Spacer(minLength: 0)
            if let next = displayedEvent { eventLine(next, compact: true) }
            else { Text(String(localized: "Inget planerat ännu")).font(.subheadline).foregroundStyle(navy.opacity(0.7)) }
        }.padding(4)
    }

    private func medium(_ snapshot: CalendarWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header(snapshot.familyName?.uppercased() ?? String(localized: "FAMILJEN"))
            HStack(alignment: .top, spacing: 14) {
                dayColumn(title: String(localized: "IDAG"), events: snapshot.todayEvents)
                Rectangle().fill(navy.opacity(0.14)).frame(width: 1)
                dayColumn(title: String(localized: "IMORGON"), events: snapshot.tomorrowEvents)
            }
        }.padding(4)
    }

    private func large(_ snapshot: CalendarWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            header(snapshot.familyName?.uppercased() ?? String(localized: "FAMILJEN"))
            Text(String(localized: "Kommande")).font(.system(size: 22, weight: .semibold, design: .rounded)).foregroundStyle(navy)
            if snapshot.upcomingEvents.isEmpty {
                Spacer()
                Text(String(localized: "Kalendern är fri. Njut av dagen!")).font(.subheadline).foregroundStyle(navy.opacity(0.7))
                Spacer()
            } else {
                ForEach(Array(snapshot.upcomingEvents.prefix(7))) { event in
                    eventLine(event, compact: false)
                    if event.id != snapshot.upcomingEvents.prefix(7).last?.id { Divider().overlay(navy.opacity(0.12)) }
                }
                Spacer(minLength: 0)
            }
        }.padding(4)
    }

    private func dayColumn(title: String, events: [CalendarWidgetEvent]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.caption.weight(.bold)).tracking(1).foregroundStyle(navy.opacity(0.65))
            if events.isEmpty {
                Text(String(localized: "Inget planerat")).font(.caption).foregroundStyle(navy.opacity(0.6))
            } else {
                ForEach(Array(events.prefix(3))) { event in eventLine(event, compact: true) }
                if events.count > 3 {
                    Text(String.localizedStringWithFormat(NSLocalizedString("+%d till", comment: "Additional events in calendar widget"), events.count - 3)).font(.caption2.weight(.medium)).foregroundStyle(navy.opacity(0.6))
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func eventLine(_ event: CalendarWidgetEvent, compact: Bool) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: event.symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(navy).frame(width: 17)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .foregroundStyle(navy).lineLimit(1)
                    .privacySensitive()
                Text("\(event.startsAt.formatted(.dateTime.locale(Locale.current).hour().minute())) · \(event.participantLabel)")
                    .font(.system(size: 10)).foregroundStyle(navy.opacity(0.68)).lineLimit(1)
                    .privacySensitive()
            }
        }
    }

    private func header(_ title: String) -> some View {
        HStack {
            Text(title).font(.system(size: 10, weight: .bold)).tracking(1.4).foregroundStyle(navy.opacity(0.65))
            Spacer()
            Image(systemName: "calendar").font(.system(size: 13, weight: .semibold)).foregroundStyle(navy.opacity(0.7))
        }
    }

    private var emptySetup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "calendar").font(.title2).foregroundStyle(navy)
            Text(String(localized: "Familjens kalender")).font(.headline).foregroundStyle(navy)
            Text(String(localized: "Öppna appen för att uppdatera widgeten.")).font(.caption).foregroundStyle(navy.opacity(0.7))
        }.padding(4)
    }
}

@main
struct CalendarFamilyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FamiljenCalendarWidget", provider: CalendarWidgetProvider()) { entry in
            CalendarFamilyWidgetView(entry: entry)
        }
        .configurationDisplayName("Familjens kalender")
        .description("Se dagens och familjens kommande händelser.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
