import Foundation

/// Строка «Главной»: что с кубком или с зачётом сезона одной фразой.
struct HomeLine: Equatable {
    let title: String
    let caption: String
}

/// Последний день участника для раздела «Новое в группе».
struct HomeNews: Identifiable, Equatable {
    /// Участник: на человека одна строка.
    let id: String
    let name: String
    /// День, «2026-12-21».
    let date: String
    let resorts: [String]
    let vertical: Double
    let runs: Int
}

/// Тексты и отбор для «Главной» (docs/spec-additions-home-2026-12.md). Без SwiftUI: проверяется отдельно от экрана.
enum HomeFacts {
    /// «Новое в группе» — не старше недели и не больше трёх строк.
    static let newsDays = 7
    static let newsLimit = 3

    // MARK: - Кубок и зачёт

    /// Идущий кубок: место в общем зачёте, очки за сегодня и сколько до места выше.
    /// `total` — сколько дней в кубке (nil у старого кубка без дат: «день 2 из 7» про него не скажешь), `day` — какой сегодня по данным группы; без них день считается по таблице.
    static func cup(name: String, day: Int?, total: Int?, isPlaying: Bool, standings: StandingsReply?, isMe: (String) -> Bool) -> HomeLine {
        let today = standings.flatMap { reply in reply.dates.firstIndex(of: reply.today) }
        let label = dayLabel(day ?? today.map { $0 + 1 }, of: total)
        guard isPlaying else {
            return HomeLine(title: name, caption: joined([label, "вы не в составе"]))
        }
        guard let standings, let mine = standings.rows.first(where: { isMe($0.id) }) else {
            return HomeLine(title: name, caption: label ?? "Кубок идёт")
        }
        guard standings.rows.contains(where: { $0.points > 0 }) else {
            return HomeLine(title: name, caption: joined([label, "очков ещё ни у кого нет"]))
        }
        let scored: String
        if let today, mine.days.indices.contains(today) {
            scored = "\(points(mine.days[today])) сегодня"
        } else {
            scored = "\(points(mine.points)) за кубок"
        }
        let rest = gap(place: mine.place, points: mine.points, others: standings.rows.filter { $0.id != mine.id }.map { ($0.place, $0.points) })
        return HomeLine(title: "\(name) · \(place(mine.place))", caption: joined([scored, rest]))
    }

    /// «18–24 янв. · Idre Fjäll». Год не пишем: рядом метка «ЧЕРЕЗ 27 ДНЕЙ», а с годом курорт не помещается.
    static func dates(_ cup: GroupCup) -> String {
        let range = GroupFormat.range(cup.startsOn, cup.endsOn)?
            .replacingOccurrences(of: #" \d{4}"#, with: "", options: .regularExpression)
        return [range, cup.resort?.name].compactMap { $0 }.joined(separator: " · ")
    }

    /// Зачёт сезона между кубками.
    static func season(group: String, rows: [SeasonReply.Row], isMe: (String) -> Bool) -> HomeLine {
        guard let mine = rows.first(where: { isMe($0.id) }), rows.contains(where: { $0.points > 0 }) else {
            return HomeLine(title: group, caption: "Зачёт сезона начнётся с первого дня на склоне")
        }
        let rest = gap(place: mine.place, points: mine.points, others: rows.filter { $0.id != mine.id }.map { ($0.place, $0.points) })
        return HomeLine(title: "\(group) · \(place(mine.place))", caption: joined(["\(points(mine.points)) в зачёте сезона", rest]))
    }

    /// «до второго 3», у первого — «отрыв 4» или «первое место поровну». nil, если сравнивать не с кем.
    static func gap(place: Int, points: Int, others: [(place: Int, points: Int)]) -> String? {
        if let above = others.filter({ $0.points > points }).min(by: { $0.points < $1.points }) {
            return "до \(ordinal(above.place)) \(above.points - points)"
        }
        guard let next = others.map(\.points).max() else { return nil }
        return next == points ? "первое место поровну" : "отрыв \(points - next)"
    }

    private static func joined(_ parts: [String?]) -> String {
        let text = parts.compactMap { $0 }.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func dayLabel(_ day: Int?, of total: Int?) -> String? {
        guard let day, let total else { return nil }
        return "День \(day) из \(total)"
    }

    private static func place(_ number: Int) -> String {
        "\(number)-е место"
    }

    private static func points(_ count: Int) -> String {
        "\(count) \(Format.plural(count, "очко", "очка", "очков"))"
    }

    /// «до второго»: в группе не больше восьми человек.
    private static func ordinal(_ place: Int) -> String {
        let names = ["первого", "второго", "третьего", "четвёртого", "пятого", "шестого", "седьмого", "восьмого"]
        return names.indices.contains(place - 1) ? names[place - 1] : "\(place)-го"
    }

    // MARK: - Прошлый сезон

    /// Последний сезон до текущего, в котором были дни. `id` — год начала сезона.
    static func past(_ seasons: [MySeasonsReply.Season], current: String) -> MySeasonsReply.Season? {
        seasons.filter { $0.id != current && $0.days > 0 }.max { $0.id < $1.id }
    }

    // MARK: - Новое в группе

    /// Последний день каждого, кроме меня. `history` идёт от новых дней к старым.
    static func latest(_ rows: [SeasonReply.Row], isMe: (String) -> Bool) -> [HomeNews] {
        rows.compactMap { row in
            guard !isMe(row.id), let day = row.history.max(by: { $0.date < $1.date }) else { return nil }
            return HomeNews(id: row.id, name: row.name, date: day.date, resorts: day.resorts, vertical: day.vertical, runs: day.runs)
        }
    }

    /// Свежие сверху, не старше недели, не больше трёх.
    static func news(_ all: [HomeNews], today: String) -> [HomeNews] {
        let fresh = all.filter { item in
            guard let ago = age(item.date, today: today) else { return false }
            return ago >= 0 && ago <= newsDays
        }
        return Array(fresh.sorted { ($0.date, $1.name) > ($1.date, $0.name) }.prefix(newsLimit))
    }

    /// «Idre Fjäll · 2 140 м · 14 спусков». Место вне каталога не называется.
    static func caption(_ item: HomeNews) -> String {
        let place = item.resorts.joined(separator: ", ")
        let figures = GroupFormat.figures(days: nil, vertical: item.vertical, runs: item.runs)
        return place.isEmpty ? figures : "\(place) · \(figures)"
    }

    /// «сегодня», «вчера», «20 дек.».
    static func when(_ date: String, today: String) -> String {
        switch age(date, today: today) {
        case 0: return "сегодня"
        case 1: return "вчера"
        default: return Format.dateBrief(date)
        }
    }

    /// Сколько дней назад.
    private static func age(_ date: String, today: String) -> Int? {
        guard let from = GroupFormat.day(date), let to = GroupFormat.day(today) else { return nil }
        // Обе даты — полночь UTC, поэтому переход на летнее время не мешает.
        return Int((to.timeIntervalSince(from) / 86_400).rounded())
    }
}
