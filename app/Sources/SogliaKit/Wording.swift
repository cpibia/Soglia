import Foundation

/// User-facing wording shared by the app, the CLI and the daemon's events,
/// so every place describes a state the same way.
public extension ChargeState {
    var title: String {
        switch self {
        case .charging: "In carica"
        case .holding: "Al limite"
        case .discharging: "In scarica verso il limite"
        case .heatPaused: "Ricarica in pausa per il calore"
        case .toppingUp: "Ricarica al 100%"
        case .onBattery: "A batteria"
        }
    }
}

public enum Wording {
    public static let italian = Locale(identifier: "it_IT")

    public static func temperature(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(italian)) + " °C"
    }

    /// "al 50%", "all'80%"; "il 50%", "l'8%". Italian elides the article before
    /// numbers read with a leading vowel: uno, otto, undici, ottanta.
    public static func percent(_ value: Int, after preposition: String) -> String {
        let readWithVowel = value == 1 || value == 8 || value == 11 || (80...89).contains(value)
        guard readWithVowel else { return "\(preposition) \(value)%" }
        let elided = preposition == "il" ? "l'" : preposition + "l'"
        return "\(elided)\(value)%"
    }

    public static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    /// "1 h 20 min", "35 min".
    public static func duration(minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }

    public static func watts(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(italian)) + " W"
    }

    /// "Ultimo ciclo 27 nov · 2 giorni fa". Nil when the day cannot be read.
    public static func lastCycle(day: String, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let date = parse(day: day, calendar: calendar) else { return nil }
        let days = calendar.dateComponents([.day], from: date, to: calendar.startOfDay(for: now)).day ?? 0
        let age = switch days {
        case ...0: "oggi"
        case 1: "ieri"
        default: "\(days) giorni fa"
        }
        return "Ultimo ciclo \(shortDate(date, calendar: calendar)) · \(age)"
    }

    /// "Nessun ciclo dal 28 nov": the count has not moved since recording began.
    public static func noCycleSince(day: String, calendar: Calendar = .current) -> String? {
        guard let date = parse(day: day, calendar: calendar) else { return nil }
        return "Nessun ciclo dal \(shortDate(date, calendar: calendar))"
    }

    private static func parse(day: String, calendar: Calendar) -> Date? {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = calendar
        parser.timeZone = calendar.timeZone
        parser.dateFormat = "yyyy-MM-dd"
        return parser.date(from: day)
    }

    private static func shortDate(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = italian
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("d MMM")
        return formatter.string(from: date).replacingOccurrences(of: ".", with: "")
    }
}
