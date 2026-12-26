import Foundation
import Security

// Ответы сервера. Описание запросов: server/API.md.

struct HomePoint: Codable, Equatable {
    let lat: Double
    let lon: Double
}

struct CupInfo: Codable, Equatable {
    let id: String
    var name: String
    var code: String
    var startsOn: String?
    var days: Int
    var prize: String?
    var geofence: Bool
    var home: HomePoint?
}

struct Person: Codable, Equatable, Identifiable {
    let id: String
    var name: String
    var isAdmin: Bool
    /// Номер версии аватара или nil, если его нет.
    var avatar: Int?
    /// Детский профиль: за скорость и время очков не получает. Прежний сервер поля не присылает.
    var kid: Bool? = nil

    var isKid: Bool { kid == true }
}

struct EntryReply: Decodable {
    let cup: CupInfo
    let me: Person
    let token: String
}

struct MeReply: Codable {
    var cup: CupInfo
    var me: Person
    var participants: [Person]
    /// Мой личный план. Его даёт и профиль (GET /v1/profile); здесь он нужен серверу без профилей.
    var plan: FamilyPlan? = nil
}

struct CupReply: Decodable {
    let cup: CupInfo
}

/// Профиль: один человек. Живёт отдельно от кубка, у него свои треки, аватар и телефоны.
struct Profile: Codable, Equatable {
    let id: String
    var name: String
    /// Номер версии аватара или nil, если его нет.
    var avatar: Int?
    /// Это профиль ребёнка: его создал и ведёт взрослый.
    var isKid: Bool

    init(id: String, name: String, avatar: Int?, isKid: Bool = false) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.isKid = isKid
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, avatar
        case isKid = "kid"
    }

    // Остальные поля профиля (например, createdAt) приложению не нужны и не читаются.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        avatar = try? container.decode(Int.self, forKey: .avatar)
        isKid = (try? container.decode(Bool.self, forKey: .isKid)) ?? false
    }
}

/// Группа профиля. Пока группа — это кубок: `cup` — он сам, `me` — я в нём (имя может отличаться от имени профиля).
struct CupEntry: Codable, Equatable, Identifiable {
    var cup: CupInfo
    var me: Person
    /// Выбрана на этом телефоне.
    var active: Bool

    var id: String { cup.id }
}

/// GET /v1/profile: я и мои группы.
struct ProfileReply: Codable {
    var profile: Profile
    var cups: [CupEntry]
    var activeCup: String?
    /// Личный план профиля (жильё, занятия детей): есть только у тех, кому его положили на сервере.
    var plan: FamilyPlan? = nil
}

/// Ответ запросов, которые выдают ключ профиля: вход через Apple, профиль без Apple, код возврата.
struct ProfileEntryReply: Decodable {
    /// Только у входа через Apple: signed_in, linked или created.
    let result: String?
    let profile: Profile
    let cups: [CupEntry]
    let activeCup: String?
    let plan: FamilyPlan?
    let token: String
}

struct CupsReply: Decodable {
    let cups: [CupEntry]
    let activeCup: String?
}

/// Создание группы или вход в неё с уже имеющимся ключом.
struct GroupEntryReply: Decodable {
    let cup: CupInfo
    let me: Person
}

/// Одноразовое значение входа через Apple: `requestNonce` уходит в запрос к Apple, `nonce` — обратно на сервер.
struct AppleNonce: Decodable {
    let nonce: String
    let requestNonce: String
}

/// Телефоны профиля и способы входа.
struct DevicesReply: Decodable, Equatable {
    struct Device: Decodable, Equatable, Identifiable {
        let id: String
        /// Как телефон назвал себя при входе; у прежних ключей имени нет.
        let name: String?
        /// Секунды с 1970.
        let createdAt: Double?
        let lastUsedAt: Double?
        /// Этот телефон.
        let current: Bool
    }

    struct Login: Decodable, Equatable {
        /// apple (позже google).
        let provider: String
    }

    let devices: [Device]
    let logins: [Login]
}

