import Foundation

/// Ачивки к выдуманному архиву (`-seasonsDemo`): те же дни, что в ArchiveDemo. Цифры — как в макете «Ачивки» (Figma 146:4080).
extension ArchiveDemo {
    func achievements() async throws -> AchievementsReply {
        try await gate()
        let isFull = self == .full
        let groups = Self.achievementGroups.map { group -> AchievementsReply.Group in
            let items = group.items.map { isFull ? $0 : Self.untouched($0) }
            return AchievementsReply.Group(id: group.id, name: group.name, earned: items.filter(\.isEarned).count, items: items)
        }
        let items = groups.flatMap(\.items)
        return AchievementsReply(
            earned: items.filter(\.isEarned).count,
            total: items.count,
            nearest: isFull ? ["everest", "throne", "train"] : ["marathon", "colors", "vertical"],
            groups: groups
        )
    }

    private static let achievementGroups = [
        AchievementsReply.Group(id: "riding", name: "Катание", earned: 0, items: ridingItems),
        AchievementsReply.Group(id: "contest", name: "Соревнование", earned: 0, items: contestItems),
        AchievementsReply.Group(id: "company", name: "Компания", earned: 0, items: companyItems),
    ]

    private static let ridingItems: [Achievement] = [
        item("everest", "Эверест", "8 849 м перепада за один кубок", "m", [8_849], value: 6_280, best: "Лучший кубок"),
        item("vertical", "Вертикаль", "Перепад за сезон", "m", [10_000, 50_000, 100_000], dates: ["2026-03-13"], value: 17_320, best: "Лучший сезон"),
        item("colors", "Все цвета", "Зелёная, синяя, красная и чёрная трассы за один день", "colors", [4], dates: ["2026-11-16"], value: 4, best: "Лучший день"),
        item("collection", "Коллекция курорта", "Все трассы одного курорта", "trails", [35], value: 10, place: "Idre Fjäll"),
        item("marathon", "Марафон", "Спуски за один день", "runs", [15, 25, 40], dates: ["2026-12-14"], value: 17, best: "Лучший день"),
        item("traveler", "Путешественник", "Разные курорты", "resorts", [3, 6, 11], dates: ["2026-03-13"], value: 4, best: "Всего"),
    ]

    private static let contestItems: [Achievement] = [
        item("duelist", "Дуэлянт", "Победы в дуэлях", "wins", [1, 5, 15], dates: ["2026-11-15"], value: 2, best: "Всего"),
        item("regicide", "Цареубийца", "Отобрать корону у лидера кубка", nil, [1]),
        item("throne", "Трон", "Корона одной трассы три дня кубка подряд", "days", [3], value: 2, best: "Лучший кубок"),
        item("comeback", "Камбэк", "С последнего места в тройку за один кубок", nil, [1]),
        item("everyday", "Без прогулов", "На склоне каждый день кубка", "days", [3], dates: ["2026-11-16"], value: 3, best: "Лучший кубок"),
    ]

    private static let companyItems: [Achievement] = [
        item("engineer", "Машинист", "Возглавить паровоз: стартовать в нём первым", "trains", [1, 5, 15], dates: ["2026-11-08"], value: 3, best: "Всего"),
        item("train", "Состав", "Проехать в паровозе из пяти и больше", "riders", [5], value: 3, best: "Самый длинный"),
        item("quiz", "Знаток", "Викторина без единой ошибки", "answers", [nil], best: "Лучшая викторина"),
    ]

    /// `dates` — даты полученных уровней по порядку.
    private static func item(
        _ id: String, _ name: String, _ condition: String, _ unit: String?, _ targets: [Double?],
        dates: [String] = [], value: Double = 0, best: String? = nil, place: String? = nil
    ) -> Achievement {
        let levels = targets.enumerated().map { index, target in
            Achievement.Level(level: index + 1, target: target, earnedOn: index < dates.count ? dates[index] : nil)
        }
        return Achievement(
            id: id, name: name, condition: condition, unit: unit, levels: levels,
            level: dates.count, earnedOn: dates.last, value: value, best: best,
            next: dates.count < targets.count ? targets[dates.count] : nil, place: place
        )
    }

    /// Та же ачивка у того, кто ещё не катался.
    private static func untouched(_ item: Achievement) -> Achievement {
        Achievement(
            id: item.id, name: item.name, condition: item.condition, unit: item.unit,
            levels: item.levels.map { Achievement.Level(level: $0.level, target: $0.target, earnedOn: nil) },
            level: 0, earnedOn: nil, value: 0, best: item.best, next: item.levels.first?.target, place: nil
        )
    }
}
