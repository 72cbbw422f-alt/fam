import SwiftUI
import UIKit

/// A photographic seasonal hero. All imagery is bundled in the asset catalog,
/// so the banner is immediate and works offline.
struct SeasonalFamilyHero: View {
    let familyName: String

    @Environment(\.scenePhase) private var scenePhase
    @State private var currentDate = Date.now

    private var scene: SeasonalScene {
        SeasonalSceneResolver.scene(for: currentDate)
    }

    private var sceneTitle: String {
        if Calendar.current.component(.month, from: currentDate) == 1,
           Calendar.current.component(.day, from: currentDate) == 1 {
            return "Gott nytt år"
        }

        switch scene {
        case .advent: return "Vi tänder ett ljus i advent"
        case .lucia: return "Ljus i vintermörkret"
        case .christmas: return "En riktigt god jul"
        case .easter: return "En fin påsk tillsammans"
        case .midsummer: return "Glad midsommar"
        case .winter: return "Värme i vintertid"
        case .spring: return "Ljuset är på väg tillbaka"
        case .summer: return "Tid för ljusa dagar"
        case .autumn: return "En plats för allt som hör er till"
        }
    }

    private var imageName: String {
        switch scene {
        case .advent: return "SeasonalAdvent"
        case .lucia: return "SeasonalLucia"
        case .christmas: return "SeasonalChristmas"
        case .easter: return "SeasonalEaster"
        case .winter: return "SeasonalWinter"
        case .spring: return "SeasonalSpring"
        case .midsummer: return "SeasonalMidsummer"
        case .summer: return "SeasonalSummer"
        case .autumn: return "SeasonalAutumn"
        }
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { proxy in
                Image(imageName)
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .accessibilityHidden(true)
            }

            // Keep the text readable without turning the photograph into a graphic.
            LinearGradient(
                stops: [
                    .init(color: Color(red: 0.06, green: 0.11, blue: 0.17).opacity(0.78), location: 0),
                    .init(color: Color(red: 0.06, green: 0.11, blue: 0.17).opacity(0.40), location: 0.48),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(currentDate.formatted(
                        .dateTime.weekday(.wide).day().month(.wide)
                            .locale(Locale(identifier: "sv_SE"))
                    ).capitalized)
                    Text("·").foregroundStyle(.white.opacity(0.7))
                    Text("v. \(Calendar(identifier: .iso8601).component(.weekOfYear, from: currentDate))")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))

                Text(familyName)
                    .font(.system(size: 29, weight: .semibold, design: .serif))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(sceneTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.96))
                    .lineLimit(1)
            }
            .padding(19)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 174)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(.white.opacity(0.35), lineWidth: 1)
        }
        .shadow(color: FamiljenTheme.navy.opacity(0.10), radius: 13, x: 0, y: 7)
        .accessibilityElement(children: .combine)
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            refreshSeasonalDate()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            refreshSeasonalDate()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshSeasonalDate() }
        }
    }

    private func refreshSeasonalDate() {
        currentDate = .now
    }
}

enum SeasonalScene: Equatable {
    case autumn, advent, lucia, christmas, easter, winter, spring, midsummer, summer
}

enum SeasonalSceneResolver {
    static func scene(for date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> SeasonalScene {
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let year = calendar.component(.year, from: date)
        let today = calendar.startOfDay(for: date)

        let firstAdvent = calendar.startOfDay(
            for: firstSundayOnOrAfterNovember27(year: year, calendar: calendar)
        )
        let christmasEve = makeDate(year: year, month: 12, day: 24, calendar: calendar) ?? firstAdvent

        if month == 12 && day == 13 { return .lucia }
        if today >= firstAdvent && today < christmasEve { return .advent }
        if (month == 12 && day >= 24) || (month == 1 && day <= 6) { return .christmas }

        if let easter = easterSunday(year: year, calendar: calendar),
           let start = calendar.date(byAdding: .day, value: -3, to: easter),
           let end = calendar.date(byAdding: .day, value: 1, to: easter),
           today >= calendar.startOfDay(for: start),
           today <= calendar.startOfDay(for: end) {
            return .easter
        }

        if let midsummerFriday = midsummerFriday(year: year, calendar: calendar),
           let sunday = calendar.date(byAdding: .day, value: 2, to: midsummerFriday),
           today >= calendar.startOfDay(for: midsummerFriday),
           today <= calendar.startOfDay(for: sunday) {
            return .midsummer
        }

        switch month {
        case 11, 12, 1, 2: return .winter
        case 3, 4, 5: return .spring
        case 6, 7, 8: return .summer
        default: return .autumn
        }
    }

    static func adventLitCount(for date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> Int {
        let year = calendar.component(.year, from: date)
        let first = calendar.startOfDay(
            for: firstSundayOnOrAfterNovember27(year: year, calendar: calendar)
        )
        let today = calendar.startOfDay(for: date)
        guard today >= first else { return 0 }
        let days = calendar.dateComponents([.day], from: first, to: today).day ?? 0
        return min(4, max(1, days / 7 + 1))
    }

    static func midsummerFriday(year: Int, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        guard let june19 = makeDate(year: year, month: 6, day: 19, calendar: calendar) else { return nil }
        let weekday = calendar.component(.weekday, from: june19)
        let daysUntilFriday = (6 - weekday + 7) % 7
        return calendar.date(byAdding: .day, value: daysUntilFriday, to: june19)
    }

    /// Gregorian computus: returns Easter Sunday in the supplied calendar.
    static func easterSunday(year: Int, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = ((h + l - 7 * m + 114) % 31) + 1
        return makeDate(year: year, month: month, day: day, calendar: calendar)
    }

    private static func firstSundayOnOrAfterNovember27(year: Int, calendar: Calendar) -> Date {
        let start = makeDate(year: year, month: 11, day: 27, calendar: calendar) ?? .now
        let weekday = calendar.component(.weekday, from: start)
        let daysUntilSunday = (8 - weekday) % 7
        return calendar.date(byAdding: .day, value: daysUntilSunday, to: start) ?? start
    }

    private static func makeDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        return calendar.date(from: components)
    }
}
