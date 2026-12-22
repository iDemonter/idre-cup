import Foundation

// Архив катания профиля: дни, спуски и подъёмы, пройденные трассы. Раздел «Мои сезоны».
// Запросы и поля: server/API.md, раздел «Мои сезоны». Единицы — метры, секунды, м/с; времена — секунды с 1970.

/// Ссылка на день: одинакова во всех ответах архива.
struct RideDayRef: Decodable, Hashable {
    let id: String
    /// «2026-11-16» по времени места.
    let date: String
    /// Курорт каталога или nil для дня вне каталога.
    let resort: String?
    /// Название места для показа: «Idre Fjäll», «Другое место».
    let place: String
}

/// Трасса в ответах архива: «idre:28», «28», «Carvingsvängen».
struct RideTrailRef: Decodable, Hashable {
    let id: String
    let label: String?
    let name: String?

    /// «28 Carvingsvängen».
    var title: String { Archive.trailTitle(label: label, name: name) }
}

/// День катания: запись на пару «местная дата + место».
struct RideDay: Decodable, Identifiable, Hashable {
    let id: String
    let date: String
    /// Пояс места: по нему показывается время спусков.
    let timeZone: String?
    let resort: String?
    let place: String
    /// Центр катания: только у дня вне каталога.
    let lat: Double?
    let lon: Double?
    let vertical: Double
    let runs: Int
    let lifts: Int?
    let topSpeed: Double
    /// Путь на спусках и весь путь.
    let distance: Double
    let totalDistance: Double?
    let movingTime: Double?
    /// Только в ответе одного дня: время на подъёмах и номер (index) спуска с лучшей скоростью.
    let liftTime: Double?
    let bestRun: Int?

    var ref: RideDayRef { RideDayRef(id: id, date: date, resort: resort, place: place) }
}

/// GET /v1/profile/seasons: сезоны, в которых есть дни, и итог за всё время.
struct MySeasonsReply: Decodable {
    struct Season: Decodable, Identifiable, Hashable {
        /// Год начала сезона: «2026» для 2026/27.
        let id: String
        let name: String
        let days: Int
        let vertical: Double
        let runs: Int

        init(id: String, name: String, days: Int, vertical: Double, runs: Int) {
            self.id = id
            self.name = name
            self.days = days
            self.vertical = vertical
            self.runs = runs
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try Archive.text(container, .id)
            name = try container.decode(String.self, forKey: .name)
            days = try container.decode(Int.self, forKey: .days)
            vertical = try container.decode(Double.self, forKey: .vertical)
            runs = try container.decode(Int.self, forKey: .runs)
        }

        private enum CodingKeys: String, CodingKey {
            case id, name, days, vertical, runs
        }
    }

    struct Totals: Decodable {
        let days: Int
        let vertical: Double
        let runs: Int
    }

    /// Сезон, в котором сегодня: он есть в списке всегда, даже без дней.
    let current: String
    /// От нового к старому.
    let seasons: [Season]
    let all: Totals

    init(current: String, seasons: [Season], all: Totals) {
        self.current = current
        self.seasons = seasons
        self.all = all
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        current = try Archive.text(container, .current)
        seasons = try container.decode([Season].self, forKey: .seasons)
        all = try container.decode(Totals.self, forKey: .all)
    }

    private enum CodingKeys: String, CodingKey {
        case current, seasons, all
    }
}

/// GET /v1/profile/seasons/:season: экран «Мои сезоны» целиком. `:season` — год начала или `all`.
struct MySeasonReply: Decodable {
    struct Season: Decodable {
        /// «Всё время» у `all`, иначе «2026/27».
        let name: String
    }

    struct Resort: Decodable, Hashable {
        /// nil — вне каталога.
        let id: String?
        let name: String
        let days: Int
    }

    struct Totals: Decodable {
        /// Дни на склоне: число разных дат.
        let days: Int
        let vertical: Double
        let runs: Int
        let lifts: Int?
        let distance: Double
        let totalDistance: Double?
        let movingTime: Double?
        let topSpeed: Double
        let topSpeedDay: RideDayRef?
        /// Чаще всего посещённые сверху.
        let resorts: [Resort]
    }

    struct DayRecord: Decodable {
        let value: Double
        let day: RideDayRef
    }

    struct TrailRecord: Decodable {
        let seconds: Double
        let trail: RideTrailRef
        let start: Double?
        let day: RideDayRef
    }

    struct Records: Decodable {
        let vertical: DayRecord?
        let runs: DayRecord?
        let trailTime: TrailRecord?
    }

    struct Trail: Decodable, Identifiable {
        let id: String
        let label: String?
        let name: String?
        let resort: String?
        let place: String?
        let passes: Int
        /// Лучшее время, с.
        let best: Double?

        var title: String { Archive.trailTitle(label: label, name: name) }
    }

