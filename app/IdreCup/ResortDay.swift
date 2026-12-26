import Foundation

// «Сегодня на курорте»: программа, часы и меню по дням (docs/spec-additions-resort-day-2026-12.md).
// Здесь только данные и счёт времени, без экранов: файл проверяется тестами и без Mac (app/Package.swift).

// MARK: - Ответ сервера

/// GET /v1/resorts/:resort/days.
struct ResortDaysReply: Codable, Equatable {
    struct Resort: Codable, Equatable {
        let id: String
        let name: String
    }

    let resort: Resort
    /// Откуда данные и когда их проверили: «idrefjall.se», «2026-12-26».
    let source: String?
    let checkedAt: String?
    /// Места одни на все дни, часы у каждого дня свои.
    let places: [ResortPlace]
    let days: [ResortDay]
}

/// Место с часами работы: ресторан, магазин, прокат.
struct ResortPlace: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    /// «food» или «other».
    let group: String
    /// Где это: «середина Västbacken».
    let place: String
    /// Метки карты, в карточках которых видны эти часы.
    let labels: [String]
    /// Страница, PDF или картинка с меню. nil — на сайте меню нет.
    let menu: String?

    var isFood: Bool { group == "food" }
}

/// День курорта: что будет и до скольки открыто.
struct ResortDay: Codable, Equatable {
    struct Hours: Codable, Equatable {
        /// `ResortPlace.id`.
        let id: String
        /// nil — весь день закрыто.
        let opens: String?
        /// nil — «до позднего».
        let closes: String?
        /// «перерыв 13:00–13:30».
        let note: String?
    }

    let date: String
    let program: [ResortEvent]
    let hours: [Hours]
}

/// Событие программы.
struct ResortEvent: Codable, Equatable {
    enum State {
        case upcoming, running, past
    }

    let id: String
    let title: String
    /// Название на сайте курорта.
    let original: String
    let start: String
    /// nil — на сайте указано только начало.
    let end: String?
    let place: String
    /// Метка нашей карты, к которой ведёт «На карте».
    let map: String?
    /// Возраст, артист и прочее коротко: «4–12 лет».
    let note: String?
    let price: String?
    /// Страница бронирования.
    let booking: String?
    let text: String

    /// Одно событие может идти в день дважды: отличаем по началу.
    var key: String { "\(id) \(start)" }

    /// «Askes lekplats · 4–12 лет».
    var whereLine: String { [place, note].compactMap { $0 }.joined(separator: " · ") }

    /// Конца на сайте нет — считаем, что событие идёт час.
    static let usualMinutes = 60

    func state(on day: String, at now: ResortClock) -> State {
        if day != now.day { return day > now.day ? .upcoming : .past }
        let begins = ResortClock.minutes(start)
        let ends = end.map { ResortClock.end($0, after: begins) } ?? begins + Self.usualMinutes
        if now.minute < begins { return .upcoming }
        return now.minute < ends ? .running : .past
    }
}

// MARK: - Время

/// День и минута по часам курорта, какой бы пояс ни стоял на телефоне.
struct ResortClock: Equatable {
    /// «2027-01-19».
    let day: String
    /// Минуты от полуночи.
    let minute: Int

    /// «17:00» → 1020.
    static func minutes(_ clock: String) -> Int {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : 0
    }

    /// Конец в минутах того же дня: «02:00» после начала в 22:00 — это уже ночь.
    static func end(_ clock: String, after begins: Int) -> Int {
        let ends = minutes(clock)
        return ends > begins ? ends : ends + 1_440
    }

