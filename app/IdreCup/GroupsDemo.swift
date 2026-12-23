import Foundation

/// Выдуманная группа для снимков экрана и проверки состояний:
/// `-groupsDemo admin|watching|between|idle|undated|empty|full|offline|loading`.
/// Названия, даты и цифры — как в макетах «Группа», «Новый кубок» и «Прошедший кубок» (Figma 157:6935, 157:7139, 157:7227).
/// Имена выдуманные. С этим параметром на сервер ничего не уходит (Session.start, GroupsSession.swift).
enum GroupsDemo: String {
    /// Я админ, кубок идёт (день 2 из 7), я в составе. Пять человек, два прошедших кубка.
    case admin
    /// Я участник, кубок идёт, но я не в составе: смотрю, не участвую.
    case watching
    /// Между кубками: следующий назначен, идёт зачёт сезона.
    case between
    /// Между кубками, следующий ещё не назначен: админ может создать новый.
    case idle
    /// Старый кубок без дат, который стал группой с тем же названием: его правят или удаляют.
    case undated
    /// Только что созданная группа: я один, кубков ещё не было.
    case empty
    /// Группа заполнена: 16 из 16.
    case full
    /// Сервер не ответил.
    case offline
    /// Ответ не приходит: заготовки вместо экрана.
    case loading

    static let mode = UserDefaults.standard.string(forKey: "groupsDemo").flatMap { GroupsDemo(rawValue: $0) }

    /// Есть ли что показать: в двух последних режимах группа «не загрузилась».
    var isReachable: Bool { self != .offline && self != .loading }

    func gate() async throws {
        switch self {
        case .offline:
            throw ApiFailure.offline
        case .loading:
            try? await Task.sleep(for: .seconds(3_600))
            throw ApiFailure.offline
        default:
            return
        }
    }

    // MARK: - Люди

    private static let ivan = Person(id: "demo-ivan", name: "Иван", isAdmin: true, avatar: nil)
    private static let oleg = Person(id: "demo-oleg", name: "Олег", isAdmin: false, avatar: nil)
    private static let anna = Person(id: "demo-anna", name: "Анна", isAdmin: false, avatar: nil)
    private static let maks = Person(id: "demo-max", name: "Макс", isAdmin: false, avatar: nil)
    private static let yulia = Person(id: "demo-yulia", name: "Юля", isAdmin: false, avatar: nil)
    private static let five = [ivan, oleg, anna, maks, yulia]
    private static let more = [
        "katya": "Катя", "dima": "Дима", "sonya": "Соня", "lev": "Лев", "vera": "Вера", "kostya": "Костя",
        "rita": "Рита", "timur": "Тимур", "nina": "Нина", "grisha": "Гриша", "zoya": "Зоя",
    ].sorted { $0.key < $1.key }.map { Person(id: "demo-\($0.key)", name: $0.value, isAdmin: false, avatar: nil) }

    private var people: [Person] {
        switch self {
        case .empty: return [Self.ivan]
        case .full: return Self.five + Self.more
        default: return Self.five
        }
    }

    // MARK: - Кубки

    static let areCupID = "demo-are-2026"
    private static let idre = GroupCup.Resort(id: "idre-fjall", name: "Idre Fjäll")

    /// «Idre Cup 2027»: идёт второй день или ещё впереди. В составе все, кроме Юли.
    private func openCup(_ state: CupStage) -> GroupCup {
        GroupCup(
            id: "demo-idre-2027", name: "Idre Cup 2027", startsOn: "2027-01-18", endsOn: "2027-01-24", days: 7,
            resort: Self.idre, prize: "Ужин за счёт остальных", state: state, day: state == .running ? 2 : nil,
            members: people.map(\.id).filter { $0 != Self.yulia.id }
        )
    }

    static let undatedCupID = "demo-undated"

    /// Кубок, который был до групп: без дат, в составе все.
    private var undatedCup: GroupCup {
        GroupCup(
            id: Self.undatedCupID, name: "Idre Cup", startsOn: nil, endsOn: nil, resort: Self.idre,
            prize: "Ужин за счёт остальных", state: .upcoming, members: people.map(\.id)
        )
    }

    private static let pastCups = [
        GroupCup(
            id: areCupID, name: "Åre Cup 2026", startsOn: "2026-03-02", endsOn: "2026-03-08", days: 7,
            resort: GroupCup.Resort(id: "are", name: "Åre"), prize: "Ужин за счёт остальных", state: .finished,
            members: five.map(\.id), savedAt: 1_773_054_000, winner: GroupCup.Winner(id: maks.id, name: "Макс", points: 412)
        ),
        GroupCup(
            id: "demo-idre-2025", name: "Idre Cup 2025", startsOn: "2025-01-20", endsOn: "2025-01-26", days: 7,
            resort: idre, prize: nil, state: .finished,
            members: five.map(\.id), savedAt: 1_737_975_600, winner: GroupCup.Winner(id: anna.id, name: "Анна", points: 356)
        ),
    ]

