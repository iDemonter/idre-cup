import Foundation

// «Тайные задания»: задание дня на «Главной» и вечерняя игра. Правила — docs/spec-additions-party-2026-12.md,
// запросы — server/API.md, раздел «Тайные задания». Раздаёт задания, считает время и очки сервер.

struct MissionReply: Decodable {
    /// nil — сегодня задания нет: рано, не день кубка или мало людей.
    let mission: Mission?
}

/// Задание дня на «Главной»: читает его и отправляет замену и «Выполнено».
@MainActor
final class MissionDay: ObservableObject {
    enum Step: String {
        case replace, done
    }

    @Published private(set) var mission: Mission? = MissionDemo.mode?.mission
    @Published private(set) var failure: String?
    @Published private(set) var isBusy = false

    private let memory = MissionMemory(defaults: .standard)
    /// Номер последней замены или отметки: ответ на запрос, который ушёл до неё, уже устарел.
    private var order = 0

    /// День считаем по времени курорта, как и сервер.
    private static var today: String { FamilyPlan.day(Date()) }

    func load(_ session: Session) async {
        guard MissionDemo.mode == nil, !isBusy else { return }
        memory.forgetPast(today: Self.today)
        guard session.phase == .signedIn, session.cupIsOn, let owner = session.me?.id else {
            mission = nil
            return
        }
        // Сначала то, что помнит телефон: на подъёмнике ответа можно ждать долго, а то и не дождаться.
        if mission == nil { mission = memory.mission(for: owner, today: Self.today) }
        let sent = order
        guard let fresh = try? await session.mission() else {
            // Без связи остаётся сегодняшнее. Вчерашнее кончилось в полночь.
            if let shown = mission, shown.day != Self.today { mission = nil }
            return
        }
        guard !isBusy, sent == order else { return }
        keep(fresh.mission, for: owner)
        failure = nil
    }

    /// Ответ сервера показываем и запоминаем вместе.
    private func keep(_ fresh: Mission?, for owner: String) {
        mission = fresh
        memory.save(fresh, for: owner)
    }