struct DayRow: Decodable, Identifiable {
    let id: String
    let name: String
    /// м/с
    let topSpeed: Double
    let vertical: Double
    let runs: Int
    let distance: Double
    let speedPlace: Int?
    let speedPoints: Int
    let volumePlace: Int?
    let volumePoints: Int
    let points: Int
    /// Короны на конец дня и выигранные автогонки. На старом сервере этих полей нет.
    let crowns: Int?
    let raceWins: Int?
    /// Очки дуэлей за день: плюс за победы, минус за поражения.
    let duelPoints: Int?
    /// Очки за события дня и метры, которые «двойной счёт» добавил в объём.
    let eventPoints: Int?
    let bonusVertical: Double?
    /// Парный день: с кем в паре (nil у одиночки) и бонус пары.
    let partner: String?
    let pairPoints: Int?
    /// Очки за паровозы и за ставки на чужие дуэли. На старом сервере этих полей нет.
    let trainPoints: Int?
    let betPoints: Int?
    /// Ребёнок: очков и места за скорость у него нет, сама скорость не приходит.
    var kid: Bool? = nil
}

/// Паровоз: трое и больше начали одну трассу в пределах минуты.
struct TrainRun: Decodable, Identifiable {
    let number: Int
    let name: String
    let start: Double
    let riders: [String]
    /// Очки каждому в составе.
    let points: Int
    var id: String { "\(number)-\(Int(start))" }
}

/// Пара парного дня: её очки (сумма очков дня обоих; одиночка за двоих), место и бонус каждому.
struct DayPair: Decodable {
    let ids: [String]
    let names: [String]
    let score: Int
    let place: Int
    let bonus: Int
}

/// Моя пройденная трасса за день: по ней «Главная» подписывает спуск.
struct MyTrail: Decodable {
    let number: Int
    let name: String
    /// Секунды с 1970.
    let start: Double
    let end: Double
    let seconds: Double
}

struct CrownRow: Decodable, Identifiable {
    struct Holder: Decodable {
        let id: String
        let name: String?
        let seconds: Double
    }

    let number: Int
    let name: String
    let holder: Holder?
    /// Моё лучшее время на трассе, секунды.
    let mine: Double?

    var id: Int { number }
}

struct CrownsReply: Decodable {
    let trails: [CrownRow]
}

/// Зачёт сезона: все курорты, очки копятся весь сезон.
struct SeasonReply: Decodable {
    struct Rules: Decodable {
        let dayPoints: Int
        let verticalPer: Int
        let verticalMax: Int
        let meetPoints: Int
        let crownPoints: Int
    }

    struct Day: Decodable, Identifiable {
        let date: String
        let resorts: [String]
        let vertical: Double
        let runs: Int
        let topSpeed: Double
        let met: Bool
        let points: Int
        var id: String { date }
    }

    struct Row: Decodable, Identifiable {
        let id: String
        let name: String
        let place: Int
        let points: Int
        let days: Int
        let vertical: Double
        let runs: Int
        let topSpeed: Double
        let bestDay: Double
        let resorts: [String]
        let meets: Int
        let crowns: Int
        let history: [Day]
        /// Ребёнок: скорость не приходит.
        var kid: Bool? = nil
    }

    struct Crown: Decodable, Identifiable {
        let trail: String
        let label: String?
        let name: String?
        let resort: String
        let holder: CrownRow.Holder
        let mine: Double?
        var id: String { trail }
    }

    let from: String
    let to: String
    let rules: Rules
    let rows: [Row]
    let crowns: [Crown]
}

struct DayReply: Decodable {
    let date: String
    let dayNumber: Int?
    let multiplier: Int
    /// Пары, если сегодня парный день.
    let pairs: [DayPair]?
    let myTrails: [MyTrail]?
    let rows: [DayRow]
    /// Паровозы дня.
    let trains: [TrainRun]?
    /// Кто сегодня катается на другом курорте: без очков кубка.
    let elsewhere: [Elsewhere]?
}

struct Elsewhere: Decodable, Identifiable {
    let id: String
    let name: String
    let resort: String
    let vertical: Double
    let runs: Int
    let topSpeed: Double
}

struct StandingRow: Decodable, Identifiable {
    let id: String
    let name: String
    let points: Int
    let days: [Int]
    let place: Int
    /// Какой день (номер в days) закрыт джокером. На старом сервере поля нет.
    let joker: Int?
}

