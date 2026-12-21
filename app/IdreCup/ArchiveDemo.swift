import Foundation

/// Выдуманный архив катания для снимков экрана и проверки состояний: `-seasonsDemo full|empty|offline|unreadable|loading`.
/// Цифры сезона 2026/27 — как в макете «Мои сезоны» (Figma 156:6615); трассы и лифты настоящие, из данных курортов.
/// С этим параметром запросы архива на сервер не уходят (Archive.swift).
enum ArchiveDemo: String {
    /// Два сезона, два курорта и день вне каталога.
    case full
    /// Профиль есть, дней ещё нет.
    case empty
    /// Сервер не ответил.
    case offline
    /// Сервер ответил, но приложение ответ не разобрало.
    case unreadable
    /// Ответ не приходит: заготовки вместо списка.
    case loading

    static let mode = UserDefaults.standard.string(forKey: "seasonsDemo").flatMap { ArchiveDemo(rawValue: $0) }

    // MARK: - Ответы

    func seasons() async throws -> MySeasonsReply {
        try await gate()
        guard self == .full else {
            return MySeasonsReply(
                current: "2026",
                seasons: [MySeasonsReply.Season(id: "2026", name: "2026/27", days: 0, vertical: 0, runs: 0)],
                all: MySeasonsReply.Totals(days: 0, vertical: 0, runs: 0)
            )
        }
        let all = Self.days2026 + Self.days2025
        return MySeasonsReply(
            current: "2026",
            seasons: [
                Self.summary("2026", "2026/27", Self.days2026),
                Self.summary("2025", "2025/26", Self.days2025),
            ],
            all: MySeasonsReply.Totals(days: all.count, vertical: all.reduce(0) { $0 + $1.vertical }, runs: all.reduce(0) { $0 + $1.runs })
        )
    }

    func season(_ id: String) async throws -> MySeasonReply {
        try await gate()
        let name = id == "all" ? "Всё время" : id == "2025" ? "2025/26" : "2026/27"
        guard self == .full else { return Self.report(name: name, days: [], trails: [], record: nil) }
        switch id {
        case "2025": return Self.report(name: name, days: Self.days2025, trails: Self.trails2025, record: Self.record2025)
        case "all": return Self.report(name: name, days: Self.days2026 + Self.days2025, trails: Self.trails2026 + Self.trails2025, record: Self.record2026)
        default: return Self.report(name: name, days: Self.days2026, trails: Self.trails2026, record: Self.record2026)
        }
    }

    func day(_ id: String) async throws -> RideDayReply {
        try await gate()
        guard let day = (Self.days2026 + Self.days2025).first(where: { $0.id == id }) else {
            throw ApiFailure(code: "no_day", message: "Такого дня нет")
        }
        return id == Self.bestDayID ? Self.bestDay(day) : Self.plainDay(day)
    }

    func trail(_ id: String) async throws -> TrailHistoryReply {
        try await gate()
        if id == "idre:28" { return Self.carving }
        guard let trail = (Self.trails2026 + Self.trails2025).first(where: { $0.id == id }) else {
            throw ApiFailure(code: "no_trail", message: "Такой трассы нет")
        }
        return Self.plainTrail(trail)
    }

    private func gate() async throws {
        switch self {
        case .offline:
            throw ApiFailure.offline
        case .unreadable:
            throw ApiFailure(code: Archive.unreadable, message: "Сервер ответил непонятно. Возможно, приложение пора обновить")
        case .loading:
            try? await Task.sleep(for: .seconds(3_600))
            throw ApiFailure.offline
        case .full, .empty:
            return
        }
    }

    // MARK: - Дни

    static let bestDayID = "demo-2026-11-16"
    /// День вне каталога курортов: без модели и без названий трасс.
    static let offCatalogDayID = "demo-2026-02-22"

