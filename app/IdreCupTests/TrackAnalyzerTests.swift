import XCTest
#if canImport(IdreCupTrack)
@testable import IdreCupTrack
#endif

final class TrackAnalyzerTests: XCTestCase {
    func testLapsGiveRunsAndLifts() {
        let stats = TrackAnalyzer.analyze(FakeDay.laps(3).points)
        XCTAssertEqual(stats.runs, 3)
        XCTAssertEqual(stats.segments.filter { $0.kind == .lift }.count, 3)
        XCTAssertEqual(stats.vertical, 900, accuracy: 30)
        XCTAssertEqual(stats.topSpeed, 10, accuracy: 0.01)
    }

    func testStopInTheMiddleKeepsOneRun() {
        var day = FakeDay()
        day.lift()
        day.run(70)
        day.stand(90)
        day.run(70)
        XCTAssertEqual(TrackAnalyzer.analyze(day.points).runs, 1)
    }

    func testJumpDoesNotSetTopSpeed() {
        var day = FakeDay()
        day.lift()
        day.run(70)
        day.jump(meters: 400)
        day.run(70)
        let stats = TrackAnalyzer.analyze(day.points)
        XCTAssertEqual(stats.runs, 1)
        XCTAssertEqual(stats.topSpeed, 10, accuracy: 0.01)
    }

    func testShortSilenceDoesNotSplitRun() {
        var day = FakeDay()
        day.lift()
        day.run(50)
        day.silence(60, speed: 10, climb: -2)
        day.run(50)
        let stats = TrackAnalyzer.analyze(day.points)
        XCTAssertEqual(stats.runs, 1)
        XCTAssertEqual(stats.vertical, 320, accuracy: 20)
    }

    /// Приложение выгрузили посреди спуска, продолжили через пять минут: обе половины на месте.
    func testLongSilenceSplitsRunAndKeepsBothHalves() {
        var day = FakeDay()
        day.lift()
        day.run(70)
        day.silence(300, speed: 1, climb: -0.1)
        day.run(70)
        let stats = TrackAnalyzer.analyze(day.points)
        XCTAssertEqual(stats.runs, 2)
        XCTAssertEqual(stats.vertical, 280, accuracy: 30)
    }

    func testIndoorsGivesNothing() {
        var day = FakeDay()
        day.indoors(3_600)
        XCTAssertEqual(TrackAnalyzer.analyze(day.points).segments.count, 0)
    }

    func testEmptyAndSinglePoint() {
        XCTAssertEqual(TrackAnalyzer.analyze([]).runs, 0)
        XCTAssertEqual(TrackAnalyzer.analyze(Array(FakeDay.laps(1).points.prefix(1))).pointCount, 1)
    }

    /// Семь часов по точке в секунду. Граница щедрая: сборка здесь отладочная, а машина общая.
    /// Она бывает занята чужой работой, поэтому в счёт идёт лучший разбор из пяти: помехи только замедляют.
    func testWholeDayIsFast() {
        var day = FakeDay.laps(24)
        day.indoors(3_000)
        for _ in 0..<20 { day.lap() }
        XCTAssertGreaterThan(day.points.count, 25_000)
        var best = TimeInterval.infinity
        for _ in 0..<5 {
            let started = Date()
            let stats = TrackAnalyzer.analyze(day.points)
            best = min(best, Date().timeIntervalSince(started))
            XCTAssertEqual(stats.runs, 44)
        }
        print("Разбор \(day.points.count) точек: \((best * 10_000).rounded() / 10) мс")
        XCTAssertLessThan(best, 0.5)
    }
}
