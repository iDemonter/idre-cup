import XCTest
#if canImport(IdreCupTrack)
@testable import IdreCupTrack
#endif

final class TrackRecorderTests: XCTestCase {
    private func recorder(at start: Date = FakeDay.start) -> TrackRecorder {
        var recorder = TrackRecorder(day: TrackStore.dayName(start))
        recorder.begin(at: start)
        return recorder
    }

    private func moved(_ point: TrackPoint, meters: Double, after seconds: Double, accuracy: Double) -> TrackPoint {
        TrackPoint(time: point.time.addingTimeInterval(seconds), latitude: point.latitude + meters / 111_320, longitude: point.longitude, altitude: point.altitude, speed: 1, accuracy: accuracy)
    }

    func testKeepsGoodPointsOnly() {
        var recorder = recorder()
        let point = FakeDay.laps(1).points[0]
        XCTAssertEqual(recorder.take(moved(point, meters: 0, after: 0, accuracy: 3_000), now: point.time), .skipped)
        XCTAssertEqual(recorder.take(moved(point, meters: 0, after: 0, accuracy: -1), now: point.time), .skipped)
        XCTAssertEqual(recorder.take(point, now: point.time), .saved)
        XCTAssertEqual(recorder.take(point, now: point.time), .skipped)
        XCTAssertEqual(recorder.points.count, 1)
    }

    /// Система придержала точки и отдала их пачкой через пять минут: это та же запись, терять их нельзя.
    func testLateBatchIsKept() {
        var recorder = recorder()
        let points = FakeDay.laps(1).points
        let now = points.last!.time.addingTimeInterval(300)
        for point in points { _ = recorder.take(point, now: now) }
        XCTAssertEqual(recorder.points.count, points.count)
    }

    /// Первая точка GPS бывает вчерашней: запись ещё не шла.
    func testPointFromBeforeStartIsSkipped() {
        var recorder = recorder()
        let old = FakeDay(from: FakeDay.start.addingTimeInterval(-600))
        var day = old
        day.stand(1)
        XCTAssertEqual(recorder.take(day.points[0], now: FakeDay.start), .skipped)
    }

    /// Обед полтора часа и снова на склон: запись дремлет, просыпается и считает оба куска.
    func testLongLunchDozesAndWakes() {
        var recorder = recorder()
        var day = FakeDay.laps(2)
        let lunch = day.points.count
        day.stand(5_400)
        for point in day.points where !recorder.isDozing { _ = recorder.take(point, now: point.time) }
        XCTAssertTrue(recorder.isDozing)
        // Место в пределах 60 м держится и на последних метрах спуска, поэтому «час» чуть раньше.
        XCTAssertEqual(Double(recorder.points.count - lunch), 3_600, accuracy: 60)

        let last = day.points.last!
        XCTAssertEqual(recorder.doze(moved(last, meters: 30, after: 1, accuracy: 65), now: last.time), .still)
        let gone = moved(last, meters: 150, after: 2, accuracy: 65)
        XCTAssertEqual(recorder.doze(gone, now: gone.time), .moved)

        recorder.begin(at: last.time)
        for point in FakeDay.laps(2, from: last.time).points { _ = recorder.take(point, now: point.time) }
        XCTAssertFalse(recorder.isDozing)
        XCTAssertEqual(TrackAnalyzer.analyze(recorder.points).runs, 4)
    }

    /// Только вышки, погрешность больше километра: подъём на другой склон всё равно будит запись.
    func testWakesOnCoarseLocation() {
        var recorder = recorder()
        var day = FakeDay()
        day.stand(3_700)
        for point in day.points { _ = recorder.take(point, now: point.time) }
        let last = day.points.last!
        let near = moved(last, meters: 900, after: 1, accuracy: 1_400)
        XCTAssertEqual(recorder.doze(near, now: near.time), .still)
        let far = moved(last, meters: 1_600, after: 1, accuracy: 1_400)
        XCTAssertEqual(recorder.doze(far, now: far.time), .moved)
    }

    func testExpiresAfterFiveHours() {
        var recorder = recorder()
        var day = FakeDay()
        day.stand(3_700)
        for point in day.points where !recorder.isDozing { _ = recorder.take(point, now: point.time) }
        let first = day.points[0]
        let almost = moved(first, meters: 0, after: 5 * 3_600 - 60, accuracy: 65)
        XCTAssertEqual(recorder.doze(almost, now: almost.time), .still)
        let over = moved(first, meters: 0, after: 5 * 3_600 + 60, accuracy: 65)
        XCTAssertEqual(recorder.doze(over, now: over.time), .expired(since: first.time))
    }

    func testMidnightStartsNewDay() {
        let midnight = Calendar.current.startOfDay(for: FakeDay.start).addingTimeInterval(36 * 3_600)
        let next = Calendar.current.startOfDay(for: midnight)
        var recorder = recorder(at: next.addingTimeInterval(-100))
        var day = FakeDay(from: next.addingTimeInterval(-100))
        day.run(200)
        let steps = day.points.map { recorder.take($0, now: $0.time) }
        XCTAssertEqual(steps.filter { $0 == .newDay }.count, 1)
        XCTAssertEqual(recorder.day, TrackStore.dayName(next))
        XCTAssertEqual(recorder.points.first?.time, next)
        XCTAssertEqual(recorder.points.count, 101)
    }
}