/// Майки: у кого какая. nil, если лидера нет или лидеров несколько.
struct Jerseys: Decodable {
    let leader: String?
    let crowns: String?
    let volume: String?
}

struct StandingsReply: Decodable {
    let today: String
    let dates: [String]
    let rows: [StandingRow]
    let jerseys: Jerseys?
}

/// Где сейчас участник: его последняя точка за 15 минут.
struct LivePosition: Decodable, Identifiable, Equatable {
    let id: String
    let name: String?
    let t: Double
    let lat: Double
    let lon: Double
}

struct LiveReply: Decodable {
    let positions: [LivePosition]
}

/// Дуэль один на один. Значения сторон: гонка в секундах, скорость в м/с, выносливость в метрах.
struct Duel: Decodable, Identifiable, Equatable {
    struct Side: Decodable, Equatable {
        let id: String
        let name: String
        let value: Double?
    }

    struct Trail: Decodable, Equatable {
        let number: Int
        let name: String
    }

    let id: String
    /// race, speed или endurance.
    let kind: String
    let trail: Trail?
    let minutes: Int
    let stake: Int
    /// pending, active, counting, finished, declined, cancelled или expired.
    let status: String
    let createdAt: Double
    let answerBy: Double?
    let startsAt: Double?
    let endsAt: Double?
    let challenger: Side
    let opponent: Side
    let winner: String?
    /// Ставки зрителей. На старом сервере поля нет.
    let bets: Bets?

    struct Bets: Decodable, Equatable {
        struct Entry: Decodable, Equatable, Identifiable {
            let id: String
            let name: String
            /// На кого поставил: id участника дуэли.
            let pick: String
            /// Итог ставки: +1, −1 или 0 при ничьей; nil, пока дуэль не закончена.
            let points: Int?
        }
        /// Принимаются ли ставки сейчас.
        let open: Bool
        let closesAt: Double?
        let stake: Int
        /// Сколько ставок на вызвавшего и на соперника.
        let challenger: Int
        let opponent: Int
        /// На кого поставил я.
        let mine: String?
        let list: [Entry]
    }
}

struct DuelsReply: Decodable {
    /// Время сервера, секунды с 1970: по нему телефон ведёт отсчёт.
    let now: Double
    let stake: Int
    let answerMinutes: Int
    /// Вид дуэли → сколько минут она может длиться.
    let minutes: [String: [Int]]
    /// Сколько дуэлей мне осталось сегодня.
    let left: Int
    let duels: [Duel]
}

struct DuelReply: Decodable {
    let duel: Duel
}

/// Событие дня: короткое задание для всего кубка. Виды: double, best, explore, hunt.
struct GameEvent: Decodable, Identifiable, Equatable {
    struct Entry: Decodable, Equatable {
        let id: String
        let name: String
        /// Что показал за время события: метры (double), м/с (best, hunt) или номер трассы (explore).
        let value: Double?
        /// Что надо превзойти, м/с.
        let goal: Double?
        let done: Bool
        let leader: Bool?
    }

    struct Award: Decodable, Equatable {
        let id: String
        let name: String
        let points: Int
    }

    let id: String
    let kind: String
    /// active, counting или finished.
    let status: String
    let startsAt: Double
    let endsAt: Double
    let minutes: Int
    let points: Int?
    let leader: String?
    let entries: [Entry]
    let awards: [Award]
}

struct EventsReply: Decodable {
    let now: Double
    /// Сколько событий ещё будет сегодня. Их время сервер не раскрывает.
    let upcoming: Int
    let events: [GameEvent]
}

struct EventReply: Decodable {
    let event: GameEvent
}

/// Игра из `/v1/games`: викторина. Имя и поля остались от прежней «Реакции»: её начинают только старые сборки.
struct ReactionGame: Decodable, Identifiable {
    struct Mine: Decodable {
        let times: [Double?]
        let score: Double
    }

    struct Result: Decodable, Identifiable {
        let id: String
        let name: String
        let score: Double
        let times: [Double?]
        let place: Int
        let points: Int
    }

