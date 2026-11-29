import Foundation
import Vision

struct AppointmentImageReadResult {
    let text: String
    let title: String?
    let date: Date?
    let location: String?
    let isHealthVisit: Bool
    let member: FamilyMember?
}

enum AppointmentImageReader {
    static func read(data: Data, familyMembers: [FamilyMember]) async throws -> AppointmentImageReadResult {
        let text = try recognizeText(inImageData: data)
        return try parseRecognizedText(text, familyMembers: familyMembers)
    }

    private static func recognizeText(inImageData data: Data) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["sv-SE", "en-US"]
        let handler = VNImageRequestHandler(data: data)
        try handler.perform([request])
        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    // Kept separate from Vision so the extraction rules can be regression-tested
    // without image fixtures or a device camera/photo library.
    static func parseRecognizedText(_ text: String, familyMembers: [FamilyMember]) throws -> AppointmentImageReadResult {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ReaderError.noText
        }

        let lower = text.lowercased()
        let healthTerms = ["läkare", "läkar", "tandläk", "folktandvård", "vårdcentral", "sjukhus", "mottagning", "bvc", "specialist"]
        let isHealthVisit = healthTerms.contains { lower.contains($0) }
        let title: String?
        if lower.contains("tandläk") || lower.contains("folktandvård") {
            title = "Tandläkare"
        } else if lower.contains("vårdcentral") || lower.contains("läkare") || lower.contains("läkarbesök") {
            title = "Läkarbesök"
        } else if lower.contains("bvc") {
            title = "BVC"
        } else if lower.contains("sjukhus") || lower.contains("mottagning") {
            title = "Vårdbesök"
        } else {
            title = nil
        }

        let member = familyMembers.first {
            lower.range(of: $0.displayName.lowercased(), options: .caseInsensitive) != nil
        }
        return AppointmentImageReadResult(
            text: text,
            title: title,
            date: parseDate(in: text),
            location: parseLocation(in: text),
            isHealthVisit: isHealthVisit,
            member: member
        )
    }

    private static func parseLocation(in text: String) -> String? {
        let labels = #"(?i)^(?:plats|adress|besöksadress|mottagning|location)\s*[:：-]\s*(.+?)\s*$"#
        for line in text.components(separatedBy: .newlines) {
            guard let match = firstMatch(labels, in: line),
                  let value = Range(match.range(at: 1), in: line) else { continue }
            let candidate = String(line[value]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !candidate.isEmpty, candidate.count <= 160 else { continue }
            return candidate
        }
        return nil
    }

    private static func parseDate(in text: String) -> Date? {
        let datePatterns = [
            (#"(?<!\\d)(\\d{1,2})[./-](\\d{1,2})[./-](\\d{4})(?!\\d)"#, false),
            (#"(?<!\\d)(\\d{4})-(\\d{1,2})-(\\d{1,2})(?!\\d)"#, true)
        ]
        var candidates: [DateComponents] = []
        for (pattern, isISO) in datePatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) where match.numberOfRanges == 4 {
                guard let first = Int(capture(match, 1, in: text)),
                      let second = Int(capture(match, 2, in: text)),
                      let third = Int(capture(match, 3, in: text)) else { continue }
                candidates.append(isISO
                    ? DateComponents(year: first, month: second, day: third)
                    : DateComponents(year: third, month: second, day: first))
            }
        }

        let monthNames = "(januari|februari|mars|april|maj|juni|juli|augusti|september|oktober|november|december)"
        let monthPattern = #"(?i)(?<!\\d)(\\d{1,2})\\s+"# + monthNames + #"(?:\\s+(\\d{4}))?"#
        if let regex = try? NSRegularExpression(pattern: monthPattern) {
            let range = NSRange(text.startIndex..., in: text)
            let months = ["januari": 1, "februari": 2, "mars": 3, "april": 4, "maj": 5, "juni": 6,
                          "juli": 7, "augusti": 8, "september": 9, "oktober": 10, "november": 11, "december": 12]
            let currentYear = Calendar.current.component(.year, from: .now)
            for match in regex.matches(in: text, range: range) {
                guard let day = Int(capture(match, 1, in: text)),
                      let month = months[capture(match, 2, in: text).lowercased()] else { continue }
                let year = Int(capture(match, 3, in: text)) ?? currentYear
                candidates.append(DateComponents(year: year, month: month, day: day))
            }
        }

        // Only suggest a date when an explicit clock time is also present.
        // Require a colon so a Swedish date such as 17.12.2026 is never a time.
        guard let timeMatch = firstMatch(#"(?<![\\d.])([01]?\\d|2[0-3]):([0-5]\\d)(?!\\d)"#, in: text),
              let hour = Int(capture(timeMatch, 1, in: text)),
              let minute = Int(capture(timeMatch, 2, in: text)) else { return nil }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        for var components in candidates {
            guard let year = components.year, let month = components.month, let day = components.day,
                  (1...12).contains(month), (1...31).contains(day) else { continue }
            components.hour = hour
            components.minute = minute
            components.second = 0
            guard let date = calendar.date(from: components) else { continue }
            let check = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            guard check.year == year, check.month == month, check.day == day,
                  check.hour == hour, check.minute == minute else { continue }
            return date
        }
        return nil
    }

    private static func firstMatch(_ pattern: String, in text: String) -> NSTextCheckingResult? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    }

    private static func capture(_ match: NSTextCheckingResult, _ index: Int, in text: String) -> String {
        guard index < match.numberOfRanges, let range = Range(match.range(at: index), in: text) else { return "" }
        return String(text[range])
    }

    enum ReaderError: Error {
        case noText
        case invalidDocument
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