    let season: Season
    let totals: Totals
    let records: Records?
    /// От новых к старым.
    let days: [RideDay]
    /// Чаще пройденные сверху.
    let trails: [Trail]
}

/// GET /v1/profile/days/:id: день для просмотра.
struct RideDayReply: Decodable {
    /// Пройденная на спуске трасса и зачётное время по створам.
    struct Pass: Decodable {
        let id: String
        let label: String?
        let name: String?
        let seconds: Double

        var title: String { Archive.trailTitle(label: label, name: name) }
    }

    struct LiftInfo: Decodable {
        let name: String?
        /// Как в OpenStreetMap: chair_lift, t-bar, gondola…
        let kind: String?
    }

    struct Segment: Decodable, Identifiable {
        /// Порядок с 0.
        let index: Int
        /// run или lift.
        let kind: String
        let start: Double
        let end: Double
        let vertical: Double
        let distance: Double
        let topSpeed: Double
        let trails: [Pass]?
        let lift: LiftInfo?

        var id: Int { index }
        var isRun: Bool { kind == "run" }
    }

    /// Трек дня для повтора: точки `[t, lat, lon]`, как в /v1/replay.
    struct Track: Decodable {
        let points: [[Double]]
    }

    let day: RideDay
    let segments: [Segment]
    let track: Track?
}

/// GET /v1/profile/trails/:trail: история по трассе.
struct TrailHistoryReply: Decodable {
    struct Trail: Decodable {
        let id: String
        let label: String?
        let name: String?
        let resort: String?
        let place: String?
        /// green, blue, red, black. У трасс Idre сервер её не знает: цвет берётся из данных приложения.
        let difficulty: String?
        let length: Double?
    }

    struct Pass: Decodable, Identifiable {
        let day: RideDayRef
        let start: Double
        let seconds: Double
        /// Какой по счёту спуск за тот день.
        let run: Int?
        let best: Bool?

        var id: Double { start }
    }

    let trail: Trail
    let passes: Int
    let best: Double?
    let average: Double?
    /// От новых к старым.
    let list: [Pass]
}

/// Что известно о загрузке экрана архива.
enum Loadable<Value> {
    case loading
    case failed(ApiFailure)
    case loaded(Value)

    var value: Value? {
        if case .loaded(let value) = self { return value }
        return nil
    }
}

enum Archive {
    /// «28 Carvingsvängen»; у трассы без номера — только имя.
    static func trailTitle(label: String?, name: String?) -> String {
        let parts = [label, name].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "Трасса" : parts.joined(separator: " ")
    }

    /// Идентификатор сезона сервер пишет строкой; число тоже принимаем.
    static func text<Key: CodingKey>(_ container: KeyedDecodingContainer<Key>, _ key: Key) throws -> String {
        if let text = try? container.decode(String.self, forKey: key) { return text }
        return String(try container.decode(Int.self, forKey: key))
    }

    /// Кусок адреса: двоеточие в «idre:28» и всё необычное кодируется.
    static func escaped(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    /// Код ошибки «ответ пришёл, но не разобран» (API.send).
    static let unreadable = "bad_reply"

    /// Ошибка запроса в виде, который показывает экран. Неизвестная ошибка — не «нет связи»: о сети говорит только API.
    static func failure(_ error: Error) -> ApiFailure {
        (error as? ApiFailure) ?? ApiFailure(code: "unknown", message: "Что-то пошло не так. Попробуйте ещё раз.")
    }

    /// Модель курорта для повтора и цветов трасс. Idre в каталоге сервера — «idre-fjall», в приложении — «idre».
    static func model(for resort: String?) -> ResortModel? {
        guard let resort else { return nil }
        if resort.hasPrefix("idre") {
            return ResortModel.idre(data: PisteData.load(), terrain: TerrainData.load())
        }
        return ResortModel.load(resort)
    }

    /// Сложность трассы из данных приложения: по надписи на значке («28», «H6»).
    static func difficulty(of label: String?, resort: String?) -> String? {
        guard let label, let resort else { return nil }
        // Только линии трасс: рельеф и окружение модели для цвета не нужны.
        let pistes = PisteData.load(resort.hasPrefix("idre") ? "pistes" : "pistes-\(ResortModel.aliases[resort] ?? resort)").pistes
        return pistes.first { $0.label && pisteLabel($0) == label }?.difficulty
            ?? pistes.first { pisteLabel($0) == label }?.difficulty
    }

    private static func pisteLabel(_ piste: Piste) -> String {
        if piste.resort == "himmel", let number = piste.number { return Format.trail(number) }
        return piste.badgeText
    }

    /// «красная» для надстрочника трассы.
    static func difficultyName(_ difficulty: String?) -> String? {
        switch difficulty {
        case "green": return "зелёная"
        case "blue": return "синяя"
        case "red": return "красная"
        case "black": return "чёрная"
        default: return nil
        }
    }

    /// Подъёмник без имени: «Кресельный подъёмник».
    static func liftTitle(_ lift: RideDayReply.LiftInfo?) -> String? {
        guard let lift else { return nil }
        if let name = lift.name, !name.isEmpty { return name }
        guard let kind = lift.kind else { return nil }
        switch LiftKind(osm: kind) {
        case .gondola: return "Гондола"
        case .chair: return "Кресельный подъёмник"
        case .platter: return "Бугель"
        case .tbar: return "Якорный подъёмник"
        case .carpet: return "Лента"
        }
    }
}

// MARK: - Запросы

extension Session {
    /// Сезоны, в которых есть дни, и итог за всё время.
    func mySeasons() async throws -> MySeasonsReply {
        if let demo = ArchiveDemo.mode { return try await demo.seasons() }
        return try await archive("/v1/profile/seasons")
    }