    func act(_ session: Session, _ step: Step) async {
        guard MissionDemo.mode == nil, !isBusy, let owner = session.me?.id else { return }
        isBusy = true
        failure = nil
        order += 1
        defer { isBusy = false }
        do {
            keep(try await session.mission(step).mission, for: owner)
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// Вечерняя игра, какой её видит этот участник. Автора задания в ответе нет до раскрытия.
struct MissionsState: Decodable, Identifiable {
    enum Phase: String, Decodable {
        /// Сбор игроков.
        case lobby
        /// «Чьё это задание?»
        case guess
        /// Кто это был и кто догадался.
        case reveal
        case finished
    }

    struct Reveal: Decodable {
        let author: BluffState.Named
        /// Сколько очков получил автор.
        let points: Int
        let guessed: [BluffState.Named]
        /// Сколько человек могли догадаться.
        let voters: Int
    }

    struct Gain: Decodable {
        let points: Int
    }

    struct Mine: Decodable {
        let done: Bool
    }

    /// Невыполненное задание в итогах.
    struct Failed: Decodable {
        let text: String
        let author: BluffState.Named
    }

    let id: String
    let phase: Phase
    /// Номер задания с нуля.
    let round: Int
    let rounds: Int
    /// Секунды до конца шага и сколько их было; total = 0, если таймер не показывают.
    let left: Int
    let total: Int
    let players: [BluffState.Player]
    var code: String?
    /// Пути страниц гостя и телевизора: /play/<код игры>, /tv/<код кубка>.
    var play: String?
    var tv: String?
    var canManage: Bool?
    var hostId: String?
    var minPlayers: Int?
    var me: BluffState.Named?
    var canStart: Bool?
    /// Сбор: сколько заданий отмечено у вошедших и отмечено ли моё; nil — задания у меня сегодня не было.
    var done: Int?
    var mine: Mine?
    var text: String?
    /// Из кого выбирать: без меня и без того, кто назван в задании.
    var people: [BluffState.Named]?
    var picked: String?
    var canPick: Bool?
    var reveal: Reveal?
    var gain: Gain?
    var results: [BluffState.Result]?
    /// Дала ли игра очки в кубок.
    var counted: Bool?
    var failed: [Failed]?

    var host: BluffState.Player? { players.first { $0.id == hostId } }
    /// Меняется с каждым шагом игры.
    var stage: String { "\(id)-\(phase.rawValue)-\(round)" }
}

struct MissionsReply: Decodable {
    let missions: MissionsState
}

/// «Тайные задания» на карточке «Вечера». nil в ответе — сегодня заданий не было.
struct MissionsSummary: Decodable {
    struct Game: Decodable {
        let id: String
        /// open или finished.
        let status: String
        let joined: Bool
        let players: Int
        var host: String?
        let results: [BluffState.Result]
    }

    /// Сколько заданий раздали и сколько отмечено. Чьи — не говорим.
    let total: Int
    let done: Int
    /// Сегодня уже сыграли: второй игры не будет.
    let played: Bool
    var game: Game?

    var open: Game? { game.flatMap { $0.status == "open" ? $0 : nil } }
}

/// Игра на экране: раз в секунду спрашивает сервер и отправляет выбор.
@MainActor
final class MissionsPlay: ObservableObject {
    @Published private(set) var game: MissionsState
    @Published var failure: String?
    @Published private(set) var isBusy = false
    @Published private(set) var isOffline = false
    /// Игра придумана для снимка экрана: сервер не спрашиваем.
    private let isDemo = MissionsDemo.mode != nil
    /// Номер последнего действия: ответ опроса, который ушёл раньше действия, его не затирает.
    private var order = 0
    private var misses = 0

    init(_ game: MissionsState) {
        self.game = game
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
            let fresh = try await session.missions("GET", "/\(game.id)")
            misses = 0
            isOffline = false
            if sent == order { game = fresh }
        } catch {
            // Один потерянный запрос — ещё не «нет связи».
            misses += 1
            if misses >= 3, !Task.isCancelled { isOffline = true }
        }
    }

    /// Шаг игрока или ведущего: pick, start, next, reject, finish.
    func act(_ session: Session, _ step: String, _ body: [String: Any] = [:]) async {
        await run {
            self.game = try await session.missions("POST", "/\(self.game.id)/\(step)", body: body)
        }
    }

    /// Отметить своё задание прямо в сборе: про «Выполнено» вспоминают, когда все уже сели играть.
    func markDone(_ session: Session) async {
        await run {
            _ = try await session.mission(.done)
            self.game = try await session.missions("GET", "/\(self.game.id)")
        }
    }

    private func run(_ work: () async throws -> Void) async {
        guard !isBusy, !isDemo else { return }
        isBusy = true
        failure = nil
        order += 1
        defer { isBusy = false }
        do {
            try await work()
            misses = 0
            isOffline = false
        } catch {
            failure = error.localizedDescription
        }
    }
}

// MARK: - Снимки экрана

/// Карточка на «Главной» без сервера: `-section day -nearDemo YES -groupsDemo admin -missionDemo sealed|open|done`.
enum MissionDemo: String {
    case sealed, open, done

    static let mode = UserDefaults.standard.string(forKey: "missionDemo").flatMap { MissionDemo(rawValue: $0) }

    var mission: Mission {
        Mission(
            day: "2027-01-05", text: "Пусть Олег споёт на подъёмнике хотя бы один куплет",
            done: self == .done, canReplace: true, closed: false
        )
    }
}

/// Вечерняя игра без сервера: `-section evening -groupsDemo admin -missionsDemo <состояние>`. Имена выдуманные.
enum MissionsDemo: String {
    case lobby, guess, reveal, results

    static let mode = UserDefaults.standard.string(forKey: "missionsDemo").flatMap { MissionsDemo(rawValue: $0) }

    private static let ivan = BluffState.Named(id: "demo-ivan", name: "Иван")
    private static let maks = BluffState.Named(id: "demo-max", name: "Макс")
    private static let anna = BluffState.Named(id: "demo-anna", name: "Анна")
    private static let yulia = BluffState.Named(id: "demo-yulia", name: "Юля")
    private static let oleg = BluffState.Named(id: "demo-oleg", name: "Олег")
    private static let sveta = BluffState.Named(id: "demo-guest", name: "Света")

    private static let text = "Пусть Юля изобразит в очереди голос любого зверя"

    var game: MissionsState {
        switch self {
        case .lobby:
            var state = base(.lobby)
            state.canStart = true
            state.done = 4
            state.mine = MissionsState.Mine(done: true)
            return state
        case .guess:
            var state = base(.guess, left: 14, total: 20)
            state.text = Self.text
            state.people = [Self.anna, Self.maks, Self.oleg]
            state.picked = Self.anna.id
            state.canPick = true
            return state
        case .reveal:
            var state = base(.reveal)
            state.text = Self.text
            state.reveal = MissionsState.Reveal(author: Self.anna, points: 3, guessed: [Self.ivan, Self.sveta], voters: 5)
            state.gain = MissionsState.Gain(points: 1)
            return state
        case .results:
            var state = base(.finished)
            state.results = [
                Self.result(1, Self.ivan, 7, 6),
                Self.result(2, Self.anna, 5, 4),
                Self.result(3, Self.maks, 4, 2),
                Self.result(4, Self.yulia, 3, 1),
                Self.result(5, Self.sveta, 2, nil),
                Self.result(6, Self.oleg, 1, 0),
            ]
            state.counted = true
            state.failed = [MissionsState.Failed(text: "Пусть Макс скажет в кафе слово «пингвин»", author: Self.oleg)]
            return state
        }
    }

    private static func result(_ place: Int, _ person: BluffState.Named, _ score: Int, _ points: Int?) -> BluffState.Result {
        BluffState.Result(id: person.id, name: person.name, guest: points == nil, score: score, place: place, cupPoints: points)
    }

    private func base(_ phase: MissionsState.Phase, left: Int = 0, total: Int = 0) -> MissionsState {
        let players = [Self.ivan, Self.maks, Self.anna, Self.yulia, Self.oleg, Self.sveta].map { person in
            BluffState.Player(id: person.id, name: person.name, guest: person.id == Self.sveta.id)
        }
        return MissionsState(
            id: "demo",
            phase: phase,
            round: phase == .lobby ? -1 : 1,
            rounds: phase == .lobby ? 0 : 4,
            left: left,
            total: total,
            players: players,
            code: "K7MQ2",
            play: "/play/K7MQ2",
            tv: "/tv/SNOW27",
            canManage: true,
            hostId: Self.ivan.id,
            minPlayers: 3,
            me: Self.ivan
        )
    }
}
