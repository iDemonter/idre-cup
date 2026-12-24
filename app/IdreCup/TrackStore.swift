import Foundation

/// Треки на телефоне: один файл на день, точки дописываются в конец.
/// Так ничего не теряется, если приложение закрыли или связь пропала.
final class TrackStore {
    private let folder: URL
    private var handle: FileHandle?
    private var openDay: String?
    /// Точки, которые не удалось записать: до первой разблокировки после перезагрузки файлы закрыты.
    /// Уходят в файл при следующей удачной записи.
    private(set) var pending: [TrackPoint] = []
    /// Когда файл последний раз сбросили на диск: на морозе телефон гаснет без предупреждения.
    private var syncedAt: Date?
    private static let syncEvery: TimeInterval = 30
    /// Последняя точка каждого прошлого дня: прошлые дни не меняются, второй раз файл не читаем.
    private var lastTimes: [String: Double] = [:]
    /// Прошлый день, который сейчас отправляется: держим в памяти один, а не все.
    private var opened: (name: String, points: [TrackPoint])?

    init(folder: URL? = nil) {
        self.folder = folder ?? Self.standardFolder
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
    }

    static var standardFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("tracks", isDirectory: true)
    }

    /// Имя дня по местному времени: 2027-01-03.
    static func dayName(_ date: Date) -> String {
        formatter.string(from: date)
    }

    /// Один на всех: имя дня спрашивают у каждой точки, дважды в секунду.
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private func url(_ name: String) -> URL {
        folder.appendingPathComponent(name + ".csv")
    }

    // MARK: - Чтение

    func load(day: Date) -> [TrackPoint] {
        load(name: Self.dayName(day))
    }

    /// Испорченная строка (телефон погас посреди записи) теряет одну точку, а не весь день.
    func load(name: String) -> [TrackPoint] {
        guard let data = try? Data(contentsOf: url(name)) else { return [] }
        var points: [TrackPoint] = []
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            guard let point = TrackPoint(line: line) else { continue }
            // Время только вперёд: на этом держатся и разбор, и отправка.
            if let last = points.last, point.time <= last.time { continue }
            points.append(point)
        }
        return points
    }

    /// Файл дня есть, но закрыт: телефон включили и ещё ни разу не разблокировали.
    func isLocked(day: Date) -> Bool {
        let file = url(Self.dayName(day))
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return true }
        try? handle.close()
        return false
    }

    /// Неотправленные точки прошлых дней: сначала самый ранний день, в котором они есть.
    func unsent(after time: Double, before today: String, limit: Int) -> [TrackPoint] {
        // День запаса: часовой пояс телефона мог поменяться.
        let first = Self.dayName(Date(timeIntervalSince1970: time - 86_400))
        for name in dayNames() where name >= first && name < today {
            if let last = lastTimes[name], last <= time { continue }
            let points = opened?.name == name ? opened!.points : load(name: name)
            lastTimes[name] = points.last?.time.timeIntervalSince1970 ?? 0
            let from = Self.index(in: points, after: time)
            if from < points.count {
                opened = (name, points)
                return Array(points[from..<min(from + limit, points.count)])
            }
        }
        opened = nil
        return []
    }

    private func dayNames() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.filter { $0.hasSuffix(".csv") }.map { String($0.dropLast(4)) }.sorted()
    }

    /// Первая точка позже этого времени (секунды с 1970): точки идут по возрастанию.
    static func index(in points: [TrackPoint], after time: Double) -> Int {
        var low = 0
        var high = points.count
        while low < high {
            let middle = (low + high) / 2
            if points[middle].time.timeIntervalSince1970 <= time { low = middle + 1 } else { high = middle }
        }
        return low
    }

    // MARK: - Запись

    func append(_ point: TrackPoint) {
        pending.append(point)
        flush()
    }

    /// Дописывает в файл всё, что ещё не там. Не вышло — точки ждут следующего раза.
    func flush() {
        var written = 0
        defer { pending.removeFirst(written) }
        for point in pending {
            let day = Self.dayName(point.time)
            if handle == nil || day != openDay { open(day) }
            guard let handle, let data = (point.line + "\n").data(using: .utf8) else { return }
            do {
                try handle.write(contentsOf: data)
            } catch {
                close()
                return
            }
            written += 1
            if point.time.timeIntervalSince(syncedAt ?? .distantPast) >= Self.syncEvery {
                syncedAt = point.time
                try? handle.synchronize()
            }
        }
    }

    /// Запись остановили: всё на диск.
    func close() {
        try? handle?.synchronize()
        try? handle?.close()
        handle = nil
        openDay = nil
    }

    private func open(_ day: String) {
        close()
        let file = url(day)
        if !FileManager.default.fileExists(atPath: file.path) {
            _ = FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        guard let opened = try? FileHandle(forUpdating: file) else { return }
        do {
            // Телефон погас посреди строки: новую начинаем с новой строки, иначе испортятся обе.
            let end = try opened.seekToEnd()
            if end > 0 {
                try opened.seek(toOffset: end - 1)
                if try opened.read(upToCount: 1) != Data("\n".utf8) {
                    try opened.write(contentsOf: Data("\n".utf8))
                }
            }
        } catch {
            try? opened.close()
            return
        }
        handle = opened
        openDay = day
    }
}