    private static func make(_ date: String, _ resort: String?, _ place: String, _ vertical: Double, _ runs: Int, _ kmh: Double, moving: Double? = nil, total: Double? = nil) -> RideDay {
        let distance = (vertical * 5.9).rounded()
        return RideDay(
            id: "demo-\(date)",
            date: date,
            timeZone: "Europe/Stockholm",
            resort: resort,
            place: place,
            lat: resort == nil ? 61.157 : nil,
            lon: resort == nil ? 13.263 : nil,
            vertical: vertical,
            runs: runs,
            lifts: runs,
            topSpeed: kmh / 3.6,
            distance: distance,
            totalDistance: total ?? (distance * 2.6).rounded(),
            movingTime: moving ?? (distance * 0.566).rounded(),
            liftTime: Double(runs) * 291,
            bestRun: nil
        )
    }

    /// 6 дней, 9 840 м, 71 спуск, 58 км, 9 ч 40 мин в движении.
    private static let days2026: [RideDay] = [
        make("2026-12-14", "hammarbybacken", "Hammarbybacken", 1_420, 17, 58.2),
        make("2026-12-06", "hammarbybacken", "Hammarbybacken", 980, 12, 55.0),
        make("2026-11-29", "hammarbybacken", "Hammarbybacken", 1_160, 8, 54.1),
        make("2026-11-16", "idre-fjall", "Idre Fjäll", 2_310, 14, 71.4, moving: 9_660, total: 38_600),
        make("2026-11-15", "idre-fjall", "Idre Fjäll", 1_870, 11, 66.3),
        make("2026-11-08", "idre-fjall", "Idre Fjäll", 2_100, 9, 63.7),
    ]

    /// 11 дней, 17 320 м, 128 спусков.
    private static let days2025: [RideDay] = [
        make("2026-04-05", "are", "Åre", 2_480, 13, 74.0),
        make("2026-04-04", "are", "Åre", 2_250, 12, 69.5),
        make("2026-03-14", "vemdalsskalet", "Vemdalsskalet", 1_760, 12, 64.2),
        make("2026-03-13", "vemdalsskalet", "Vemdalsskalet", 1_540, 11, 61.8),
        make("2026-02-22", nil, "Другое место", 1_380, 9, 59.3),
        make("2026-02-07", "hammarbybacken", "Hammarbybacken", 990, 13, 54.4),
        make("2026-01-24", "hammarbybacken", "Hammarbybacken", 1_050, 14, 56.0),
        make("2026-01-04", "idre-fjall", "Idre Fjäll", 2_020, 12, 66.9),
        make("2026-01-03", "idre-fjall", "Idre Fjäll", 1_890, 11, 65.1),
        make("2026-01-02", "idre-fjall", "Idre Fjäll", 1_240, 9, 60.2),
        make("2025-12-20", "hammarbybacken", "Hammarbybacken", 720, 12, 52.7),
    ]

    private static func summary(_ id: String, _ name: String, _ days: [RideDay]) -> MySeasonsReply.Season {
        MySeasonsReply.Season(id: id, name: name, days: days.count, vertical: days.reduce(0) { $0 + $1.vertical }, runs: days.reduce(0) { $0 + $1.runs })
    }

    // MARK: - Трассы

    private static func trail(_ id: String, _ label: String?, _ name: String, _ resort: String, _ place: String, _ passes: Int, _ best: Double) -> MySeasonReply.Trail {
        MySeasonReply.Trail(id: id, label: label, name: name, resort: resort, place: place, passes: passes, best: best)
    }

    private static let trails2026: [MySeasonReply.Trail] = [
        trail("idre:28", "28", "Carvingsvängen", "idre-fjall", "Idre Fjäll", 7, 52.0),
        trail("idre:11", "11", "Dalsbranten", "idre-fjall", "Idre Fjäll", 4, 21.4),
        trail("hammarbybacken:trysil", nil, "Trysil", "hammarbybacken", "Hammarbybacken", 12, 38.9),
        trail("idre:39", "39", "Glidaren", "idre-fjall", "Idre Fjäll", 5, 96.4),
        trail("idre:26", "26", "Svarten 2", "idre-fjall", "Idre Fjäll", 3, 61.8),
        trail("hammarbybacken:are", nil, "Åre", "hammarbybacken", "Hammarbybacken", 9, 31.2),
        trail("idre:20", "20", "Rödingen", "idre-fjall", "Idre Fjäll", 2, 88.5),
    ]

