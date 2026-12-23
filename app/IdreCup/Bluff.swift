import Foundation

// «Блеф»: ответы сервера и ход партии на телефоне. Правила — docs/spec-additions-party-2026-12.md,
// запросы — server/API.md, раздел «Блеф». Время, очки и порядок ответов считает сервер.

/// Партия «Блефа», какой её видит этот участник. Правды в ответе нет, пока её не открыли на телевизоре.
struct BluffState: Decodable, Identifiable {
    enum Phase: String, Decodable {
        /// Сбор: каждый пишет правду о себе.
        case lobby
        /// Все, кроме героя вопроса, придумывают ложь.
        case lie
        /// Все, кроме героя, ищут правду.
        case pick
        /// Ответы открываются по одному, правда последней.
        case reveal
        case finished
    }

    struct Player: Decodable, Identifiable {
        let id: String
        let name: String
        var guest = false
        var score = 0
        /// Уже ответил на этом шаге.
        var ready = false
        /// Его ответа ждут.
        var waits = false
    }

    struct Named: Decodable, Identifiable {
        let id: String
        let name: String
    }

    /// Вопрос обо мне перед игрой. Его не видит больше никто.
    struct Mine: Decodable {
        let question: String
        /// Тот же вопрос, каким его увидят остальные.
        let shown: String
        /// day — из дня на горе, about — «о вас».
        let source: String
        var truth: String?
        var skipped = false
        /// Есть ли другой вопрос на замену.
        var more = false
    }

    struct Question: Decodable {
        let text: String
        let hero: String
        let heroName: String
    }

    struct Option: Decodable, Identifiable {
        let id: Int
        let text: String
        var own = false
    }

    /// Открытый ответ: кто написал и кто поверил.
    struct Item: Decodable, Identifiable {
        let id: Int
        let text: String
        let truth: Bool
        let authors: [Named]
        let believers: [Named]
    }

    struct Reveal: Decodable {
        let current: Int
        /// Открыта правда: последний шаг вопроса.
        let last: Bool
        let items: [Item]
    }

    struct Gain: Decodable {
        let points: Int
        let found: Bool
    }

    struct Result: Decodable, Identifiable {
        let id: String
        let name: String
        var guest = false
        let score: Int
        let place: Int
        /// Очки в сегодняшний день кубка; у гостя nil.
        var cupPoints: Int?
    }

    struct BestLie: Decodable {
        let text: String
        let authors: [String]
        let count: Int
    }

    let id: String
    let phase: Phase
    /// Номер вопроса с нуля.
    let round: Int
    let rounds: Int
    /// Секунды до конца шага и сколько их было; total = 0, если таймер не показывают.
    let left: Int
    let total: Int
    let players: [Player]
    var code: String?
    /// Пути страниц гостя и телевизора: /play/<код игры>, /tv/<код кубка>.
    var play: String?
    var tv: String?
    var canManage: Bool?
    var hostId: String?
    var answerLength: Int?
    var minPlayers: Int?
    var me: Named?
    var canStart: Bool?
    var mine: Mine?
    var question: Question?
    /// Моя правда, когда вопрос про меня.
    var truth: String?
    var lie: String?
    var options: [Option]?
    var picked: Int?
    var canPick: Bool?
    var reveal: Reveal?
    var gain: Gain?
    var results: [Result]?
    /// Дала ли партия очки в кубок: только первая за день.
    var counted: Bool?
    var bestLie: BestLie?
    /// Партия «Ещё раз», если её уже собрали.
    var next: String?

    var isHero: Bool { me != nil && question?.hero == me?.id }
    var host: Player? { players.first { $0.id == hostId } }
    /// Кого показать под вопросом: ответившие и те, кого ждут.
    var answering: [Player] { players.filter { $0.ready || $0.waits } }
    /// Меняется с каждым шагом игры: недописанный ответ прошлого шага больше не нужен.
    var stage: String { "\(id)-\(phase.rawValue)-\(round)" }
    /// То же и с каждым открытым ответом.
    var step: String { "\(stage)-\(reveal?.current ?? -1)" }
}

struct BluffReply: Decodable {
    let bluff: BluffState
}

