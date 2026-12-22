import Foundation

/// Выдуманные короны для снимков экрана: `-crownsDemo full|empty`, только вместе с `-groupsDemo`
/// (люди оттуда, `GroupsDemo.swift`; без этого параметра — `full`). Цифры — как в макете «17 · Короны», трассы настоящие.
/// На сервер ничего не уходит (`Session.crowns()`).
enum CrownsDemo: String {
    /// Две короны мои, пять у соперников: на трёх трассах у меня есть время, на двух нет.
    case full
    /// Первый день: корон ещё ни у кого нет.
    case empty

    static let mode = UserDefaults.standard.string(forKey: "crownsDemo").flatMap { CrownsDemo(rawValue: $0) } ?? .full

    /// Есть на карте, но в зачёт корон не идут (их нет в server/config/trails.json).
    private static let uncounted: Set<Int> = [2, 3, 4, 9, 12, 36]

    private struct Best {
        let id: String
        let name: String
        let seconds: Double
        /// Время Ивана: от его лица сняты макеты.
        let mine: Double?
    }

    private static let taken: [Int: Best] = [
        20: Best(id: "demo-ivan", name: "Иван", seconds: 77.0, mine: 77.0),
        28: Best(id: "demo-ivan", name: "Иван", seconds: 52.0, mine: 52.0),
        26: Best(id: "demo-max", name: "Макс", seconds: 48.6, mine: 50.0),
        29: Best(id: "demo-anna", name: "Анна", seconds: 58.2, mine: 61.9),
        24: Best(id: "demo-oleg", name: "Олег", seconds: 41.3, mine: 47.8),
        11: Best(id: "demo-max", name: "Макс", seconds: 21.0, mine: nil),
        37: Best(id: "demo-anna", name: "Анна", seconds: 81.4, mine: nil),
    ]

    var reply: CrownsReply {
        let rows = PisteData.load().labelled.compactMap { piste -> CrownRow? in
            guard let number = piste.number, !Self.uncounted.contains(number) else { return nil }
            let best = self == .full ? Self.taken[number] : nil
            return CrownRow(
                number: number, name: piste.name ?? "",
                holder: best.map { CrownRow.Holder(id: $0.id, name: $0.name, seconds: $0.seconds) },
                mine: best?.mine
            )
        }
        return CrownsReply(trails: rows)
    }
}