    private static let trails2025: [MySeasonReply.Trail] = [
        trail("idre:31", "31", "Turisten 1", "idre-fjall", "Idre Fjäll", 6, 71.3),
        trail("idre:1", "1", "Västbacken", "idre-fjall", "Idre Fjäll", 4, 92.0),
        trail("hammarbybacken:salen", nil, "Sälen", "hammarbybacken", "Hammarbybacken", 8, 19.6),
    ]

    private static var record2026: MySeasonReply.TrailRecord {
        MySeasonReply.TrailRecord(
            seconds: 52.0,
            trail: RideTrailRef(id: "idre:28", label: "28", name: "Carvingsvängen"),
            start: time("2026-11-16", "14:52"),
            day: days2026[3].ref
        )
    }

    private static var record2025: MySeasonReply.TrailRecord {
        MySeasonReply.TrailRecord(
            seconds: 71.3,
            trail: RideTrailRef(id: "idre:31", label: "31", name: "Turisten 1"),
            start: time("2026-01-04", "13:20"),
            day: days2025[7].ref
        )
    }

    // MARK: - Сезон

    private static func report(name: String, days: [RideDay], trails: [MySeasonReply.Trail], record: MySeasonReply.TrailRecord?) -> MySeasonReply {
        let fastest = days.max { $0.topSpeed < $1.topSpeed }
        var visits: [(resort: MySeasonReply.Resort, order: Int)] = []
        for day in days {
            if let index = visits.firstIndex(where: { $0.resort.id == day.resort && $0.resort.name == day.place }) {
                let old = visits[index].resort
                visits[index].resort = MySeasonReply.Resort(id: old.id, name: old.name, days: old.days + 1)
            } else {
                visits.append((MySeasonReply.Resort(id: day.resort, name: day.place, days: 1), visits.count))
            }
        }
        // Чаще всего посещённые сверху; при равенстве — где катались позже.
        let resorts = visits.sorted { ($0.resort.days, -$0.order) > ($1.resort.days, -$1.order) }.map(\.resort)
        let totals = MySeasonReply.Totals(
            days: Set(days.map(\.date)).count,
            vertical: days.reduce(0) { $0 + $1.vertical },
            runs: days.reduce(0) { $0 + $1.runs },
            lifts: days.reduce(0) { $0 + ($1.lifts ?? 0) },
            distance: days.reduce(0) { $0 + $1.distance },
            totalDistance: days.reduce(0) { $0 + ($1.totalDistance ?? 0) },
            movingTime: days.reduce(0) { $0 + ($1.movingTime ?? 0) },
            topSpeed: fastest?.topSpeed ?? 0,
            topSpeedDay: fastest?.ref,
            resorts: resorts
        )
        let records = MySeasonReply.Records(
            vertical: days.max { $0.vertical < $1.vertical }.map { MySeasonReply.DayRecord(value: $0.vertical, day: $0.ref) },
            runs: days.max { $0.runs < $1.runs }.map { MySeasonReply.DayRecord(value: Double($0.runs), day: $0.ref) },
            trailTime: record
        )
        return MySeasonReply(season: MySeasonReply.Season(name: name), totals: totals, records: records, days: days, trails: trails)
    }

    // MARK: - Один день