/// «Блеф» на карточке «Вечера»: идущая партия или последняя за сегодня.
struct BluffSummary: Decodable {
    let id: String
    /// open или finished.
    let status: String
    let joined: Bool
    let players: Int
    var host: String?
    let results: [BluffState.Result]

    var isOpen: Bool { status == "open" }
}

/// Партия на экране: раз в секунду спрашивает сервер и отправляет ответы.
@MainActor
final class BluffPlay: ObservableObject {
    @Published private(set) var game: BluffState
    /// Отказ сервера словами: «Слишком близко к правде, придумайте другое».
    @Published var failure: String?
    @Published private(set) var isBusy = false
    @Published private(set) var isOffline = false
    /// Партия придумана для снимка экрана: сервер не спрашиваем.
    private let isDemo: Bool
    /// Номер последнего действия: ответ опроса, который ушёл раньше действия, его не затирает.
    private var order = 0
    private var misses = 0

    init(_ game: BluffState) {
        self.game = game
        isDemo = BluffDemo.mode != nil
    }

    func watch(_ session: Session) async {
        guard !isDemo else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await poll(session)
        }
    }

    private func poll(_ session: Session) async {
        guard !isBusy else { return }
        let sent = order
        do {
            let fresh = try await session.bluff("GET", "/\(game.id)")
            misses = 0
            isOffline = false
            if sent == order { game = fresh }
        } catch {
            // Один потерянный запрос — ещё не «нет связи».
            misses += 1
            if misses >= 3, !Task.isCancelled { isOffline = true }
        }
    }

    /// Шаг игрока или ведущего: truth, lie, pick, start, next, finish.
    @discardableResult
    func act(_ session: Session, _ step: String, _ body: [String: Any] = [:]) async -> Bool {
        await send(session, "/\(game.id)/\(step)", body)
    }

    /// «Ещё раз»: новая партия с теми же гостями или вход в ту, которую уже собрал кто-то другой.
    @discardableResult
    func again(_ session: Session) async -> Bool {
        await send(session, "", ["again": game.id])
    }

    private func send(_ session: Session, _ path: String, _ body: [String: Any]) async -> Bool {
        guard !isBusy, !isDemo else { return false }
        isBusy = true
        failure = nil
        order += 1
        defer { isBusy = false }
        do {
            game = try await session.bluff("POST", path, body: body)
            misses = 0
            isOffline = false
            return true
        } catch {
            failure = error.localizedDescription
            return false
        }
    }
}

/// «Блеф» для снимков экрана, без сервера: `-section evening -groupsDemo admin -bluffDemo <состояние>`. Имена выдуманные.
enum BluffDemo: String {
    case truth, lobby, lie, hero, pick, reveal, results

    static let mode = UserDefaults.standard.string(forKey: "bluffDemo").flatMap { BluffDemo(rawValue: $0) }

    private static let ivan = BluffState.Named(id: "demo-ivan", name: "Иван")
    private static let maks = BluffState.Named(id: "demo-max", name: "Макс")
    private static let anna = BluffState.Named(id: "demo-anna", name: "Анна")
    private static let yulia = BluffState.Named(id: "demo-yulia", name: "Юля")
    private static let oleg = BluffState.Named(id: "demo-oleg", name: "Олег")
    private static let sveta = BluffState.Named(id: "demo-guest", name: "Света")

    private static let asked = "В 13:10 вы 40 минут стояли у трассы «Nordtoppen». Что вы делали?"

    private static let options = [
        BluffState.Option(id: 1, text: "Ждёт, пока откроют закрытый подъёмник"),
        BluffState.Option(id: 2, text: "Спит в кафе с открытым ртом", own: true),
        BluffState.Option(id: 3, text: "Чинит крепление скотчем"),
        BluffState.Option(id: 4, text: "Спорит с инструктором шестилеток"),
        BluffState.Option(id: 5, text: "Ищет вторую палку в сугробе"),
        BluffState.Option(id: 6, text: "Катается на санках с детьми"),
    ]

