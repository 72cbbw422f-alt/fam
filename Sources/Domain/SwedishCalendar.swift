import Foundation

/// Calendar conventions used throughout Familjen's Swedish date and week views.
enum SwedishCalendar {
    static let locale = Locale(identifier: "sv_SE")

    static func make(timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2 // Monday
        calendar.minimumDaysInFirstWeek = 4 // ISO 8601 week numbering
        return calendar
    }
}