    let id: String
    let kind: String
    /// open или finished.
    let status: String
    let day: String
    let closesAt: Double
    /// Задержка до зелёного в каждом раунде, мс.
    let delays: [Double]
    let falseStartMs: Double
    /// Кто уже сыграл.
    let played: [String]
    let mine: Mine?
    let results: [Result]
    /// Состояние викторины (только у kind == "quiz").
    let quiz: QuizState?
}

/// Викторина в данный момент. Фазы: intro, question, reveal, finished.
struct QuizState: Decodable {
    struct Question: Decodable {
        let text: String
        let options: [String]
    }

    struct Answer: Decodable {
        let choice: Int
        let ms: Double
        let points: Int
    }

    struct Score: Decodable, Identifiable {
        let id: String
        let name: String
        let score: Int
    }

    let phase: String
    let index: Int
    let count: Int
    /// Сколько секунд осталось до следующей фазы.
    let left: Int
    let question: Question?
    let answered: Int?
    let correct: Int?
    let counts: [Int]?
    let mine: Answer?
    let scores: [Score]
}

struct GamesReply: Decodable {
    let now: Double
    /// Путь страницы для телевизора: /tv/<код кубка>.
    let tv: String?
    let games: [ReactionGame]
    /// «Блеф»: идущая партия или последняя за сегодня. Прежний сервер поля не присылает.
    var bluff: BluffSummary?
    /// «Тайные задания» на сегодня; nil — их не раздавали или сервер прежний.
    var missions: MissionsSummary?
}

struct GameReply: Decodable {
    let game: ReactionGame
}

/// Треки всех за день для повтора на модели. Точка: [секунды с 1970, широта, долгота], раз в 5 секунд.
struct ReplayReply: Decodable {
    struct Track: Decodable, Identifiable {
        let id: String
        let name: String
        let points: [[Double]]
    }

    let date: String
    let tracks: [Track]
}

/// Итоги дня для вечерней церемонии.
struct Ceremony: Decodable {
    struct Best: Decodable {
        let name: String
        let value: Double
    }

    struct Crown: Decodable, Identifiable {
        let number: Int
        let name: String
        let holder: String
        let seconds: Double
        let from: String?

        var id: Int { number }
    }

    struct DuelResult: Decodable {
        let kind: String
        let trail: Int?
        let challenger: String
        let opponent: String
        let winner: String?
        let stake: Int
    }

    struct Award: Decodable {
        let name: String
        let points: Int
    }

    struct EventResult: Decodable {
        let kind: String
        let awards: [Award]
    }

    struct GameRow: Decodable {
        let name: String
        let place: Int
        let points: Int
        let score: Double
    }

    struct Standing: Decodable {
        let name: String
        let points: Int
        let place: Int
    }

    struct Row: Decodable {
        let name: String
        let points: Int
        let runs: Int
    }

    /// Антиприз: шуточная награда по трекам дня, очков не даёт.
    struct Antiprize: Decodable, Identifiable {
        /// lark, lastHero, tourist, lost, collector или slow.
        let kind: String
        let name: String
        /// Время (секунды с 1970), минуты, метры, число трасс или м/с — по виду.
        let value: Double
        var id: String { kind }
    }
    /// На старом сервере антипризов и паровозов нет.
    let antiprizes: [Antiprize]?
    let trains: [TrainRun]?
    let date: String
    let dayNumber: Int?
    let rows: [Row]
    let fastest: Best?
    let vertical: Best?
    let runs: Best?
    let crowns: [Crown]
    let duels: [DuelResult]
    let events: [EventResult]
    let games: [[GameRow]]
    let pairs: [DayPair]?
    let standings: [Standing]
    let jerseys: [String: String?]
}

struct RestoreCode: Decodable, Identifiable {
    let code: String
    let name: String
    let hours: Int

    var id: String { code }
}

struct TracksReply: Decodable {
    let last: Double?
    /// Сколько точек пачки оказались новыми. Только в ответе на отправку.
    let saved: Int?
}

struct AvatarReply: Decodable {
    let avatar: Int?
}

struct OkReply: Decodable {
    let ok: Bool?
}