    /// 16 ноября в Idre: 14 спусков, 9 разных трасс, «28 Carvingsvängen» четыре раза — те же проходы, что в истории по трассе.
    private static func bestDay(_ day: RideDay) -> RideDayReply {
        // Номер трассы, имя, начало спуска, длительность, перепад, скорость (км/ч), зачётное время.
        let runs: [(String, String, String, Double, Double, Double, Double?)] = [
            ("39", "Glidaren", "09:44", 205, 142, 48.6, 96.4),
            ("28", "Carvingsvängen", "10:05", 152, 211, 62.3, 59.2),
            ("31", "Turisten 1", "10:27", 168, 176, 55.9, nil),
            ("20", "Rödingen", "10:49", 174, 207, 60.4, 88.5),
            ("21", "Snobbrännan", "11:12", 131, 188, 64.8, nil),
            ("28", "Carvingsvängen", "11:34", 147, 211, 65.1, 55.4),
            ("26", "Svarten 2", "11:58", 122, 196, 71.4, 61.8),
            ("29", "Mellanbacken", "12:22", 158, 172, 58.7, nil),
            ("11", "Dalsbranten", "12:46", 74, 96, 52.2, 21.4),
            ("28", "Carvingsvängen", "13:10", 149, 211, 64.0, 56.1),
            ("30", "Palmbacken", "13:36", 161, 169, 57.5, nil),
            ("11", "Dalsbranten", "14:02", 79, 96, 50.9, 23.0),
            ("28", "Carvingsvängen", "14:52", 141, 211, 67.7, 52.0),
            ("39", "Glidaren", "15:16", 212, 142, 47.3, nil),
        ]
        var segments: [RideDayReply.Segment] = []
        for (number, run) in runs.enumerated() {
            let start = time(day.date, run.2)
            let isSouth = run.0 == "11"
            segments.append(RideDayReply.Segment(
                index: segments.count,
                kind: "lift",
                start: start - 660,
                end: start - 660 + 291,
                vertical: run.4 + 3,
                distance: 1_050,
                topSpeed: 5,
                trails: [],
                lift: RideDayReply.LiftInfo(name: isSouth ? "Dalsliften" : number % 5 == 3 ? "Ost 6:an" : "Nord 6:an", kind: isSouth ? "platter" : "chair_lift")
            ))
            segments.append(RideDayReply.Segment(
                index: segments.count,
                kind: "run",
                start: start,
                end: start + run.3,
                vertical: run.4,
                distance: run.4 * 5.6,
                topSpeed: run.5 / 3.6,
                trails: [RideDayReply.Pass(id: "idre:\(run.0)", label: run.0, name: run.1, seconds: run.6 ?? run.3)].filter { _ in run.6 != nil || number % 2 == 0 },
                lift: nil
            ))
        }
        return RideDayReply(day: day, segments: segments, track: demoTrack(from: time(day.date, "09:33")))
    }

    /// Прочие дни: спуски и подъёмы по кругу. Вне каталога названий нет.
    private static func plainDay(_ day: RideDay) -> RideDayReply {
        let names: [(String?, String)]
        let lift: RideDayReply.LiftInfo?
        switch day.resort {
        case "hammarbybacken":
            names = [(nil, "Trysil"), (nil, "Åre"), (nil, "Sälen")]
            lift = RideDayReply.LiftInfo(name: "Sickla", kind: "t-bar")
        case "idre-fjall":
            names = [("28", "Carvingsvängen"), ("39", "Glidaren"), ("31", "Turisten 1"), ("1", "Västbacken")]
            lift = RideDayReply.LiftInfo(name: "Nord 6:an", kind: "chair_lift")
        case nil:
            names = []
            lift = nil
        default:
            names = []
            lift = RideDayReply.LiftInfo(name: nil, kind: "chair_lift")
        }
        let first = time(day.date, "10:02")
        let drop = day.vertical / Double(max(day.runs, 1))
        var segments: [RideDayReply.Segment] = []
        for number in 0..<day.runs {
            let start = first + Double(number) * 1_260
            segments.append(RideDayReply.Segment(
                index: segments.count,
                kind: "lift",
                start: start - 540,
                end: start - 540 + 291,
                vertical: drop + 2,
                distance: drop * 4.8,
                topSpeed: 4.5,
                trails: [],
                lift: lift
            ))
            let trail = names.isEmpty ? nil : names[number % names.count]
            segments.append(RideDayReply.Segment(
                index: segments.count,
                kind: "run",
                start: start,
                end: start + 96 + Double(number * 13 % 40),
                vertical: drop,
                distance: drop * 5.9,
                topSpeed: day.topSpeed * (number == day.runs / 2 ? 1 : 0.78 + Double(number * 7 % 20) / 100),
                trails: trail.map { [RideDayReply.Pass(id: "\(day.resort ?? "x"):\($0.1)", label: $0.0, name: $0.1, seconds: 38 + Double(number * 5 % 30))] } ?? [],
                lift: nil
            ))
        }
        return RideDayReply(day: day, segments: segments, track: nil)
    }

