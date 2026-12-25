import XCTest
#if canImport(IdreCupTrack)
@testable import IdreCupTrack
#endif

/// Базу сервера вернули из копии: телефон замечает пропажу и досылает её, но ничего не шлёт по кругу.
final class UploadMarkTests: XCTestCase {
    /// Пока на сервере всё на месте, каждая точка уходит один раз, сколько ни сверяйся.
    func testNothingIsSentTwice() {
        let server = FakeServer()
        let phone = FakePhone(server)
        for _ in 0..<4 {
            phone.ride(minutes: 60)
            phone.sync(check: true)
        }
        XCTAssertTrue(server.stored == phone.recorded)
        XCTAssertEqual(server.received, phone.recorded.count)
    }

    /// Сервер вернули из копии, а новые точки уже пошли: последняя точка на сервере свежая, и пропажи по ней не видно.
    func testLostPointsAreSentAgain() {
        let server = FakeServer()
        let phone = FakePhone(server)
        phone.ride(minutes: 60)
        phone.sync(check: true)
        let copy = server.stored
        for _ in 0..<4 {
            phone.ride(minutes: 60)
            phone.sync(check: true)
        }
        server.stored = copy
        phone.ride(minutes: 15)
        XCTAssertFalse(server.stored == phone.recorded)
        let received = server.received
        phone.sync(check: true)
        phone.sync()
        XCTAssertTrue(server.stored == phone.recorded)
        // Ушло пропавшее и новое (255 минут), и только один раз. Лишнего — не больше десяти минут перед копией:
        // столько между запомненными точками.
        for _ in 0..<5 { phone.sync(check: true) }
        let sent = server.received - received
        XCTAssertGreaterThanOrEqual(sent, 255 * 60)
        XCTAssertLessThanOrEqual(sent, 265 * 60)
    }

    /// Копию сняли за три минуты до поломки, сервер вернулся сразу: видно и такую пропажу.
    func testShortGapIsNoticed() {
        let server = FakeServer()
        let phone = FakePhone(server)
        phone.ride(minutes: 32)
        let copy = server.stored
        phone.ride(minutes: 3)
        server.stored = copy
        phone.ride(minutes: 20)
        phone.sync(check: true)
        phone.sync()
        XCTAssertTrue(server.stored == phone.recorded)
    }

    /// Два телефона одного профиля: точки второго не закрывают пропажу первого, и каждый досылает своё.
    func testTwoPhonesOfOneProfile() {
        let server = FakeServer()
        let first = FakePhone(server)
        let second = FakePhone(server, from: FakeDay.start.addingTimeInterval(0.5))
        second.ride(minutes: 2)
        first.ride(minutes: 5)
        let copy = server.stored
        // Первый пишет пять часов, второй — двадцать минут в начале: его точки лежат прямо перед пропавшими точками первого.
        for _ in 0..<5 {
            first.ride(minutes: 60)
            first.sync(check: true)
        }
        second.day.silence(3 * 60)
        second.ride(minutes: 20)
        XCTAssertTrue(server.stored == first.recorded.union(second.recorded))
        server.stored = copy
        second.sync(check: true)
        second.sync()
        XCTAssertTrue(server.stored.isSuperset(of: second.recorded))
        first.sync(check: true)
        first.sync()
        XCTAssertTrue(server.stored == first.recorded.union(second.recorded))
    }

    /// Часть точек сервер не берёт: сверка не считает их пропавшими. Пропало настоящее — они уйдут ещё раз, но не по кругу.
    func testRefusedPointsDoNotGoInCircles() {
        let server = FakeServer()
        let phone = FakePhone(server)
        let border = FakeDay.start.addingTimeInterval(30.5 * 60).timeIntervalSince1970
        server.accepts = { $0 > border }
        phone.ride(minutes: 20)
        phone.sync(check: true)
        phone.sync(check: true)
        XCTAssertEqual(server.received, 20 * 60)
        phone.ride(minutes: 40)
        for _ in 0..<3 { phone.sync(check: true) }
        XCTAssertEqual(server.received, 60 * 60)

        server.stored = []
        phone.sync(check: true)
        phone.sync()
        XCTAssertTrue(server.stored == phone.recorded.filter { Double($0) / 1_000 > border })
        let received = server.received
        for _ in 0..<5 { phone.sync(check: true) }
        XCTAssertEqual(server.received, received)
    }

    /// Телефоном между делом пользовался ребёнок: при досылке его точки взрослому не достаются.
    func testRewindKeepsOwners() {
        let server = FakeServer()
        let phone = FakePhone(server)
        phone.ride(minutes: 30)
        phone.sync(check: true)
        phone.day.run(1_800)
        let back = phone.day.time
        XCTAssertTrue(phone.mark.claim("kid", now: back.addingTimeInterval(-1_800)))
        XCTAssertTrue(phone.mark.claim("a", now: back))
        phone.forget()
        phone.ride(minutes: 30)
        server.stored = []
        phone.sync(check: true)
        phone.sync()
        XCTAssertTrue(server.stored == phone.recorded.filter { $0 > FakeServer.key(back.timeIntervalSince1970) })
    }

