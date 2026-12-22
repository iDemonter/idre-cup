import Foundation

// Группа и кубок как событие в группе (docs/spec-additions-profiles-2026-12.md, разделы «Группа» и «Кубок»).
// Группа живёт годами: участники, код приглашения, зачёт сезона, история кубков. Кубок — неделя в группе:
// даты, курорт, приз и состав. Запросы и поля: server/API.md, раздел «Группы и кубки».

/// Что сейчас с кубком (`state` в ответе сервера).
enum CupStage: String, Codable, Hashable {
    /// Даты впереди.
    case upcoming
    /// Идёт: считаются очки, дуэли, события.
    case running
    /// Прошёл: итог сохраняется и больше не меняется.
    case finished
}

/// Кубок в группе: строка в списке кубков и форма «Новый кубок».
struct GroupCup: Codable, Identifiable, Hashable {
    struct Resort: Codable, Hashable, Identifiable {
        let id: String
        let name: String
    }

    /// Единоличный победитель кубка с сохранённым итогом.
    struct Winner: Codable, Hashable {
        let id: String?
        let name: String
        let points: Int?
    }

    let id: String
    var name: String
    /// Первый и последний день, «2027-01-18».
    var startsOn: String?
    var endsOn: String?
    /// Сколько дней в кубке.
    var days: Int?
    var resort: Resort?
    var prize: String?
    var state: CupStage
    /// Какой сегодня день идущего кубка, с 1.
    var day: Int?
    /// Состав: идентификаторы участников группы, которые едут.
    var members: [String]
    /// Когда сохранён итог прошедшего кубка, секунды с 1970.
    var savedAt: Double?
    var winner: Winner?

    var isOver: Bool { state == .finished }
    /// Старый кубок без дат: он был до появления групп. Идёт каждый день, пока ему не задали даты; в составе вся группа.
    var isUndated: Bool { startsOn == nil }

    init(
        id: String, name: String, startsOn: String?, endsOn: String?, days: Int? = nil, resort: Resort? = nil,
        prize: String? = nil, state: CupStage, day: Int? = nil, members: [String], savedAt: Double? = nil, winner: Winner? = nil
    ) {
        self.id = id
        self.name = name
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.days = days
        self.resort = resort
        self.prize = prize
        self.state = state
        self.day = day
        self.members = members
        self.savedAt = savedAt
        self.winner = winner
    }

    // Необязательные поля читаются мягко: новое значение на сервере не должно ломать весь ответ о группе.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        startsOn = try? container.decode(String.self, forKey: .startsOn)
        endsOn = try? container.decode(String.self, forKey: .endsOn)
        days = try? container.decode(Int.self, forKey: .days)
        resort = try? container.decode(Resort.self, forKey: .resort)
        prize = try? container.decode(String.self, forKey: .prize)
        // Кубок без дат сервер отмечает своим состоянием (`undated`), своего значения здесь нет: `state` остаётся
        // `.upcoming`, отличает его `isUndated`. Вкладки кубка для него работают (`Session.cupMoment`).
        state = (try? container.decode(CupStage.self, forKey: .state)) ?? (startsOn == nil ? .upcoming : .finished)
        day = try? container.decode(Int.self, forKey: .day)
        members = (try? container.decode([String].self, forKey: .members)) ?? []
        savedAt = try? container.decode(Double.self, forKey: .savedAt)
        winner = try? container.decode(Winner.self, forKey: .winner)
    }
}

/// Группа в списке «Мои группы» профиля (`GET /v1/groups`).
struct GroupSummary: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    /// Сколько человек в группе.
    var members: Int
    /// Я в этой группе.
    var me: Person
    /// Выбрана на этом телефоне.
    var active: Bool
    /// Идущий или будущий кубок: для подписи строки.
    var cup: GroupCup?
}

extension Person: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// Выбранная группа целиком: экран «Группа» (`GET /v1/groups/:group`).
struct GroupDetail: Codable, Equatable {
    let id: String
    var name: String
    var code: String
    /// Сколько человек помещается в группу.
    var maxMembers: Int?
    /// Я в этой группе: имя может отличаться от имени профиля.
    var me: Person
    /// По порядку входа в группу.
    var members: [Person]
    /// Идущий или будущий кубок: в группе он один.
    var cup: GroupCup?
    /// Старый кубок без дат. Пока он есть, новый не создать: ему задают даты или его удаляют.
    var undatedCup: GroupCup?
    /// Прошедшие, от новых к старым.
    var pastCups: [GroupCup]
    /// Курорты, на которых сейчас можно провести кубок.
    var cupResorts: [GroupCup.Resort]?

    var isAdmin: Bool { me.isAdmin }
    var limit: Int { maxMembers ?? 8 }
    var isFull: Bool { members.count >= limit }
    /// В порядке показа: идущий или будущий, без дат, затем прошедшие.
    var cups: [GroupCup] { [cup, undatedCup].compactMap { $0 } + pastCups }
    var resorts: [GroupCup.Resort] { cupResorts ?? [] }

