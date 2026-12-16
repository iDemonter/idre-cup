import Foundation
import SwiftUI

/// Работает ли трасса или лифт сегодня. «Нет данных» — курорт об этом не пишет: это не то же самое, что «закрыто».
enum OpenState {
    case open, closed, unknown

    init(_ raw: String?) {
        switch raw {
        case "open": self = .open
        case "closed": self = .closed
        default: self = .unknown
        }
    }
}

/// Что из нарисованного на карте сегодня закрыто или открыто: список курорта, сопоставленный с линиями карты.
/// Трассы — по номеру, а где его нет, по имени; лифты — по букве, потом по имени.
struct SlopeStatus: Equatable {
    /// Только известное: id линии → открыта ли.
    private(set) var pistes: [Int: OpenState] = [:]
    private(set) var lifts: [Int: OpenState] = [:]

    static let unknown = SlopeStatus()

    init() {}

    init(data: PisteData, status: ConditionsReply.Status?) {
        guard let status else { return }
        var byRef: [String: OpenState] = [:]
        var byName: [String: OpenState] = [:]
        for item in status.pisteList ?? [] {
            let state = OpenState(item.status)
            guard state != .unknown else { continue }
            if let ref = item.ref { byRef[Self.key(ref)] = state }
            if let name = item.name { byName[Self.key(name)] = state }
        }
        // Сайт Idre Fjäll про соседний Himmelfjäll не пишет: его трассы остаются «нет данных».
        for piste in data.pistes where piste.resort != "himmel" {
            let number = piste.display ?? piste.number.map { String($0) }
            if let state = number.flatMap({ byRef[Self.key($0)] }) ?? piste.name.flatMap({ byName[Self.key($0)] }) {
                pistes[piste.id] = state
            }
        }

        var liftByCode: [String: OpenState] = [:]
        var liftByName: [String: OpenState] = [:]
        for item in status.liftList ?? [] {
            let state = OpenState(item.status)
            guard state != .unknown else { continue }
            liftByCode[Self.key(item.code)] = state
            liftByName[Self.key(item.name)] = state
        }
        for lift in data.lifts {
            if let state = lift.code.flatMap({ liftByCode[Self.key($0)] }) ?? lift.name.flatMap({ liftByName[Self.key($0)] }) {
                lifts[lift.id] = state
            }
        }
    }

    func state(of piste: Piste) -> OpenState { pistes[piste.id] ?? .unknown }
    func state(of lift: Lift) -> OpenState { lifts[lift.id] ?? .unknown }

    /// «Nord 6:an» и «NORD 6:AN» — одно и то же: только буквы и цифры, без регистра.
    private static func key(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}

/// «открыта», «закрыта» или «нет данных» со значком: цвет не единственный признак (Figma: PisteStatus 97:618).
struct OpenStatusLabel: View {
    let state: OpenState
    /// Трасса «открыта», лифт «открыт».
    var isPiste = true

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            Text(title)
                .foregroundStyle(Palette.textPrimary)
        }
        .font(Typo.subheadline)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch state {
        case .open: return isPiste ? "открыта" : "открыт"
        case .closed: return isPiste ? "закрыта" : "закрыт"
        case .unknown: return "нет данных"
        }
    }

    private var symbol: String {
        switch state {
        case .open: return "checkmark.circle.fill"
        case .closed: return "xmark.circle.fill"
        case .unknown: return "info.circle"
        }
    }

    private var color: Color {
        switch state {
        case .open: return Palette.success
        case .closed: return Palette.error
        case .unknown: return Palette.textSecondary
        }
    }
}

extension ConditionsReply.Status {
    /// Сегодня не катаются: выходной или сезон ещё не начался.
    var isShut: Bool { day == "closed" || day == "preseason" }

    /// Коротко о сегодняшнем дне: «лифты до 16:00», «сегодня закрыто, откроется завтра в 9:00», «сезон не начался».
    /// nil — курорт об этом не пишет.
    var dayNote: String? {
        if isShut {
            let head = day == "preseason" ? "сезон не начался" : "сегодня закрыто"
            return opens.map { "\(head), откроется \($0)" } ?? head
        }
        return closes.map { "лифты до \(Self.short($0))" }
    }

    /// «завтра в 9:00», «пт 18 декабря».
    var opens: String? {
        opening.map { next in
            [next.weekday, next.day, next.time.map { "в \($0)" }].compactMap { $0 }.joined(separator: " ")
        }
    }

    /// То же по частям: в узкой плитке день и время стоят в разных строках.
    var opening: (weekday: String?, day: String, time: String?)? {
        guard let next = opensNext else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        let parts = next.date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        let time = next.time.map { Self.short($0) }
        if calendar.isDateInToday(date) { return (nil, "сегодня", time) }
        if calendar.isDateInTomorrow(date) { return (nil, "завтра", time) }
        let weekday = ["вс", "пн", "вт", "ср", "чт", "пт", "сб"][calendar.component(.weekday, from: date) - 1]
        return (weekday, Format.date(next.date), time)
    }

    /// «54/71 трасс»; nil — курорт не пишет, что открыто, или сегодня закрыто всё.
    var pisteCount: String? {
        guard !isShut, let pistes, pistes.total > 0 else { return nil }
        return "\(pistes.open)/\(pistes.total) трасс"
    }

    /// «09:00» → «9:00».
    static func short(_ time: String) -> String {
        time.hasPrefix("0") ? String(time.dropFirst()) : time
    }
}
