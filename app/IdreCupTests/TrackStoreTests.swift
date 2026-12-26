import XCTest
#if canImport(IdreCupTrack)
@testable import IdreCupTrack
#endif

final class TrackStoreTests: XCTestCase {
    private var folder = freshFolder()

    override func setUp() { folder = freshFolder() }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func file(_ date: Date) -> URL {
        folder.appendingPathComponent(TrackStore.dayName(date) + ".csv")
    }

    private func write(_ points: [TrackPoint]) {
        let text = points.map { $0.line + "\n" }.joined()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try! text.write(to: file(points[0].time), atomically: true, encoding: .utf8)
    }

    /// Приложение закрыли посреди спуска и открыли снова: день целиком на месте.
    func testRestartKeepsTheDay() {
        var day = FakeDay.laps(1)
        let first = TrackStore(folder: folder)
        day.points.forEach(first.append)
        let half = day.points.count
        day.run(30)
        let second = TrackStore(folder: folder)
        XCTAssertEqual(second.load(day: FakeDay.start).count, half)
        day.points[half...].forEach(second.append)
        XCTAssertEqual(TrackStore(folder: folder).load(day: FakeDay.start).map(\.time), day.points.map(\.time))
    }

    /// Телефон погас на морозе посреди строки: теряется одна точка, а не день и не следующая точка.
    func testCutLineLosesOnePoint() throws {
        let points = FakeDay.laps(1).points
        write(Array(points[0..<100]))
        let whole = try Data(contentsOf: file(FakeDay.start))
        try whole.dropLast(20).write(to: file(FakeDay.start))
        let store = TrackStore(folder: folder)
        points[100..<110].forEach(store.append)
        XCTAssertEqual(store.load(day: FakeDay.start).count, 109)
    }

    /// Мусор в файле раньше стирал из приложения весь день: файл целиком не читался как текст.
    func testGarbageDoesNotLoseTheDay() throws {
        let points = FakeDay.laps(1).points
        write(Array(points[0..<100]))
        var data = try Data(contentsOf: file(FakeDay.start))
        data.append(Data([0xFF, 0xFE, 0x00, 0x00, 0x00]))
        try data.write(to: file(FakeDay.start))
        let store = TrackStore(folder: folder)
        points[100..<110].forEach(store.append)
        XCTAssertEqual(store.load(day: FakeDay.start).count, 110)
    }

    func testBadNumbersAreSkipped() {
        XCTAssertNil(TrackPoint(line: "1798970400.000,nan,10.0,800.0,5.00,5.0"))
        XCTAssertNil(TrackPoint(line: "1798970400.000,60.0,10.0,inf,5.00,5.0"))
        XCTAssertNil(TrackPoint(line: "1798970400.000,160.0,10.0,800.0,5.00,5.0"))
        XCTAssertNotNil(TrackPoint(line: "1798970400.000,60.0,10.0,800.0,-1.00,5.0"))
    }

    /// Файлы закрыты до первой разблокировки: точки ждут и записываются, как только можно.
    func testPointsWaitUntilFilesOpen() throws {
        let points = FakeDay.laps(1).points
        let store = TrackStore(folder: folder)
        try FileManager.default.removeItem(at: folder)
        points[0..<50].forEach(store.append)
        XCTAssertEqual(store.pending.count, 50)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store.append(points[50])
        XCTAssertEqual(store.pending.count, 0)
        XCTAssertEqual(store.load(day: FakeDay.start).count, 51)
    }

    /// Пять дней без связи: на сервер уходит всё, по порядку и без повторов, а потом нового нет.
    func testFiveDaysOfflineAreSentCompletely() {
        var all: [Double] = []
        for index in 0..<5 {
            let points = FakeDay.laps(6, from: FakeDay.start.addingTimeInterval(Double(index) * 86_400)).points
            write(points)
            all += points.map { $0.time.timeIntervalSince1970 }
        }
        let store = TrackStore(folder: folder)
        let today = TrackStore.dayName(FakeDay.start.addingTimeInterval(5 * 86_400))
        var until = FakeDay.start.timeIntervalSince1970
        var sent: [Double] = []
        while true {
            let batch = store.unsent(after: until, before: today, limit: 2_000)
            guard let last = batch.last else { break }
            sent += batch.map { $0.time.timeIntervalSince1970 }
            until = last.time.timeIntervalSince1970
        }
        XCTAssertEqual(sent, all)
    }