    /// Итоги, рекорды, дни и трассы сезона. `id` — год начала сезона или `all`.
    func mySeason(_ id: String) async throws -> MySeasonReply {
        if let demo = ArchiveDemo.mode { return try await demo.season(id) }
        return try await archive("/v1/profile/seasons/" + Archive.escaped(id))
    }

    /// Один день: итог, спуски и подъёмы, трек для повтора.
    func rideDay(_ id: String) async throws -> RideDayReply {
        if let demo = ArchiveDemo.mode { return try await demo.day(id) }
        return try await archive("/v1/profile/days/" + Archive.escaped(id))
    }

    /// История по трассе за сезон или за всё время (`season == nil`).
    func trailHistory(_ trail: String, season: String?) async throws -> TrailHistoryReply {
        if let demo = ArchiveDemo.mode { return try await demo.trail(trail) }
        var path = "/v1/profile/trails/" + Archive.escaped(trail)
        if let season, season != "all" { path += "?season=" + Archive.escaped(season) }
        return try await archive(path)
    }

    /// Ачивки: полученные, уровни и прогресс.
    func achievements() async throws -> AchievementsReply {
        if let demo = ArchiveDemo.mode { return try await demo.achievements() }
        return try await archive("/v1/profile/achievements")
    }

    /// Запрос архива с сервера. Для проверки снимков записывает, чем он кончился (ArchiveCheck).
    private func archive<Reply: Decodable>(_ path: String) async throws -> Reply {
        do {
            let reply: Reply = try await personal(path)
            ArchiveCheck.note("ok \(path)")
            return reply
        } catch {
            // Отменённый запрос (экран закрыли) — не сбой загрузки.
            if !Task.isCancelled { ArchiveCheck.note("failed \(Archive.failure(error).code) \(path)") }
            throw error
        }
    }
}

/// Проверка снимков экрана (`-archiveCheck YES`): чем кончился каждый запрос архива, по строке на запрос
/// в Documents/archive-check.txt. Шаг снимков читает файл и не даёт экрану ошибки сойти за снимок с данными.
enum ArchiveCheck {
    private static let isOn = UserDefaults.standard.bool(forKey: "archiveCheck")

    static func note(_ line: String) {
        guard isOn, let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let file = folder.appendingPathComponent("archive-check.txt")
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}

// MARK: - Даты и время архива

extension Format {
    private static func isoDay(_ iso: String) -> Date? {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        return parser.date(from: iso)
    }

    private static func printed(_ date: Date, _ pattern: String, zone: TimeZone?) -> String {
        let printer = DateFormatter()
        printer.calendar = Calendar(identifier: .gregorian)
        printer.locale = russian
        printer.timeZone = zone ?? TimeZone(identifier: "UTC")
        printer.dateFormat = pattern
        return printer.string(from: date)
    }

    /// «16 ноября 2026» из «2026-11-16».
    static func dateLong(_ iso: String) -> String {
        isoDay(iso).map { printed($0, "d MMMM yyyy", zone: nil) } ?? iso
    }

    /// «16 нояб. 2026» из «2026-11-16».
    static func dateShort(_ iso: String) -> String {
        isoDay(iso).map { printed($0, "d MMM yyyy", zone: nil) } ?? iso
    }

    /// «16 нояб.» из «2026-11-16»: подписи оси графика.
    static func dateBrief(_ iso: String) -> String {
        isoDay(iso).map { printed($0, "d MMM", zone: nil) } ?? iso
    }

    /// Время по часам места: «14:52». Пояс — из записи дня; у курортов каталога это Швеция.
    static func clock(_ seconds: Double, zone: String?) -> String {
        let place = zone.flatMap { TimeZone(identifier: $0) } ?? TimeZone(identifier: "Europe/Stockholm")
        return printed(Date(timeIntervalSince1970: seconds), "HH:mm", zone: place)
    }

    /// «13-й».
    static func ordinal(_ number: Int) -> String {
        "\(number)-й"
    }
}