    /// «09:30» → «9:30».
    static func short(_ clock: String) -> String {
        clock.hasPrefix("0") && clock.count == 5 ? String(clock.dropFirst()) : clock
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// Даты считаем в UTC: перевод часов на них не действует.
    private static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func shift(_ day: String, by days: Int) -> String {
        guard let from = date(day), let to = calendar.date(byAdding: .day, value: days, to: from) else { return day }
        let parts = calendar.dateComponents([.year, .month, .day], from: to)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// «вт».
    static func weekday(_ day: String) -> String {
        guard let date = date(day) else { return "" }
        return ["вс", "пн", "вт", "ср", "чт", "пт", "сб"][calendar.component(.weekday, from: date) - 1]
    }

    /// Число месяца: «19».
    static func number(_ day: String) -> String {
        Int(day.suffix(2)).map(String.init) ?? ""
    }
}

// MARK: - Часы места

/// Часы места в выбранный день готовыми словами.
struct ResortHoursLine: Equatable, Identifiable {
    enum State: Int {
        case open, later, closed
    }

    let place: ResortPlace
    let state: State
    /// «до 21:00», «с 17:00», «закрыто».
    let main: String
    /// «с 11:00», «до 23:00», «завтра с 17:00».
    let second: String?
    /// «11:00–21:00», «с 17:00 до позднего».
    let span: String?
    /// Отступление от обычных часов: «перерыв 13:00–13:30».
    let note: String?

    var id: String { place.id }

    /// Для карточки места на карте: «открыто до 18:00», «откроется в 17:00», «закрыто».
    var status: String {
        switch state {
        case .open: return "открыто \(main)"
        case .later: return "откроется \(main.replacingOccurrences(of: "с ", with: "в "))"
        case .closed: return main
        }
    }
}

// MARK: - Книга дней

/// Дни курорта на телефоне: приходят кусками (ближайшая неделя, дни кубка) и открываются без связи.
struct ResortDayBook: Codable, Equatable {
    /// Карточка «Главной».
    enum Card: Equatable {
        case today([ResortEvent], more: Int)
        case tomorrow([ResortEvent], more: Int)
        /// Событий нет ни сегодня, ни завтра: остаётся строка с часами и телефонами.
        case quiet
    }

    /// Сколько событий помещается в карточке.
    static let cardRows = 3
    /// Сколько дней в полоске листа.
    static let stripDays = 7

    private(set) var resort: ResortDaysReply.Resort
    private(set) var source: String?
    private(set) var checkedAt: String?
    private(set) var places: [ResortPlace]
    private var days: [String: ResortDay] = [:]

    init(_ reply: ResortDaysReply) {
        resort = reply.resort
        source = reply.source
        checkedAt = reply.checkedAt
        places = reply.places
        for day in reply.days { days[day.date] = day }
    }

    /// Свежий ответ на `count` дней с `from`. Дни из этого промежутка, которых в ответе нет, пропадают: курорт закрылся.
    mutating func take(_ reply: ResortDaysReply, from: String, count: Int) {
        resort = reply.resort
        source = reply.source
        checkedAt = reply.checkedAt
        places = reply.places
        for step in 0..<count { days[ResortClock.shift(from, by: step)] = nil }
        for day in reply.days { days[day.date] = day }
    }

    /// Прошедшие дни больше не нужны.
    mutating func forget(before day: String) {
        days = days.filter { $0.key >= day }
    }

    func has(_ day: String) -> Bool { days[day] != nil }

    func program(on day: String) -> [ResortEvent] { days[day]?.program ?? [] }

    /// Дни полоски: неделя с `from`, без дней, о которых ничего не известно.
    func week(from: String) -> [String] {
        (0..<Self.stripDays).map { ResortClock.shift(from, by: $0) }.filter(has)
    }

    // MARK: Главная

    /// nil — на эти дни данных нет, карточки тоже.
    func card(at now: ResortClock) -> Card? {
        let tomorrow = ResortClock.shift(now.day, by: 1)
        guard has(now.day) || has(tomorrow) else { return nil }
        let left = program(on: now.day).filter { $0.state(on: now.day, at: now) != .past }
        if !left.isEmpty { return .today(Array(left.prefix(Self.cardRows)), more: max(0, left.count - Self.cardRows)) }
        let next = program(on: tomorrow)
        if !next.isEmpty { return .tomorrow(Array(next.prefix(Self.cardRows)), more: max(0, next.count - Self.cardRows)) }
        return .quiet
    }

    /// Ближайшее событие, до которого меньше часа, и сколько минут осталось.
    func soon(at now: ResortClock) -> (event: ResortEvent, minutes: Int)? {
        for event in program(on: now.day) {
            let left = ResortClock.minutes(event.start) - now.minute
            if left > 0, left < 60 { return (event, left) }
        }
        return nil
    }

    // MARK: Часы

    /// Часы группы: открытые, потом те, что ещё откроются, внизу закрытые.
    func hours(food: Bool, on day: String, at now: ResortClock) -> [ResortHoursLine] {
        let lines = places.filter { $0.isFood == food }.compactMap { line($0, on: day, at: now) }
        let opening = lines.filter { $0.state == .later }
            .enumerated()
            .sorted { (opens($0.element, on: day), $0.offset) < (opens($1.element, on: day), $1.offset) }
            .map(\.element)
        return lines.filter { $0.state == .open } + opening + lines.filter { $0.state == .closed }
    }

    /// Часы на сегодня для метки карты.
    func hours(label: String, at now: ResortClock) -> ResortHoursLine? {
        places.first { $0.labels.contains(label) }.flatMap { line($0, on: now.day, at: now) }
    }

    func hours(place id: String, at now: ResortClock) -> ResortHoursLine? {
        places.first { $0.id == id }.flatMap { line($0, on: now.day, at: now) }
    }

    private func hours(_ place: ResortPlace, on day: String) -> ResortDay.Hours? {
        days[day]?.hours.first { $0.id == place.id }
    }

    private func opens(_ line: ResortHoursLine, on day: String) -> Int {
        hours(line.place, on: day)?.opens.map(ResortClock.minutes) ?? 0
    }

    private func line(_ place: ResortPlace, on day: String, at now: ResortClock) -> ResortHoursLine? {
        guard let hours = hours(place, on: day) else { return nil }
        guard let opens = hours.opens else { return closed(place, on: day, at: now) }
        let begins = ResortClock.minutes(opens)
        let from = "с \(ResortClock.short(opens))"
        let until = hours.closes.map { "до \(ResortClock.short($0))" } ?? "до позднего"
        let span = hours.closes.map { "\(ResortClock.short(opens))–\(ResortClock.short($0))" } ?? "\(from) \(until)"
        // Про другой день «открыто» не говорим: только с какого и до какого часа.
        if day != now.day || now.minute < begins {
            return ResortHoursLine(place: place, state: .later, main: from, second: until, span: span, note: hours.note)
        }
        if let closes = hours.closes, now.minute >= ResortClock.end(closes, after: begins) {
            return closed(place, on: day, at: now)
        }
        return ResortHoursLine(place: place, state: .open, main: until, second: from, span: span, note: hours.note)
    }

    private func closed(_ place: ResortPlace, on day: String, at now: ResortClock) -> ResortHoursLine {
        ResortHoursLine(
            place: place, state: .closed, main: "закрыто",
            second: day == now.day ? reopening(place, after: day) : nil, span: nil, note: nil
        )
    }

    /// «завтра с 17:00», «вт с 17:00». День без данных обрывает поиск: что там, неизвестно.
    private func reopening(_ place: ResortPlace, after day: String) -> String? {
        // Через неделю тот же день недели: «вт с 17:00» во вторник поняли бы неверно.
        for step in 1..<7 {
            let date = ResortClock.shift(day, by: step)
            guard let hours = hours(place, on: date) else { return nil }
            guard let opens = hours.opens else { continue }
            return "\(step == 1 ? "завтра" : ResortClock.weekday(date)) с \(ResortClock.short(opens))"
        }
        return nil
    }
}

// MARK: - Помощь

/// Куда звонить на Idre Fjäll. Лежит в приложении: открывается без связи и без сервера.
enum ResortHelp {
    struct Phone: Equatable {
        /// Как набрать: «+4625341253», «112».
        let number: String
        /// Как написать: «0253-412 53».
        let text: String
    }

    /// Когда номера сверяли с сайтом курорта.
    static let checkedAt = "2026-12-26"

    static let emergency = Phone(number: "112", text: "112")
    static let nurse = Phone(number: "1177", text: "1177")
    static let clinic = Phone(number: "+46253498700", text: "0253-49 87 00")
    static let reception = Phone(number: "+4625341253", text: "0253-412 53")
    private static let stugservice = Phone(number: "+4625341314", text: "0253-413 14")
    private static let onCall = Phone(number: "+46705321963", text: "070-532 19 63")

    /// Помощь с домиком: Stugservice отвечает с 8 до 21 с перерывом на обед, ночью — дежурный, только в срочных случаях.
    static func cabin(minute: Int) -> (phone: Phone, caption: String) {
        switch minute {
        case 12 * 60..<13 * 60: return (stugservice, "Stugservice \(stugservice.text) · обед до 13:00")
        case 8 * 60..<21 * 60: return (stugservice, "Stugservice \(stugservice.text) · до 21:00")
        default: return (onCall, "\(onCall.text) · ночью, только срочное")
        }
    }

    /// Координаты для диспетчера 112: «61,8906 · 12,8546».
    static func coordinates(lat: Double, lon: Double) -> String {
        [lat, lon].map { String(format: "%.4f", $0).replacingOccurrences(of: ".", with: ",") }.joined(separator: " · ")
    }
}