    // MARK: - Группа

    /// Группа целиком. В режимах «нет связи» и «загрузка» экран её не получает, но участники известны.
    var detail: GroupDetail {
        let cup: GroupCup?
        switch self {
        case .empty, .idle, .undated: cup = nil
        case .between: cup = openCup(.upcoming)
        default: cup = openCup(.running)
        }
        return GroupDetail(
            id: "demo-snow", name: self == .undated ? "Idre Cup" : "Снежная компания", code: "SNOW27", maxMembers: 16,
            me: self == .watching ? Self.yulia : Self.ivan,
            members: people, cup: cup, undatedCup: self == .undated ? undatedCup : nil,
            pastCups: self == .empty || self == .undated ? [] : Self.pastCups, cupResorts: [Self.idre]
        )
    }

    /// Мои группы в профиле: выбранная и ещё одна, без кубка.
    var list: [GroupSummary] {
        let shown = detail
        var groups = [GroupSummary(id: shown.id, name: shown.name, members: shown.members.count, me: shown.me, active: true, cup: shown.cup)]
        if self != .empty {
            let me = Person(id: "demo-family-me", name: shown.me.name, isAdmin: false, avatar: nil)
            groups.append(GroupSummary(id: "demo-family", name: "Семья", members: 3, me: me, active: false, cup: nil))
        }
        return groups
    }

    // MARK: - Зачёт сезона

    var season: SeasonReply {
        let rules = SeasonReply.Rules(dayPoints: 5, verticalPer: 500, verticalMax: 10, meetPoints: 3, crownPoints: 2)
        guard self != .empty else {
            let row = SeasonReply.Row(
                id: Self.ivan.id, name: "Иван", place: 1, points: 0, days: 0, vertical: 0, runs: 0, topSpeed: 0,
                bestDay: 0, resorts: [], meets: 0, crowns: 0, history: []
            )
            return SeasonReply(from: "2026-11-01", to: "2027-04-30", rules: rules, rows: [row], crowns: [])
        }
        func row(_ person: Person, _ place: Int, _ points: Int, _ days: Int, _ vertical: Double, _ runs: Int, _ speed: Double, _ crowns: Int) -> SeasonReply.Row {
            SeasonReply.Row(
                id: person.id, name: person.name, place: place, points: points, days: days, vertical: vertical, runs: runs,
                topSpeed: speed, bestDay: vertical / Double(days) * 1.3, resorts: ["Idre Fjäll", "Åre"], meets: days / 2, crowns: crowns, history: []
            )
        }
        return SeasonReply(
            from: "2026-11-01", to: "2027-04-30", rules: rules,
            rows: [
                row(Self.maks, 1, 128, 8, 14_210, 96, 22.6, 2),
                row(Self.anna, 2, 112, 7, 12_480, 81, 20.9, 1),
                row(Self.ivan, 3, 97, 6, 9_840, 64, 21.4, 1),
                row(Self.oleg, 4, 80, 5, 8_120, 52, 19.8, 0),
                row(Self.yulia, 5, 44, 3, 4_300, 31, 17.2, 0),
            ],
            crowns: [
                SeasonReply.Crown(trail: "idre:28", label: "28", name: "Carving", resort: "Idre Fjäll", holder: CrownRow.Holder(id: Self.maks.id, name: "Макс", seconds: 74.2), mine: 81.0),
                SeasonReply.Crown(trail: "idre:9", label: "9", name: "Chocken", resort: "Idre Fjäll", holder: CrownRow.Holder(id: Self.maks.id, name: "Макс", seconds: 58.6), mine: nil),
                SeasonReply.Crown(trail: "are:stortloppet", label: nil, name: "Störtloppet", resort: "Åre", holder: CrownRow.Holder(id: Self.anna.id, name: "Анна", seconds: 131.4), mine: 139.9),
                SeasonReply.Crown(trail: "idre:15", label: "15", name: "Västbacken", resort: "Idre Fjäll", holder: CrownRow.Holder(id: Self.ivan.id, name: "Иван", seconds: 96.3), mine: 96.3),
            ]
        )
    }

    // MARK: - Идущий кубок

    /// Таблица идущего кубка после двух дней: без неё вкладка «Рейтинг» того, кто смотрит со стороны, была бы пустой.
    var standings: StandingsReply? {
        guard detail.cup?.state == .running else { return nil }
        return StandingsReply(
            today: "2027-01-19",
            dates: ["2027-01-18", "2027-01-19"],
            rows: [
                StandingRow(id: Self.maks.id, name: "Макс", points: 47, days: [26, 21], place: 1, joker: nil),
                StandingRow(id: Self.anna.id, name: "Анна", points: 41, days: [19, 22], place: 2, joker: nil),
                StandingRow(id: Self.ivan.id, name: "Иван", points: 38, days: [22, 16], place: 3, joker: nil),
                StandingRow(id: Self.oleg.id, name: "Олег", points: 29, days: [14, 15], place: 4, joker: nil),
            ],
            jerseys: Jerseys(leader: Self.maks.id, crowns: Self.maks.id, volume: Self.anna.id)
        )
    }