/// Ошибка с текстом, который можно показать человеку.
struct ApiFailure: LocalizedError {
    let code: String
    let message: String
    /// Подробности отказа «имя занято» (`name_taken`): название группы и занятое в ней имя.
    var groupName: String?
    var takenName: String?

    var errorDescription: String? { message }

    static let offline = ApiFailure(code: "network", message: "Нет связи с сервером")
}

/// Запросы к серверу Idre Cup.
struct API {
    let base: URL
    var token: String?

    private struct Failure: Decodable {
        struct Named: Decodable {
            let name: String?
        }

        let error: String
        let message: String?
        /// Только у отказа «имя занято»: группа и занятое имя.
        let group: Named?
        let name: String?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            error = try container.decode(String.self, forKey: .error)
            message = try? container.decode(String.self, forKey: .message)
            group = try? container.decode(Named.self, forKey: .group)
            name = try? container.decode(String.self, forKey: .name)
        }

        private enum CodingKeys: String, CodingKey {
            case error, message, group, name
        }
    }

    private func makeRequest(_ method: String, _ path: String) -> URLRequest {
        var request = URLRequest(url: URL(string: path, relativeTo: base) ?? base)
        request.httpMethod = method
        request.timeoutInterval = 20
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ApiFailure.offline
        }
        guard let http = response as? HTTPURLResponse else { throw ApiFailure.offline }
        guard (200..<300).contains(http.statusCode) else {
            if let failure = try? JSONDecoder().decode(Failure.self, from: data) {
                throw ApiFailure(
                    code: failure.error,
                    message: failure.message ?? "Сервер ответил ошибкой",
                    groupName: failure.group?.name,
                    takenName: failure.name
                )
            }
            throw ApiFailure(code: "http_\(http.statusCode)", message: "Сервер ответил ошибкой \(http.statusCode)")
        }
        return data
    }

    /// Запрос с телом JSON (или без тела) и разбором ответа.
    func send<Reply: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> Reply {
        var request = makeRequest(method, path)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data = try await perform(request)
        do {
            return try JSONDecoder().decode(Reply.self, from: data)
        } catch {
            throw ApiFailure(code: "bad_reply", message: "Сервер ответил непонятно. Возможно, приложение пора обновить")
        }
    }

    /// `path` — чей аватар: свой или ребёнка.
    func uploadAvatar(_ jpeg: Data, to path: String = "/v1/me/avatar") async throws -> Int? {
        var request = makeRequest("PUT", path)
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.httpBody = jpeg
        let data = try await perform(request)
        return (try? JSONDecoder().decode(AvatarReply.self, from: data))?.avatar
    }

    func avatar(of id: String, version: Int) async throws -> Data {
        try await perform(makeRequest("GET", "/v1/participants/\(id)/avatar?v=\(version)"))
    }

    /// Своя картинка: работает и у профиля без группы.
    func ownAvatar(version: Int) async throws -> Data {
        try await perform(makeRequest("GET", "/v1/profile/avatar?v=\(version)"))
    }

    /// Картинка своего ребёнка: он может быть и не в той группе, что выбрана на телефоне.
    func kidAvatar(of id: String, version: Int) async throws -> Data {
        try await perform(makeRequest("GET", "/v1/profile/kids/\(id)/avatar?v=\(version)"))
    }
}

/// Токен устройства в связке ключей: переживает обновление приложения.
/// Место и имя записи не менять: по ним новая сборка находит ключ, с которым человек вошёл в прежней.
enum Keychain {
    private static let service = "com.idemonter.idrecup"
    private static let account = "device-token"

    /// Что ответила связка ключей.
    enum Stored: Equatable {
        case token(String)
        /// Ключа нет: человек на этом телефоне не входил.
        case none
        /// Связка не ответила (телефон ещё не разблокирован после включения): есть ли ключ, неизвестно.
        case unavailable
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func read() -> Stored {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &item)
        if status == errSecItemNotFound { return .none }
        guard status == errSecSuccess, let data = item as? Data, let token = String(data: data, encoding: .utf8) else { return .unavailable }
        return .token(token)
    }

    static func saveToken(_ token: String) {
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }

    static func deleteToken() {
        SecItemDelete(query as CFDictionary)
    }
}