    /// Приложение обновили на следующий день: телефон помнит только, докуда отправила прежняя сборка. Этого хватает.
    func testMarkOfPreviousBuildIsChecked() {
        let server = FakeServer()
        let phone = FakePhone(server)
        phone.day.run(3_600)
        let sent = phone.day.time.timeIntervalSince1970
        phone.mark.defaults.set(sent, forKey: "uploadedUntil-a")
        phone.mark.defaults.set(sent + 43_200, forKey: "tracksSince-a")
        phone.forget()
        server.stored = phone.recorded.filter { $0 <= FakeServer.key(sent - 600) }
        phone.sync(check: true)
        phone.sync()
        XCTAssertTrue(server.stored == phone.recorded)
        XCTAssertEqual(server.received, 600)
    }

    /// Подтверждённая точка — та, которая точно на сервере: пачка вся новая или кончается последней его точкой (ответ потерялся, пачка ушла ещё раз).
    func testOnlyStoredPointsAreKnown() {
        let mark = UploadMark(defaults: emptyDefaults())
        mark.accept(until: 1_000, count: 10, saved: 10, last: 9_000, for: "a")
        mark.accept(until: 2_000, count: 10, saved: 0, last: 2_000, for: "a")
        mark.accept(until: 3_000, count: 10, saved: 9, last: 9_000, for: "a")
        mark.accept(until: 4_000, count: 10, saved: 0, last: nil, for: "a")
        XCTAssertEqual(mark.known(for: "a"), [1_000, 2_000])
        XCTAssertEqual(mark.sent(for: "a"), 4_000)
    }

    /// Второй телефон ушёл вперёд: сверка не перескакивает через своё неотправленное.
    func testMarkNeverMovesForward() {
        let mark = UploadMark(defaults: emptyDefaults())
        _ = mark.claim("a", now: FakeDay.start)
        mark.accept(until: 1_000, count: 10, saved: 10, last: 1_000, for: "a")
        XCTAssertFalse(mark.rewind(last: 5_000, for: "a"))
        XCTAssertEqual(mark.sent(for: "a"), 1_000)
        // Сервер не знает ничего, а граница профиля позже отметки: отметка остаётся.
        XCTAssertTrue(mark.rewind(last: nil, for: "a"))
        XCTAssertEqual(mark.sent(for: "a"), 1_000)
        XCTAssertFalse(mark.rewind(last: nil, for: "a"))
    }

    /// Список подтверждённых точек не растёт: после сверки одна на десять минут, всего не больше двухсот.
    func testListOfKnownPointsStaysShort() {
        let server = FakeServer()
        let phone = FakePhone(server)
        phone.ride(minutes: 300)
        XCTAssertEqual(phone.mark.known(for: "a").count, 200)
        phone.sync(check: true)
        XCTAssertLessThanOrEqual(phone.mark.known(for: "a").count, 21)
        XCTAssertEqual(phone.mark.known(for: "a").last, phone.day.time.timeIntervalSince1970)
    }
}

/// Телефон с профилем «a»: обмен идёт так же, как в Session.sync, только без сети.
private final class FakePhone {
    let mark = UploadMark(defaults: emptyDefaults())
    var day: FakeDay
    private let server: FakeServer
    private var until: Double?

    init(_ server: FakeServer, from start: Date = FakeDay.start) {
        self.server = server
        day = FakeDay(from: start)
        _ = mark.claim("a", now: start)
        sync() // приложение открыли до катания
    }

    var recorded: Set<Int> { Set(day.points.map { FakeServer.key($0.time.timeIntervalSince1970) }) }

    /// Точка в секунду, обмен раз в минуту.
    func ride(minutes: Int) {
        for _ in 0..<minutes {
            day.run(60)
            sync()
        }
    }

    /// Вышли из профиля или перезапустили приложение: в памяти отметки нет.
    func forget() { until = nil }

    func sync(check: Bool = false) {
        if until == nil { until = mark.start(for: "a", known: mark.sent(for: "a") ?? server.last(known: [])) }
        while let batch = next(), let last = batch.last?.time.timeIntervalSince1970 {
            let reply = server.receive(batch)
            until = last
            mark.accept(until: last, count: batch.count, saved: reply.saved, last: reply.last, for: "a")
        }
        let known = mark.known(for: "a")
        if check, !known.isEmpty, mark.rewind(last: server.last(known: known), for: "a") { until = nil }
    }

    private func next() -> [TrackPoint]? {
        let batch = day.points[TrackStore.index(in: day.points, after: until ?? 0)...].prefix(2_000)
        return batch.isEmpty ? nil : Array(batch)
    }
}

/// Сервер в памяти: отвечает на `/v1/tracks` и `/v1/tracks/last?known=` так же, как server/src/api.js.
private final class FakeServer {
    /// Время точек в миллисекундах. Вернуть базу из копии — подставить прежнее множество.
    var stored: Set<Int> = []
    var accepts: (Double) -> Bool = { _ in true }
    /// Сколько точек телефоны прислали всего, вместе с повторами.
    private(set) var received = 0

    static func key(_ time: Double) -> Int { Int((time * 1_000).rounded()) }

    func receive(_ batch: [TrackPoint]) -> (saved: Int, last: Double?) {
        received += batch.count
        let before = stored.count
        stored.formUnion(batch.map(\.time.timeIntervalSince1970).filter(accepts).map(Self.key))
        return (stored.count - before, last(known: []))
    }

    func last(known: [Double]) -> Double? {
        let gap = known.map(Self.key).filter { !stored.contains($0) }.min() ?? .max
        return stored.filter { $0 < gap }.max().map { Double($0) / 1_000 }
    }
}