    // MARK: - Прошедший кубок

    func pastCup(_ id: String) async throws -> PastCupReply {
        try await gate()
        guard let cup = Self.pastCups.first(where: { $0.id == id }) else {
            throw ApiFailure(code: "no_cup", message: "Такого кубка в группе нет")
        }
        // Итог есть только у Åre Cup 2026. Он записан так, как его отдаёт сервер: заодно проверяется разбор ответа.
        guard id == Self.areCupID else { return PastCupReply(cup: cup, results: nil) }
        do {
            return try JSONDecoder().decode(PastCupReply.self, from: Data(Self.areCup.utf8))
        } catch {
            throw ApiFailure(code: "bad_reply", message: "Сервер ответил непонятно. Возможно, приложение пора обновить")
        }
    }

    private static let areCup = """
    {
      "cup": {
        "id": "demo-are-2026", "name": "Åre Cup 2026", "startsOn": "2026-03-02", "endsOn": "2026-03-08", "days": 7,
        "resort": { "id": "are", "name": "Åre" }, "prize": "Ужин за счёт остальных", "geofence": true,
        "state": "finished", "day": null,
        "members": ["demo-max", "demo-anna", "demo-ivan", "demo-oleg", "demo-yulia"],
        "resultsSaved": true, "savedAt": 1773054000,
        "winner": { "id": "demo-max", "name": "Макс", "points": 412 }
      },
      "results": {
        "savedAt": 1773054000,
        "rulesVersion": 9,
        "dates": ["2026-03-02", "2026-03-03", "2026-03-04", "2026-03-05", "2026-03-06", "2026-03-07", "2026-03-08"],
        "rows": [
          { "id": "demo-max", "name": "Макс", "place": 1, "points": 412, "days": [58, 61, 49, 55, 60, 47, 82], "joker": null,
            "ridden": 7, "vertical": 13480, "runs": 88, "distance": 61230, "topSpeed": 22.58, "crowns": 4 },
          { "id": "demo-anna", "name": "Анна", "place": 2, "points": 388, "days": [52, 57, 55, 50, 49, 51, 74], "joker": 2,
            "ridden": 7, "vertical": 14210, "runs": 91, "distance": 64870, "topSpeed": 20.31, "crowns": 2 },
          { "id": "demo-ivan", "name": "Иван", "place": 3, "points": 371, "days": [49, 50, 53, 48, 51, 46, 74], "joker": null,
            "ridden": 7, "vertical": 12960, "runs": 96, "distance": 59410, "topSpeed": 21.12, "crowns": 1 },
          { "id": "demo-oleg", "name": "Олег", "place": 4, "points": 340, "days": [47, 44, 0, 52, 50, 49, 98], "joker": null,
            "ridden": 6, "vertical": 11020, "runs": 77, "distance": 50120, "topSpeed": 19.44, "crowns": 0 },
          { "id": "demo-yulia", "name": "Юля", "place": 5, "points": 295, "days": [41, 43, 45, 0, 44, 42, 80], "joker": null,
            "ridden": 6, "vertical": 9870, "runs": 69, "distance": 44300, "topSpeed": 17.86, "crowns": 0 }
        ],
        "jerseys": { "leader": "demo-max", "crowns": "demo-max", "volume": "demo-anna" },
        "awards": {
          "topSpeed": { "id": "demo-max", "name": "Макс", "value": 22.58 },
          "vertical": { "id": "demo-anna", "name": "Анна", "value": 14210 },
          "runs": { "id": "demo-ivan", "name": "Иван", "value": 96 },
          "crowns": { "id": "demo-max", "name": "Макс", "value": 4 }
        },
        "crowns": [
          { "number": 1, "label": null, "name": "Störtloppet", "resort": "Åre",
            "holder": { "id": "demo-max", "name": "Макс", "seconds": 74.2 }, "mine": 81.0 },
          { "number": 2, "label": null, "name": "Gästrappet", "resort": "Åre",
            "holder": { "id": "demo-max", "name": "Макс", "seconds": 92.7 }, "mine": null },
          { "number": 3, "label": null, "name": "Lundsrappet", "resort": "Åre",
            "holder": { "id": "demo-anna", "name": "Анна", "seconds": 118.5 }, "mine": 124.1 },
          { "number": 4, "label": null, "name": "Tottbacken", "resort": "Åre",
            "holder": { "id": "demo-ivan", "name": "Иван", "seconds": 66.9 }, "mine": 66.9 }
        ],
        "dayTables": []
      }
    }
    """
}
