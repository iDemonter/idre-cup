import Foundation

/// «Главная» для снимков экрана и проверки состояний, без сервера:
/// `-soloDemo YES` — профиль без группы (вместе с `-seasonsDemo full|empty`: катался или новичок);
/// `-nearDemo YES` — телефон как будто рядом с курортом: в симуляторе геопозиции нет.
/// `-pastDemo YES` — в этом сезоне ещё не катались, но есть прошлый.
/// Группа и кубок — из `-groupsDemo` (GroupsDemo.swift). Имена выдуманные.
enum HomeDemo {
    static let isSolo = UserDefaults.standard.bool(forKey: "soloDemo")
    static let isNear = UserDefaults.standard.bool(forKey: "nearDemo")

    /// Только прошлый сезон: для строки «Прошлый сезон» вместо карточки с нулями.
    static let pastOnly: HomeFeed.Personal? = UserDefaults.standard.bool(forKey: "pastDemo")
        ? HomeFeed.Personal(
            isEmpty: false, season: nil,
            past: MySeasonsReply.Season(id: "2025", name: "2025/26", days: 3, vertical: 5_120, runs: 38)
        )
        : nil

    static let profile = Profile(id: "demo-ivan", name: "Иван", avatar: nil)

    /// Дни других участников: в `GroupsDemo.season` истории нет. Даты — от сегодня, чтобы строки не устаревали.
    static var news: [HomeNews] {
        guard let mode = GroupsDemo.mode, mode != .empty, mode.isReachable else { return [] }
        func day(_ ago: Int) -> String {
            GroupFormat.iso(Calendar.current.date(byAdding: .day, value: -ago, to: Date()) ?? Date())
        }
        return [
            HomeNews(id: "demo-max", name: "Макс", date: day(1), resorts: ["Idre Fjäll"], vertical: 2_140, runs: 14),
            HomeNews(id: "demo-anna", name: "Анна", date: day(2), resorts: ["Åre"], vertical: 1_860, runs: 9),
        ]
    }

    /// Условия, когда сервера нет: только вместе с `-nearDemo`. Разбираются так же, как ответ сервера.
    static var conditions: ConditionsReply? {
        guard isNear else { return nil }
        let start = (Date().timeIntervalSince1970 / 3_600).rounded(.down) * 3_600
        let hours = [-1, -1, -2, -2, -2, -2, -2, -2, -3, -3].enumerated().map { index, temp in
            let time = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: start + Double(index) * 3_600))
            return #"{"time":"\#(time)","temp":\#(temp),"wind":\#(index < 2 ? 3 : 1),"precipitation":0,"symbol":"cloudy","text":"облачно"}"#
        }
        let json = """
        {
          "resort": { "id": "idre-fjall", "name": "Idre Fjäll" },
          "matched": "near",
          "status": {
            "lifts": { "open": 7, "total": 24 }, "pistes": { "open": 11, "total": 41 }, "day": "open", "closes": "17:00",
            "weather": { "top": { "temp": -3, "wind": 1, "gust": 2 }, "valley": { "temp": -3 } },
            "snow": { "piste": 70, "last24h": 5 }
          },
          "forecast": {
            "day": { "date": "2027-01-19", "min": -1, "max": -1, "wind": 4, "precipitation": 0, "symbol": "cloudy", "text": "облачно" },
            "tomorrow": { "date": "2027-01-20", "min": -9, "max": -6, "wind": 1, "precipitation": 0, "symbol": "partlycloudy_day", "text": "переменная облачность" },
            "hours": [\(hours.joined(separator: ","))]
          }
        }
        """
        return try? JSONDecoder().decode(ConditionsReply.self, from: Data(json.utf8))
    }
}