    /// Трек для повтора: демо-круги по северному склону Idre (DemoTrack), точка раз в 5 секунд.
    private static func demoTrack(from start: Double) -> RideDayReply.Track? {
        guard let terrain = TerrainData.load() else { return nil }
        let points = DemoTrack.make(data: PisteData.load(), terrain: terrain)
        guard let first = points.first else { return nil }
        let shift = start - first.time.timeIntervalSince1970
        let sparse = stride(from: 0, to: points.count, by: 5).map { index -> [Double] in
            [points[index].time.timeIntervalSince1970 + shift, points[index].latitude, points[index].longitude]
        }
        return RideDayReply.Track(points: sparse)
    }

    // MARK: - История по трассе

    /// «28 Carvingsvängen»: семь проходов из макета 156:6929, среднее 0:57,9.
    private static var carving: TrailHistoryReply {
        let late = days2026[3].ref
        let early = days2026[4].ref
        let list: [(RideDayRef, String, Double, Int)] = [
            (late, "14:52", 52.0, 13),
            (late, "13:10", 56.1, 10),
            (late, "11:34", 55.4, 6),
            (late, "10:05", 59.2, 2),
            (early, "14:20", 58.0, 9),
            (early, "12:05", 60.9, 5),
            (early, "10:30", 63.9, 2),
        ]
        return TrailHistoryReply(
            trail: TrailHistoryReply.Trail(id: "idre:28", label: "28", name: "Carvingsvängen", resort: "idre-fjall", place: "Idre Fjäll", difficulty: nil, length: 1_240),
            passes: list.count,
            best: 52.0,
            average: list.reduce(0) { $0 + $1.2 } / Double(list.count),
            list: list.map { TrailHistoryReply.Pass(day: $0.0, start: time($0.0.date, $0.1), seconds: $0.2, run: $0.3, best: $0.2 == 52.0) }
        )
    }

    private static func plainTrail(_ trail: MySeasonReply.Trail) -> TrailHistoryReply {
        let days = (days2026 + days2025).filter { $0.resort == trail.resort }
        let best = trail.best ?? 60
        var list: [TrailHistoryReply.Pass] = []
        for number in 0..<trail.passes {
            guard let day = days.isEmpty ? nil : days[number % days.count] else { break }
            // Чем раньше проход, тем он медленнее; лучший — самый поздний.
            let seconds = number == 0 ? best : best * (1.03 + Double(number) * 0.021 + Double(number * 3 % 4) * 0.008)
            list.append(TrailHistoryReply.Pass(day: day.ref, start: time(day.date, "10:15") + Double(number) * 2_520, seconds: seconds, run: number % 9 + 1, best: number == 0))
        }
        list.sort { $0.start > $1.start }
        return TrailHistoryReply(
            trail: TrailHistoryReply.Trail(id: trail.id, label: trail.label, name: trail.name, resort: trail.resort, place: trail.place, difficulty: nil, length: nil),
            passes: list.count,
            best: list.map(\.seconds).min(),
            average: list.isEmpty ? nil : list.reduce(0) { $0 + $1.seconds } / Double(list.count),
            list: list
        )
    }

    // MARK: - Время

    /// Секунды с 1970 для «2026-11-16» и «14:52» по Стокгольму.
    private static func time(_ date: String, _ clock: String) -> Double {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "Europe/Stockholm")
        parser.dateFormat = "yyyy-MM-dd HH:mm"
        return parser.date(from: "\(date) \(clock)")?.timeIntervalSince1970 ?? 0
    }
}
