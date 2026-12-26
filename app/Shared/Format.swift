import Foundation

/// Числа и даты так, как их пишут по-русски: «78,4», «4 260», «воскресенье · 15 ноября».
enum Format {
    static let russian = Locale(identifier: "ru_RU")

    /// Номер трассы для людей. У Idre Himmelfjäll в данных номер = 100 + номер с его карты: показываем «H6».
    static func trail(_ number: Int) -> String {
        number > 100 ? "H\(number - 100)" : String(number)
    }

    /// Скорость в км/ч из м/с, один знак после запятой.
    static func kmh(_ metersPerSecond: Double) -> String {
        (metersPerSecond * 3.6).formatted(.number.precision(.fractionLength(1)).locale(russian))
    }

    static func meters(_ value: Double) -> String {
        Int(value.rounded()).formatted(.number.locale(russian))
    }

    /// Целое число с пробелом между тысячами: «1 461».
    static func count(_ value: Int) -> String {
        value.formatted(.number.locale(russian))
    }

    static func km(_ meters: Double) -> String {
        (meters / 1000).formatted(.number.precision(.fractionLength(1)).locale(russian))
    }

    static func clock(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(russian))
    }

    /// «1:42» или «2 ч 05 мин».
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded()), 0)
        if total >= 3600 {
            return String(format: "%d ч %02d мин", total / 3600, total % 3600 / 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Разница времени словами: «8 с», «1 мин 12 с».
    static func seconds(_ value: Double) -> String {
        let total = Int(value.rounded())
        guard total >= 60 else { return "\(total) с" }
        return total % 60 == 0 ? "\(total / 60) мин" : "\(total / 60) мин \(total % 60) с"
    }

    /// Разница на трассе с десятыми: «6,8 с»; от минуты — «1:12,4».
    static func gap(_ seconds: Double) -> String {
        guard seconds < 59.95 else { return lap(seconds) }
        return seconds.formatted(.number.precision(.fractionLength(1)).locale(russian)) + " с"
    }

    /// Длительность словами: «41 мин», «2 ч 05 мин».
    static func span(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? String(format: "%d ч %02d мин", minutes / 60, minutes % 60) : "\(minutes) мин"
    }

    /// Время на трассе: «1:23,4».
    static func lap(_ seconds: Double) -> String {
        let tenths = Int((seconds * 10).rounded())
        return String(format: "%d:%02d,%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }

    /// «воскресенье · 15 ноября».
    static func day(_ date: Date) -> String {
        let weekday = date.formatted(.dateTime.weekday(.wide).locale(russian))
        let number = date.formatted(.dateTime.day().month(.wide).locale(russian))
        return "\(weekday) · \(number)"
    }

    /// Температура с настоящим минусом: «−12», «0», «3».
    static func degrees(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return rounded < 0 ? "−\(-rounded)" : String(rounded)
    }

    /// Час по Стокгольму из «2026-11-16T13:00:00Z»: «14».
    static func hour(_ iso: String) -> String {
        guard let date = ISO8601DateFormatter().date(from: iso) else { return "" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return String(calendar.component(.hour, from: date))
    }

    /// «15 ноября» из «2026-11-15».
    static func date(_ iso: String) -> String {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: iso) else { return iso }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return date.formatted(Date.FormatStyle(date: .omitted, time: .omitted, locale: russian, calendar: calendar, timeZone: calendar.timeZone).day().month(.wide))
    }

    /// Дни от и до: «18–24 января», «28 декабря – 3 января»; один день — «18 января».
    static func dates(_ from: String, _ to: String) -> String {
        guard from != to else { return date(from) }
        if from.prefix(7) == to.prefix(7), let first = Int(from.suffix(2)) { return "\(first)–\(date(to))" }
        return "\(date(from)) – \(date(to))"
    }

    /// Слово по числу: plural(3, "спуск", "спуска", "спусков") = «спуска».
    static func plural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        let tens = count % 100
        let ones = count % 10
        if ones == 1 && tens != 11 { return one }
        if (2...4).contains(ones) && !(12...14).contains(tens) { return few }
        return many
    }
}
