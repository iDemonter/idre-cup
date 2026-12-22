import Foundation

// Ачивки профиля: что получено, уровни и прогресс. Правила: docs/spec-additions-achievements-2026-12.md,
// запрос и поля: server/API.md, раздел «Ачивки». Считает сервер, приложение только показывает.

/// GET /v1/profile/achievements: все ачивки по группам.
struct AchievementsReply: Decodable {
    struct Group: Decodable, Identifiable {
        let id: String
        /// «Катание».
        let name: String
        /// Сколько ачивок группы получено хотя бы на первом уровне.
        let earned: Int
        let items: [Achievement]
    }

    let earned: Int
    let total: Int
    /// До каких медалей или уровней ближе всего: до трёх идентификаторов, самая близкая первой.
    let nearest: [String]
    let groups: [Group]

    var all: [Achievement] { groups.flatMap(\.items) }

    /// Ближайшие медали по порядку сервера.
    var nearestItems: [Achievement] {
        nearest.compactMap { id in all.first { $0.id == id } }
    }

    /// Витрина в профиле: последние полученные, а на свободных местах — ближайшие.
    func shelf(_ count: Int) -> [Achievement] {
        let earned = all.filter { $0.level > 0 }.sorted { ($0.lastEarned ?? "") > ($1.lastEarned ?? "") }
        let next = nearestItems.filter { $0.level == 0 }
        return Array((earned + next).prefix(count))
    }
}

/// Одна ачивка: условие, уровни и сколько пройдено.
struct Achievement: Decodable, Identifiable, Hashable {
    struct Level: Decodable, Identifiable, Hashable {
        /// 1, 2, 3.
        let level: Int
        /// Порог; nil, пока он неизвестен (длина кубка, число вопросов).
        let target: Double?
        /// «2026-12-14»; nil — уровень ещё закрыт.
        let earnedOn: String?

        var id: Int { level }
    }

    let id: String
    let name: String
    let condition: String
    /// m, colors, trails, runs, resorts, wins, days, trains, riders, answers; nil — считать нечего, только факт.
    let unit: String?
    let levels: [Level]
    /// Полученный уровень, 0 — закрыта.
    let level: Int
    let earnedOn: String?
    let value: Double
    /// Подпись лучшей попытки: «Лучший день».
    let best: String?
    /// Порог следующего уровня; nil — дальше некуда или порог неизвестен.
    let next: Double?
    /// Курорт, где прогресс больше всего: «Idre Fjäll».
    let place: String?
}

// MARK: - Подписи

extension Achievement {
    static let rims = ["бронза", "серебро", "золото"]
    private static let rimsUntil = ["бронзы", "серебра", "золота"]

    /// Слова единицы: «спуск, спуска, спусков».
    private static let words: [String: [String]] = [
        "colors": ["цвет", "цвета", "цветов"],
        "trails": ["трасса", "трассы", "трасс"],
        "runs": ["спуск", "спуска", "спусков"],
        "resorts": ["курорт", "курорта", "курортов"],
        "wins": ["победа", "победы", "побед"],
        "days": ["день", "дня", "дней"],
        "trains": ["паровоз", "паровоза", "паровозов"],
        "riders": ["участник", "участника", "участников"],
        "answers": ["ответ", "ответа", "ответов"],
    ]

    var isEarned: Bool { level > 0 }
    var hasLevels: Bool { levels.count > 1 }
    var lastEarned: String? { levels.compactMap(\.earnedOn).max() ?? earnedOn }

    /// Доля пути до следующего уровня: 0…1. Нет прогресса или порога — nil.
    var share: Double? {
        guard unit != nil, let next, next > 0, value > 0 else { return nil }
        return min(value / next, 1)
    }

    /// Сделанное вниз до целого: «8 849 из 8 849» не бывает, пока порог не взят.
    private var done: Int { Int(value) }

    /// «15 спусков», «10 000 м».
    func amount(_ number: Double) -> String {
        let count = Int(number)
        let text = Format.count(count)
        guard let unit else { return text }
        if unit == "m" { return "\(text) м" }
        guard let forms = Self.words[unit] else { return text }
        return "\(text) \(Format.plural(count, forms[0], forms[1], forms[2]))"
    }

    /// «17 из 35 трасс», «6 280 из 8 849 м».
    private func shareText(of target: Double) -> String {
        let goal = Int(target)
        let text = "\(Format.count(done)) из \(Format.count(goal))"
        guard let unit else { return text }
        if unit == "m" { return "\(text) м" }
        guard let forms = Self.words[unit] else { return text }
        // После «из» — родительный: «из 21 трассы», «из 35 трасс».
        return "\(text) \(Format.plural(goal, forms[1], forms[2], forms[2]))"
    }

    /// Подпись под медалью в сетке: дата, уровень, прогресс или «не получена».
    var caption: String {
        if isEarned {
            if hasLevels { return "уровень \(level) из \(levels.count)" }
            return lastEarned.map(Format.dateNear) ?? "получена"
        }
        guard share != nil, let next else { return "не получена" }
        return shareText(of: next)
    }

    /// Подпись строки «Ближайшие медали»: прогресс, а пока его нет — порог.
    var goalText: String? {
        guard unit != nil, let next else { return nil }
        return share == nil ? amount(next) : shareText(of: next)
    }

    /// «Лучший день: 17 спусков», «Idre Fjäll: 10 трасс».
    var bestText: String? {
        guard unit != nil, value > 0 else { return nil }
        return "\(best ?? place ?? "Пройдено"): \(amount(Double(done)))"
    }

    /// «до серебра 8», «осталось 25».
    var remainderText: String? {
        guard share != nil, let next else { return nil }
        let left = Format.count(max(Int(next) - done, 0)) + (unit == "m" ? " м" : "")
        guard hasLevels, Self.rimsUntil.indices.contains(level) else { return "осталось \(left)" }
        return "до \(Self.rimsUntil[level]) \(left)"
    }

    /// Картинка медали в Assets.xcassets/Medals: у ачивок с уровнями — своя на каждый обод.
    func medal(level: Int) -> String {
        hasLevels ? "medal-\(id)-\(min(max(level, 1), 3))" : "medal-\(id)"
    }
}

extension Format {
    /// «16 ноября», а для прошлых лет «16 нояб. 2025».
    static func dateNear(_ iso: String) -> String {
        let year = Calendar(identifier: .gregorian).component(.year, from: Date())
        return iso.hasPrefix(String(year)) ? date(iso) : dateShort(iso)
    }
}