/// Идёт ли запись и стоит ли она на паузе: по этому файлу приложение продолжает после перезапуска.
/// Не UserDefaults: телефон погас на морозе, и система поднимает приложение ещё до первой разблокировки.
/// UserDefaults тогда пустые, и запись молча не продолжилась бы. Файл открыт всегда, личного в нём нет.
final class RecordingState {
    private struct Saved: Codable {
        var recording = false
        var paused = false
    }

    private let file: URL
    private var saved: Saved

    init(folder: URL? = nil, defaults: UserDefaults = .standard) {
        let place = folder ?? TrackStore.standardFolder
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        file = place.appendingPathComponent("state.json")
        if let data = try? Data(contentsOf: file), let known = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = known
        } else {
            // Прежние сборки хранили то же самое в UserDefaults.
            saved = Saved(recording: defaults.bool(forKey: "recording"), paused: defaults.bool(forKey: "paused"))
        }
    }

    var isRecording: Bool {
        get { saved.recording }
        set { saved.recording = newValue; write() }
    }

    var isPaused: Bool {
        get { saved.paused }
        set { saved.paused = newValue; write() }
    }

    private func write() {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        #if os(iOS)
        try? data.write(to: file, options: [.atomic, .noFileProtection])
        #else
        try? data.write(to: file, options: .atomic)
        #endif
    }
}

/// С какого времени точки на этом телефоне принадлежат профилю: по нему Session решает, что отправлять.
/// Файлы треков хозяина не знают, а телефон могут отдать ребёнку или войти в другой профиль.
struct UploadMark {
    let defaults: UserDefaults

    private static let riderKey = "trackRider"
    private func sinceKey(_ rider: String) -> String { "tracksSince-\(rider)" }
    private func floorKey(_ rider: String) -> String { "tracksFloor-\(rider)" }

    /// Запомнить хозяина. Вызывается до обращения к сети: первый день может пройти совсем без связи.
    /// true — на телефоне сменился профиль, прежняя отметка об отправке больше не годится.
    func claim(_ rider: String, now: Date = Date()) -> Bool {
        let before = defaults.string(forKey: Self.riderKey)
        guard before != rider else { return false }
        defaults.set(rider, forKey: Self.riderKey)
        defaults.set(Calendar.current.startOfDay(for: now).timeIntervalSince1970, forKey: sinceKey(rider))
        // Всё, что записано раньше, — чужое.
        if before != nil { defaults.set(now.timeIntervalSince1970, forKey: floorKey(rider)) }
        return before != nil
    }

    /// Откуда продолжать отправку. known — последняя точка, которую знает сервер или помнит телефон.
    func start(for rider: String, known: Double?) -> Double {
        max(known ?? defaults.double(forKey: sinceKey(rider)), defaults.double(forKey: floorKey(rider)))
    }
}
