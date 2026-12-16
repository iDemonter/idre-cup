import CoreLocation
import Foundation

/// Запись трека: получает точки GPS, в том числе в фоне, хранит трек дня на телефоне
/// и считает по нему итоги. Очки и рейтинг считает сервер, здесь только свой день.
final class Tracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    /// Один трекер на приложение: его включают и экраны, и часы (в том числе когда телефон в кармане).
    static let shared = Tracker()

    /// Запись на паузе: точки не пишутся, но день не закончен (Live Activity и часы показывают «Пауза»).
    @Published private(set) var isPaused = false
    @Published private(set) var status: CLAuthorizationStatus = .notDetermined
    @Published private(set) var isRecording = false
    @Published private(set) var stats = DayStats.empty
    /// Линия трека для карты, прореженная: точки не ближе 8 м друг к другу.
    @Published private(set) var path: [CLLocationCoordinate2D] = []
    /// Меняется вместе с path: по нему карта понимает, что линию пора перерисовать.
    @Published private(set) var pathVersion = 0
    /// Показан демо-день вместо настоящей записи.
    @Published private(set) var isDemo = false
    /// Где телефон сейчас, если это известно. Обновляется и без записи трека.
    @Published private(set) var here: CLLocationCoordinate2D?

    /// Вызывается, когда меняются запись или итоги: по нему обновляется Live Activity.
    /// Работает и в фоне, в отличие от обновления экранов.
    var onChange: (@MainActor () -> Void)?

    private let manager = CLLocationManager()
    private let store = TrackStore()
    private var points: [TrackPoint] = []
    private var savedPoints: [TrackPoint] = []
    private var day = TrackStore.dayName(Date())
    private var sinceStats = 0
    private let recordingKey = "recording"
    private let pausedKey = "paused"
    /// Последнее место, где телефон двигался. Час на месте — запись дремлет: GPS почти не работает,
    /// точки не пишутся. Сдвинулся — просыпается сама. Продремала четыре часа — день кончился, выключаем.
    private var anchor: TrackPoint?
    @Published private(set) var isDozing = false
    /// Когда запись включили или разбудили: по нему видно, пришла ли хоть одна новая точка.
    private(set) var recordingSince: Date?
    static let idleLimit: TimeInterval = 60 * 60
    static let dozeLimit: TimeInterval = 4 * 60 * 60
    /// Прошлые дни, которые не успели уйти на сервер: читаются с диска один раз.
    private var backlog: [TrackPoint]?
    /// Почему запись остановилась сама (показывается в «Моём дне»), или nil.
    @Published private(set) var autoStopNote: String?

    var isDenied: Bool { status == .denied || status == .restricted }

    override init() {
        super.init()
        manager.delegate = self
        status = manager.authorizationStatus
        points = store.load(day: Date())
        isPaused = UserDefaults.standard.bool(forKey: pausedKey)
        // Пауза осталась со вчера: сегодня ещё не катались, день начинается с чистого листа.
        if isPaused, points.isEmpty { setPaused(false) }
        rebuild()
        // Запись шла, когда приложение закрыли: продолжаем.
        if UserDefaults.standard.bool(forKey: recordingKey), isAllowed {
            begin()
        }
    }

    private var isAllowed: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }

    // MARK: - Управление

    func requestAccess() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    /// Разрешение «Всегда»: без него телефон в кармане не может начать запись по кнопке на часах.
    var isAlways: Bool { status == .authorizedAlways }

    func requestAlways() {
        if manager.authorizationStatus == .authorizedWhenInUse {
            manager.requestAlwaysAuthorization()
        } else if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    /// Узнать своё место один раз, не включая запись.
    func locateOnce() {
        if isAllowed, !isRecording {
            manager.requestLocation()
        }
    }

    func start() {
        guard !isDemo else { return }
        if manager.authorizationStatus == .notDetermined {
            // Запись начнётся сама, как только человек разрешит геопозицию.
            UserDefaults.standard.set(true, forKey: recordingKey)
            manager.requestWhenInUseAuthorization()
            return
        }
        guard isAllowed else { return }
        UserDefaults.standard.set(true, forKey: recordingKey)
        setPaused(false)
        autoStopNote = nil
        anchor = nil
        begin()
    }

    func stop() {
        UserDefaults.standard.set(false, forKey: recordingKey)
        halt()
        setPaused(false)
        refreshStats()
    }

    private func halt() {
        manager.stopUpdatingLocation()
        manager.stopMonitoringSignificantLocationChanges()
        isRecording = false
        isDozing = false
    }

    /// Пауза: точки не пишутся (обед, перерыв), продолжить можно кнопкой «Старт».
    func pause() {
        guard isRecording, !isDemo else { return }
        UserDefaults.standard.set(false, forKey: recordingKey)
        halt()
        setPaused(true)
        refreshStats()
    }

    private func setPaused(_ value: Bool) {
        isPaused = value
        UserDefaults.standard.set(value, forKey: pausedKey)
    }

    private func begin() {
        manager.desiredAccuracy = kCLLocationAccuracyBest
        isDozing = false
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        // Система может выгрузить приложение за день. С доступом «Всегда» она же его и поднимет,
        // когда человек сдвинется, а Tracker при запуске продолжит запись.
        if isAlways {
            manager.startMonitoringSignificantLocationChanges()
        }
        recordingSince = Date()
        isRecording = true
        notify()
    }

    private func doze() {
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        isDozing = true
        refreshStats()
    }

    /// Человек сдвинулся или открыл приложение: пишем снова в полную силу.
    func wake() {
        guard isRecording, isDozing else { return }
        anchor = nil
        begin()
    }

    /// Приложение открыли утром, а в памяти остался вчерашний день: переходим на сегодня.
    /// Неотправленный вчерашний хвост уйдёт на сервер через backlog.
    func refreshDay() {
        let today = TrackStore.dayName(Date())
        guard !isRecording, !isDemo, today != day else { return }
        day = today
        backlog = nil
        points = store.load(day: Date())
        autoStopNote = nil
        setPaused(false)
        rebuild()
    }

    /// Запись и итоги меняются только на главном потоке: и нажатия, и точки GPS приходят туда.
    private func notify() {
        MainActor.assumeIsolated {
            onChange?()
        }
        PhoneLink.shared.trackerChanged()
    }

    /// Настоящие точки позже заданного времени (секунды с 1970): их Session отправляет на сервер.
    func points(after time: Double, limit: Int) -> [TrackPoint] {
        // Вечером не было связи: сначала уходит хвост прошлых дней, иначе он потерялся бы.
        // time = 0 — сервер меня ещё не знает: прошлые дни к новому кубку не относятся.
        if time > 0, TrackStore.dayName(Date(timeIntervalSince1970: time)) < day {
            if backlog == nil {
                backlog = store.loadRecent(before: Date(), days: 3)
            }
            let unsent = (backlog ?? []).filter { $0.time.timeIntervalSince1970 > time }
            if !unsent.isEmpty { return Array(unsent.prefix(limit)) }
        }
        let source = isDemo ? savedPoints : points
        // Точки идут по возрастанию времени: ищем с конца, где кончается уже отправленное.
        var first = source.count
        while first > 0 && source[first - 1].time.timeIntervalSince1970 > time {
            first -= 1
        }
        return Array(source[first..<min(first + limit, source.count)])
    }

    // MARK: - Для экрана «Мой день»

    var firstPoint: Date? { points.first?.time }
    var lastPoint: Date? { points.last?.time }

    /// Спуск или подъём, который идёт прямо сейчас. Постояли минуту — участок кончился.
    var currentSegment: TrackSegment? {
        guard isRecording, !isDozing, let last = stats.segments.last, Date().timeIntervalSince(last.end) < 60 else { return nil }
        return last
    }

    /// Трасса или лифт этого участка по линиям карты.
    func name(of segment: TrackSegment) -> SlopeName? {
        let from = index(of: segment.start)
        let to = index(of: segment.end)
        guard from < points.count, to >= from else { return nil }
        // Последний участок ещё может вырасти.
        let isFinished = segment.id != stats.segments.last?.id
        return SlopeNames.shared.name(kind: segment.kind, points: points[from...min(to, points.count - 1)], isFinished: isFinished)
    }

    /// Первая точка не раньше этого времени: точки идут по возрастанию.
    private func index(of time: Date) -> Int {
        var low = 0
        var high = points.count
        while low < high {
            let middle = (low + high) / 2
            if points[middle].time < time { low = middle + 1 } else { high = middle }
        }
        return low
    }

    // MARK: - Демо-день

    /// Показывает готовый трек вместо настоящего. Настоящая запись при этом не теряется.
    func showDemo(_ demo: [TrackPoint]) {
        guard !demo.isEmpty else { return }
        if isRecording { stop() }
        if !isDemo { savedPoints = points }
        isDemo = true
        points = demo
        rebuild()
    }

    /// Для снимков экрана (-demoLive YES): тот же выдуманный день, будто запись идёт, а человек едет на подъёмнике.
    func showLiveDemo(_ demo: [TrackPoint]) {
        guard let lift = TrackAnalyzer.analyze(demo).segments.last(where: { $0.kind == .lift }) else { return }
        let cut = lift.start.addingTimeInterval(190)
        let shift = Date().timeIntervalSince(cut)
        showDemo(demo.filter { $0.time <= cut }.map { point in
            TrackPoint(
                time: point.time.addingTimeInterval(shift),
                latitude: point.latitude,
                longitude: point.longitude,
                altitude: point.altitude,
                speed: point.speed,
                accuracy: point.accuracy
            )
        })
        recordingSince = points.first?.time
        isRecording = true
    }

    func leaveDemo() {
        guard isDemo else { return }
        isRecording = false
        isDemo = false
        points = savedPoints
        savedPoints = []
        rebuild()
    }

    // MARK: - CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        PhoneLink.shared.trackerChanged(force: true)
        if isAllowed, UserDefaults.standard.bool(forKey: recordingKey), !isRecording, !isDemo {
            begin()
        } else if isAlways, isRecording, !isDemo {
            // «Всегда» дали уже во время записи: с этой минуты система сможет поднять приложение сама.
            manager.startMonitoringSignificantLocationChanges()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let latest = locations.last, latest.horizontalAccuracy >= 0, latest.horizontalAccuracy <= 100 {
            here = latest.coordinate
        }
        guard isRecording, !isDemo else { return }
        if isDozing {
            checkDoze(locations)
            return
        }
        for location in locations {
            // Грубые и старые точки отбрасываем.
            guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 50 else { continue }
            guard abs(location.timestamp.timeIntervalSinceNow) < 30 else { continue }
            let point = TrackPoint(location)
            if let last = points.last, point.time <= last.time { continue }

            // Наступил новый день: начинаем трек заново.
            let today = TrackStore.dayName(point.time)
            if today != day {
                day = today
                points = []
                path = []
                backlog = nil
            }

            points.append(point)
            store.append(point)
            extendPath(with: point)
            sinceStats += 1

            // Час без движения (обед, вечер в домике): запись дремлет, чтобы не сажать батарею.
            if let still = anchor, still.meters(to: point) < 60 {
                if point.time.timeIntervalSince(still.time) > Self.idleLimit {
                    doze()
                    return
                }
            } else {
                anchor = point
            }
        }
        if sinceStats >= 5 {
            refreshStats()
        }
    }

    /// Дремлем: место известно грубо, поэтому «сдвинулся» — это дальше своей же погрешности.
    private func checkDoze(_ locations: [CLLocation]) {
        guard let still = anchor else {
            wake()
            return
        }
        for location in locations where location.horizontalAccuracy >= 0 && location.horizontalAccuracy <= 1_000 {
            guard abs(location.timestamp.timeIntervalSinceNow) < 60 else { continue }
            if still.meters(to: TrackPoint(location)) > max(80, location.horizontalAccuracy) {
                wake()
                return
            }
        }
        if Date().timeIntervalSince(still.time) > Self.idleLimit + Self.dozeLimit {
            stopIdle(since: still.time)
        }
    }

    private func stopIdle(since: Date) {
        stop()
        anchor = nil
        let note = "Запись выключилась сама в \(Format.clock(Date())): без движения с \(Format.clock(since))."
        autoStopNote = note
        Notifier.postRecordPrompt(id: "idle-\(Int(Date().timeIntervalSince1970))", title: "Запись трека выключена", body: "Пять часов без движения. Снова на склоне? Нажми, чтобы включить.")
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Временная потеря сигнала: запись продолжится сама.
    }

    // MARK: - Итоги и линия

    private func rebuild() {
        var line: [CLLocationCoordinate2D] = []
        var last: TrackPoint?
        for point in points {
            if let previous = last, previous.meters(to: point) < 8 { continue }
            line.append(point.coordinate)
            last = point
        }
        path = line
        pathVersion += 1
        refreshStats()
    }

    private func extendPath(with point: TrackPoint) {
        if let last = path.last {
            let previous = TrackPoint(time: point.time, latitude: last.latitude, longitude: last.longitude, altitude: 0, speed: 0, accuracy: 0)
            if previous.meters(to: point) < 8 { return }
        }
        path.append(point.coordinate)
        pathVersion += 1
    }

    private func refreshStats() {
        sinceStats = 0
        stats = TrackAnalyzer.analyze(points)
        notify()
    }
}
