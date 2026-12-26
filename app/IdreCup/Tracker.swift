import CoreLocation
import Foundation
import UIKit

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
    private let state = RecordingState()
    /// Что делать с каждой точкой, решает он. Час на месте — запись дремлет: GPS почти не работает,
    /// точки не пишутся. Сдвинулся — просыпается сама. Продремала четыре часа — день кончился, выключаем.
    private var recorder = TrackRecorder(day: TrackStore.dayName(Date()))
    private var points: [TrackPoint] { recorder.points }
    private var savedPoints: [TrackPoint] = []
    private var sinceStats = 0
    /// Разбор дня дешёвый, но за каждым следуют Live Activity, часы и экраны. В кармане хватает раза в полминуты.
    private var statsEvery: Int { isOnScreen ? 5 : 30 }
    /// Приложение на экране. В кармане карту и «Главную» не трогаем: их всё равно никто не видит.
    private var isOnScreen = false
    /// Линия трека целиком. В path она уходит, когда приложение на экране.
    private var line: [CLLocationCoordinate2D] = []
    private var latestHere: CLLocationCoordinate2D?
    /// Когда телефон был в точке `here`: «Помощь» не выдаёт старое место за нынешнее.
    private(set) var hereAt = Date.distantPast
    /// Запуск до первой разблокировки: трек дня ещё закрыт, дочитаем его потом.
    private var isStoreLocked = false
    private var watchdog: Timer?
    private var watchdogAt = Date.distantPast
    @Published private(set) var isDozing = false
    /// Геопозиция разрешена без точного места: точки приходят с погрешностью в километры, трека из них не выйдет.
    @Published private(set) var lacksPrecision = false
    /// Когда запись включили или разбудили: по нему видно, пришла ли хоть одна новая точка.
    private(set) var recordingSince: Date?
    /// Почему запись остановилась сама (показывается на «Главной»), или nil.
    @Published private(set) var autoStopNote: String?

    var isDenied: Bool { status == .denied || status == .restricted }

    override init() {
        super.init()
        manager.delegate = self
        status = manager.authorizationStatus
        lacksPrecision = manager.accuracyAuthorization == .reducedAccuracy
        recorder.show(store.load(day: Date()), day: TrackStore.dayName(Date()))
        isStoreLocked = store.isLocked(day: Date())
        isPaused = state.isPaused
        // Пауза осталась со вчера: сегодня ещё не катались, день начинается с чистого листа.
        if isPaused, points.isEmpty, !isStoreLocked { setPaused(false) }
        rebuild()
        watchApp()
        // Запись шла, когда приложение закрыли: продолжаем.
        if state.isRecording, isAllowed {
            begin()
        }
    }

    /// Экран, карман и первая разблокировка после перезагрузки.
    private func watchApp() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.cameOnScreen()
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.isOnScreen = false
        }
        center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
            self?.unlocked()
        }
    }

    private func cameOnScreen() {
        isOnScreen = true
        if let latestHere { here = latestHere }
        publishLine()
        if sinceStats > 0 { refreshStats() }
    }

    /// Телефон разблокировали: дописываем то, что ждало, и показываем день целиком.
    private func unlocked() {
        store.flush()
        guard isStoreLocked, !isDemo, !store.isLocked(day: Date()) else { return }
        isStoreLocked = false
        recorder.show(store.load(day: Date()), day: TrackStore.dayName(Date()))
        rebuild()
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
            state.isRecording = true
            manager.requestWhenInUseAuthorization()
            return
        }
        guard isAllowed else { return }
        state.isRecording = true
        setPaused(false)
        autoStopNote = nil
        begin()
    }

    func stop() {
        state.isRecording = false
        halt()
        setPaused(false)
        refreshStats()
    }

    private func halt() {
        manager.stopUpdatingLocation()
        manager.stopMonitoringSignificantLocationChanges()
        isRecording = false
        recorder.end()
        isDozing = false
        store.close()
        watchdog?.invalidate()
        watchdog = nil
        Notifier.cancelInterruption()
    }

    /// Пауза: точки не пишутся (обед, перерыв), продолжить можно кнопкой «Старт».
    func pause() {
        guard isRecording, !isDemo else { return }
        state.isRecording = false
        halt()
        setPaused(true)
        // Забытая пауза — потерянные спуски: напомним, когда человек уйдёт с этого места или через час.
        Notifier.schedulePauseReminder(at: latestHere)
        refreshStats()
    }

    private func setPaused(_ value: Bool) {
        isPaused = value
        state.isPaused = value
        if !value { Notifier.cancelPauseReminder() }
    }

    private func begin() {
        manager.desiredAccuracy = kCLLocationAccuracyBest
        recorder.begin(at: Date())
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
        recordingSince = recorder.since
        isRecording = true
        // О прерванной записи и забытой паузе говорят уведомления: без группы разрешения на них ещё не спрашивали.
        Notifier.askPermission()
        askPrecision()
        startWatchdog()
        notify()
    }

    /// Телефон отдаёт только примерное место: просим точное, на это включение приложения.
    private func askPrecision() {
        lacksPrecision = manager.accuracyAuthorization == .reducedAccuracy
        guard lacksPrecision else { return }
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "Track") { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.lacksPrecision = self.manager.accuracyAuthorization == .reducedAccuracy
            }
        }
    }

    /// Пока запись идёт, вперёд отложено уведомление «Запись трека прервалась», и приложение его всё время отодвигает.
    /// Приложение закрыли, система его выгрузила, телефон погас — отодвигать некому, и человек узнаёт об этом сразу,
    /// а не вечером. Таймер, а не точки: в гондоле и в домике точек может не быть, а запись жива.
    private func startWatchdog() {
        watchdog?.invalidate()
        watchdogAt = .distantPast
        Notifier.cancelInterruption()
        feedWatchdog()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.feedWatchdog() }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func feedWatchdog() {
        guard isRecording, !isDemo, Date().timeIntervalSince(watchdogAt) >= 240 else { return }
        watchdogAt = Date()
        Notifier.scheduleInterruption(after: 600)
    }

    private func doze() {
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        isDozing = true
        refreshStats()
    }

    /// Человек сдвинулся или открыл приложение: пишем снова в полную силу.
    func wake() {
        guard isRecording, isDozing else { return }
        begin()
    }

    /// Приложение открыли утром, а в памяти остался вчерашний день: переходим на сегодня.
    /// Неотправленный вчерашний хвост уйдёт на сервер с диска (TrackStore.unsent).
    func refreshDay() {
        let today = TrackStore.dayName(Date())
        // Запись могла продремать полночь: новый день начинается и с ней, точки уже в файле.
        guard !isDemo, today != recorder.day else { return }
        recorder.show(store.load(day: Date()), day: today)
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
        let today = isDemo ? TrackStore.dayName(Date()) : recorder.day
        if time > 0, TrackStore.dayName(Date(timeIntervalSince1970: time)) < today {
            let unsent = store.unsent(after: time, before: today, limit: limit)
            if !unsent.isEmpty { return unsent }
        }
        let source = isDemo ? savedPoints : points
        let first = TrackStore.index(in: source, after: time)
        return Array(source[first..<min(first + limit, source.count)])
    }

    // MARK: - Для «Главной»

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
        recorder.show(demo, day: TrackStore.dayName(Date()))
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
        // Пока смотрели демо, мог наступить новый день: его точки лежат в файле.
        recorder.show(store.load(day: Date()), day: TrackStore.dayName(Date()))
        savedPoints = []
        rebuild()
    }

    // MARK: - CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        lacksPrecision = manager.accuracyAuthorization == .reducedAccuracy
        PhoneLink.shared.trackerChanged(force: true)
        if isAllowed, state.isRecording, !isRecording, !isDemo {
            begin()
        } else if isAlways, isRecording, !isDemo {
            // «Всегда» дали уже во время записи: с этой минуты система сможет поднять приложение сама.
            manager.startMonitoringSignificantLocationChanges()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let latest = locations.last, latest.horizontalAccuracy >= 0, latest.horizontalAccuracy <= 100 {
            latestHere = latest.coordinate
            // В кармане экранам хватает места раз в минуту: по нему узнают курорт и время закрытия.
            if isOnScreen || !isRecording || Date().timeIntervalSince(hereAt) >= 60 {
                hereAt = latest.timestamp
                here = latestHere
            }
        }
        guard isRecording, !isDemo else { return }
        if isDozing {
            checkDoze(locations)
            return
        }
        for location in locations {
            let point = TrackPoint(location)
            let step = recorder.take(point, now: Date())
            if step == .skipped { continue }
            store.append(point)
            if step == .newDay {
                line = []
                sinceStats = statsEvery
            }
            extendLine(with: point)
            sinceStats += 1
            if recorder.isDozing {
                doze()
                return
            }
        }
        if sinceStats >= statsEvery {
            refreshStats()
        }
    }

    private func checkDoze(_ locations: [CLLocation]) {
        for location in locations {
            switch recorder.doze(TrackPoint(location), now: Date()) {
            case .still:
                continue
            case .moved:
                wake()
                return
            case .expired(let since):
                stopIdle(since: since)
                return
            }
        }
    }

    private func stopIdle(since: Date) {
        stop()
        let note = "Запись выключилась сама в \(Format.clock(Date())): без движения с \(Format.clock(since))."
        autoStopNote = note
        Notifier.postRecordPrompt(id: "idle-\(Int(Date().timeIntervalSince1970))", title: "Запись трека выключена", body: "Пять часов без движения. Снова на склоне? Нажмите, чтобы включить.")
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Временная потеря сигнала: запись продолжится сама.
    }

    // MARK: - Итоги и линия

    private func rebuild() {
        line = []
        var last: TrackPoint?
        for point in points {
            if let previous = last, previous.meters(to: point) < 8 { continue }
            line.append(point.coordinate)
            last = point
        }
        publishLine()
        refreshStats()
    }

    private func extendLine(with point: TrackPoint) {
        if let last = line.last {
            let previous = TrackPoint(time: point.time, latitude: last.latitude, longitude: last.longitude, altitude: 0, speed: 0, accuracy: 0)
            if previous.meters(to: point) < 8 { return }
        }
        line.append(point.coordinate)
        if isOnScreen { publishLine() }
    }

    private func publishLine() {
        path = line
        pathVersion += 1
    }

    private func refreshStats() {
        sinceStats = 0
        stats = TrackAnalyzer.analyze(points)
        notify()
    }
}