    /// Все в игре; ready — кто уже ответил, hero не отвечает.
    private static func players(ready: [String], hero: String? = nil) -> [BluffState.Player] {
        [ivan, maks, anna, yulia, oleg, sveta].map { person in
            BluffState.Player(
                id: person.id, name: person.name, guest: person.id == sveta.id,
                ready: ready.contains(person.name), waits: person.id != hero
            )
        }
    }

    var game: BluffState {
        let about = BluffState.Question(
            text: "13:10, трасса «Nordtoppen». Макс стоит здесь 40 минут. Что происходит?", hero: Self.maks.id, heroName: "Макс"
        )
        switch self {
        case .truth, .lobby:
            let isReady = self == .lobby
            var state = base(.lobby, players: Self.players(ready: isReady ? ["Иван", "Макс", "Анна", "Юля", "Света"] : ["Анна", "Юля"]))
            state.canStart = true
            state.mine = BluffState.Mine(
                question: Self.asked,
                shown: "13:10, трасса «Nordtoppen». Иван стоит здесь 40 минут. Что происходит?",
                source: "day",
                truth: isReady ? "Чинит крепление скотчем" : nil,
                more: true
            )
            return state
        case .lie:
            var state = base(.lie, left: 42, total: 60, players: Self.players(ready: ["Анна", "Юля"], hero: Self.maks.id))
            state.question = about
            return state
        case .hero:
            var state = base(.lie, left: 42, total: 60, players: Self.players(ready: ["Анна", "Юля"], hero: Self.ivan.id))
            state.question = BluffState.Question(text: Self.asked, hero: Self.ivan.id, heroName: "Иван")
            state.truth = "Чинит крепление скотчем"
            return state
        case .pick:
            var state = base(.pick, left: 18, total: 30, players: Self.players(ready: ["Иван", "Анна", "Юля"], hero: Self.maks.id))
            state.question = about
            state.options = Self.options
            state.picked = 3
            state.canPick = true
            return state
        case .reveal:
            var state = base(.reveal, players: Self.players(ready: []))
            state.question = about
            state.reveal = BluffState.Reveal(current: 3, last: true, items: [
                Self.item(3, by: [Self.maks], believed: [Self.ivan, Self.anna]),
                Self.item(2, by: [Self.ivan], believed: [Self.oleg, Self.yulia]),
                Self.item(4, by: [Self.yulia], believed: [Self.sveta]),
                Self.item(1, by: [Self.anna], believed: []),
                Self.item(5, by: [Self.oleg], believed: []),
                Self.item(6, by: [Self.sveta], believed: []),
            ])
            state.gain = BluffState.Gain(points: 4, found: true)
            return state
        case .results:
            var state = base(.finished, players: Self.players(ready: []))
            state.results = [
                Self.result(1, Self.ivan, 14, 6),
                Self.result(2, Self.yulia, 11, 4),
                Self.result(3, Self.maks, 9, 2),
                Self.result(4, Self.anna, 7, 1),
                Self.result(5, Self.sveta, 6, nil),
                Self.result(6, Self.oleg, 5, 0),
            ]
            state.counted = true
            state.bestLie = BluffState.BestLie(text: "Спит в кафе с открытым ртом", authors: ["Иван"], count: 2)
            return state
        }
    }

    private static func item(_ id: Int, by authors: [BluffState.Named], believed: [BluffState.Named]) -> BluffState.Item {
        BluffState.Item(id: id, text: options[id - 1].text, truth: id == 3, authors: authors, believers: believed)
    }

    private static func result(_ place: Int, _ person: BluffState.Named, _ score: Int, _ points: Int?) -> BluffState.Result {
        BluffState.Result(id: person.id, name: person.name, guest: points == nil, score: score, place: place, cupPoints: points)
    }

    private func base(_ phase: BluffState.Phase, left: Int = 0, total: Int = 0, players: [BluffState.Player]) -> BluffState {
        BluffState(
            id: "demo",
            phase: phase,
            round: phase == .lobby ? -1 : 1,
            rounds: phase == .lobby ? 0 : 6,
            left: left,
            total: total,
            players: players,
            code: "K7MQ2",
            play: "/play/K7MQ2",
            tv: "/tv/SNOW27",
            canManage: true,
            hostId: Self.ivan.id,
            answerLength: 60,
            minPlayers: 3,
            me: Self.ivan
        )
    }
}