    func member(_ id: String) -> Person? {
        members.first { $0.id == id }
    }

    /// Кубок группы по идентификатору: идущий, будущий, без дат или прошедший.
    func findCup(_ id: String) -> GroupCup? {
        cups.first { $0.id == id }
    }
}

/// Ответ `GET /v1/groups`.
struct GroupsReply: Decodable {
    let groups: [GroupSummary]
    let activeGroup: String?
}

/// Ответ с группой целиком. Зачёт сезона лежит внутри группы и читается отдельно:
/// если его формат уйдёт вперёд, сама группа всё равно покажется.
struct GroupReply: Decodable {
    let group: GroupDetail
    let season: SeasonReply?

    private enum CodingKeys: String, CodingKey {
        case group
    }

    private enum SeasonKeys: String, CodingKey {
        case season
    }

    init(group: GroupDetail, season: SeasonReply?) {
        self.group = group
        self.season = season
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        group = try container.decode(GroupDetail.self, forKey: .group)
        let inner = try? container.nestedContainer(keyedBy: SeasonKeys.self, forKey: .group)
        season = try? inner?.decode(SeasonReply.self, forKey: .season)
    }
}

/// Ответ запросов, которые создают и правят кубок.
struct GroupCupReply: Decodable {
    let cup: GroupCup
}

/// Ответ выхода из группы и выбора активной.
struct GroupLeaveReply: Decodable {
    let groups: [GroupSummary]?
    let activeGroup: String?
}

/// Прошедший кубок с сохранённым итогом (`GET /v1/groups/:group/cups/:cup`). Только для просмотра.
struct PastCupReply: Decodable {
    struct Row: Decodable, Identifiable {
        let id: String
        let name: String
        let place: Int
        let points: Int
        /// Очки по дням и день под джокером, как в зачёте недели.
        let days: [Int]?
        let joker: Int?
        /// Сколько дней катался, перепад и спуски за кубок.
        let ridden: Int?
        let vertical: Double?
        let runs: Int?
    }

    /// Лучший в своём зачёте: кто и с каким результатом.
    struct Award: Decodable {
        let id: String?
        let name: String?
        /// Скорость в м/с, метры, число спусков или корон.
        let value: Double?
    }

    struct Awards: Decodable {
        let topSpeed: Award?
        let vertical: Award?
        let runs: Award?
        let crowns: Award?
    }

    struct Crown: Decodable, Identifiable {
        let label: String?
        let name: String?
        let resort: String?
        let holder: CrownRow.Holder?
        /// Моё лучшее время на трассе за кубок.
        let mine: Double?

        var id: String { "\(resort ?? "")|\(label ?? "")|\(name ?? "")" }
    }

    struct Results: Decodable {
        let savedAt: Double?
        let rows: [Row]
        let jerseys: Jerseys?
        let awards: Awards?
        let crowns: [Crown]?
    }

    let cup: GroupCup
    /// Пока итог не сохранён — nil.
    let results: Results?
}

/// То, что админ вводит в форме «Новый кубок».
struct CupDraft: Equatable {
    var name = ""
    var startsOn = Date()
    var endsOn = Date()
    /// Даты заданы. У старого кубка без дат — нет, пока админ их не выберет.
    var hasDates = true
    /// Курорт из каталога.
    var resort: String?
    var prize = ""
    /// Кто едет: идентификаторы участников группы.
    var members: Set<String> = []

    var cleanName: String { name.trimmingCharacters(in: .whitespaces) }
    var cleanPrize: String { prize.trimmingCharacters(in: .whitespaces) }
}

/// Тексты про группу и кубок: даты, подписи, метки.
enum GroupFormat {
    /// Месяц в дате: «18 янв.», «2 марта».
    private static let months = ["янв.", "февр.", "марта", "апр.", "мая", "июня", "июля", "авг.", "сент.", "окт.", "нояб.", "дек."]

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    private static let parser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// «2027-01-18» → дата в полночь UTC.
    static func day(_ iso: String) -> Date? {
        parser.date(from: iso)
    }