    /// Базу сервера вернули из копии, отметка отодвинулась на прошлые дни: они снова берутся с диска.
    func testSentDaysAreReadAgain() {
        let first = FakeDay.laps(6).points
        let second = FakeDay.laps(6, from: FakeDay.start.addingTimeInterval(86_400)).points
        write(first)
        write(second)
        let store = TrackStore(folder: folder)
        let today = TrackStore.dayName(FakeDay.start.addingTimeInterval(2 * 86_400))
        func unsent(after point: TrackPoint) -> [TrackPoint] {
            store.unsent(after: point.time.timeIntervalSince1970, before: today, limit: 10_000)
        }
        XCTAssertEqual(unsent(after: first[99]).count, first.count - 100)
        XCTAssertEqual(unsent(after: first.last!).count, second.count)
        XCTAssertTrue(unsent(after: second.last!).isEmpty)
        XCTAssertEqual(unsent(after: first[99]).map(\.time), first[100...].map(\.time))
        XCTAssertEqual(unsent(after: second[99]).map(\.time), second[100...].map(\.time))
    }

    func testTodayIsNotBacklog() {
        write(FakeDay.laps(1).points)
        let store = TrackStore(folder: folder)
        XCTAssertTrue(store.unsent(after: 1, before: TrackStore.dayName(FakeDay.start), limit: 10).isEmpty)
    }

    // MARK: - Состояние записи

    /// После перезагрузки UserDefaults пустые, а запись всё равно продолжается.
    func testRecordingSurvivesEmptyDefaults() {
        let state = RecordingState(folder: folder, defaults: emptyDefaults())
        state.isRecording = true
        XCTAssertTrue(RecordingState(folder: folder, defaults: emptyDefaults()).isRecording)
        state.isRecording = false
        state.isPaused = true
        let next = RecordingState(folder: folder, defaults: emptyDefaults())
        XCTAssertFalse(next.isRecording)
        XCTAssertTrue(next.isPaused)
    }

    func testStateComesFromPreviousBuild() {
        let defaults = emptyDefaults()
        defaults.set(true, forKey: "recording")
        XCTAssertTrue(RecordingState(folder: folder, defaults: defaults).isRecording)
    }

    // MARK: - Чьи точки отправлять

    /// Первый день без связи совсем: утром он уходит на сервер, хотя сервер профиля ещё не видел.
    func testFirstOfflineDayIsNotLost() {
        let mark = UploadMark(defaults: emptyDefaults())
        XCTAssertFalse(mark.claim("a", now: FakeDay.start))
        XCTAssertFalse(mark.claim("a", now: FakeDay.start.addingTimeInterval(86_400)))
        XCTAssertEqual(mark.start(for: "a", known: nil), Calendar.current.startOfDay(for: FakeDay.start).timeIntervalSince1970)
        XCTAssertEqual(mark.start(for: "a", known: 5), 5)
    }

    /// Телефон отдали ребёнку: записанное до этого в его профиль не уходит, и обратно тоже.
    func testChangeOfOwnerHidesEarlierPoints() {
        let mark = UploadMark(defaults: emptyDefaults())
        let handed = FakeDay.start.addingTimeInterval(3_600)
        let back = FakeDay.start.addingTimeInterval(7_200)
        _ = mark.claim("adult", now: FakeDay.start)
        XCTAssertTrue(mark.claim("kid", now: handed))
        XCTAssertEqual(mark.start(for: "kid", known: nil), handed.timeIntervalSince1970)
        XCTAssertTrue(mark.claim("adult", now: back))
        XCTAssertEqual(mark.start(for: "adult", known: FakeDay.start.timeIntervalSince1970), back.timeIntervalSince1970)
    }
}