    /// Дата из выбора на телефоне → «2027-01-18» (по календарю телефона).
    static func iso(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 2027, parts.month ?? 1, parts.day ?? 1)
    }

    /// «2027-01-18» → дата в полдень по календарю телефона: для выбора даты в форме.
    static func picked(_ iso: String) -> Date? {
        guard let date = day(iso) else { return nil }
        var parts = calendar.dateComponents([.year, .month, .day], from: date)
        parts.hour = 12
        return Calendar(identifier: .gregorian).date(from: parts)
    }

    private static func parts(_ iso: String) -> (day: Int, month: Int, year: Int)? {
        guard let date = day(iso) else { return nil }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let day = parts.day, let month = parts.month, let year = parts.year else { return nil }
        return (day, month, year)
    }

    /// «9 марта 2026».
    static func date(_ iso: String) -> String {
        guard let value = parts(iso) else { return iso }
        return "\(value.day) \(months[value.month - 1]) \(value.year)"
    }

    /// «18–24 янв. 2027», «28 дек. 2026 – 3 янв. 2027»; без последнего дня — «с 18 янв. 2027».
    static func range(_ start: String?, _ end: String?) -> String? {
        guard let start, let first = parts(start) else { return nil }
        guard let end, let last = parts(end) else {
            return "с \(first.day) \(months[first.month - 1]) \(first.year)"
        }
        if first.year == last.year, first.month == last.month {
            if first.day == last.day { return "\(first.day) \(months[first.month - 1]) \(first.year)" }
            return "\(first.day)–\(last.day) \(months[first.month - 1]) \(first.year)"
        }
        if first.year == last.year {
            return "\(first.day) \(months[first.month - 1]) – \(last.day) \(months[last.month - 1]) \(last.year)"
        }
        return "\(first.day) \(months[first.month - 1]) \(first.year) – \(last.day) \(months[last.month - 1]) \(last.year)"
    }

    /// Сколько дней в кубке по датам, включая первый и последний.
    static func length(_ start: String?, _ end: String?) -> Int? {
        guard let start, let end, let first = day(start), let last = day(end), last >= first else { return nil }
        return (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
    }

    /// Через сколько дней начнётся: 0 — сегодня. nil, если дата не разобрана или уже прошла.
    static func daysUntil(_ start: String?, today: Date = Date()) -> Int? {
        guard let start, let first = day(start), let now = day(iso(today)) else { return nil }
        let left = calendar.dateComponents([.day], from: now, to: first).day ?? 0
        return left >= 0 ? left : nil
    }

    /// «18–24 янв. 2027 · Idre Fjäll». У кубка без дат — только курорт: «БЕЗ ДАТ» сказано в метке.
    static func caption(_ cup: GroupCup) -> String {
        let parts = [range(cup.startsOn, cup.endsOn), cup.resort?.name].compactMap { $0 }
        return parts.joined(separator: " · ")
    }

    /// Метка идущего или будущего кубка: «ДЕНЬ 2 ИЗ 7», «ЧЕРЕЗ 5 ДНЕЙ», «БЕЗ ДАТ».
    static func badge(_ cup: GroupCup) -> String? {
        if cup.isUndated { return "БЕЗ ДАТ" }
        switch cup.state {
        case .running:
            let total = cup.days ?? length(cup.startsOn, cup.endsOn)
            guard let number = cup.day else { return "ИДЁТ" }
            return total.map { "ДЕНЬ \(number) ИЗ \($0)" } ?? "ДЕНЬ \(number)"
        case .upcoming:
            guard let left = daysUntil(cup.startsOn) else { return "СКОРО" }
            if left == 0 { return "СЕГОДНЯ" }
            if left == 1 { return "ЗАВТРА" }
            return "ЧЕРЕЗ \(left) \(Format.plural(left, "ДЕНЬ", "ДНЯ", "ДНЕЙ"))"
        case .finished:
            return nil
        }
    }

    /// Когда сохранён итог: секунды с 1970 → «9 марта 2026» по часам кубка (Стокгольм).
    static func date(seconds: Double) -> String {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        let parts = local.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: seconds))
        guard let day = parts.day, let month = parts.month, let year = parts.year else { return "" }
        return "\(day) \(months[month - 1]) \(year)"
    }

    /// Заголовок зачёта по первому дню сезона: «2026-11-01» → «ЗАЧЁТ СЕЗОНА 2026/27».
    static func seasonTitle(_ season: SeasonReply?) -> String {
        guard let season, let year = Int(season.from.prefix(4)) else { return "ЗАЧЁТ СЕЗОНА" }
        return "ЗАЧЁТ СЕЗОНА \(year)/\(String(format: "%02d", (year + 1) % 100))"
    }

    /// «5 участников».
    static func people(_ count: Int) -> String {
        "\(count) \(Format.plural(count, "участник", "участника", "участников"))"
    }

    /// «8 дней · 14 210 м · 96 спусков»: строка зачёта в группе и в прошедшем кубке.
    static func figures(days: Int?, vertical: Double?, runs: Int?) -> String {
        var parts: [String] = []
        if let days { parts.append(Archive.daysCount(days)) }
        if let vertical { parts.append("\(Format.meters(vertical)) м") }
        if let runs { parts.append(Self.runs(runs)) }
        return parts.joined(separator: " · ")
    }

    /// «96 спусков».
    static func runs(_ count: Int) -> String {
        "\(count) \(Format.plural(count, "спуск", "спуска", "спусков"))"
    }

    /// «4 короны».
    static func crowns(_ count: Int) -> String {
        "\(count) \(Format.plural(count, "корона", "короны", "корон"))"
    }
}
