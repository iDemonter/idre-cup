import Foundation

/// Что делать с каждой точкой GPS: записать, отбросить, начать новый день, задремать или проснуться.
/// Здесь только решения, без самого GPS и экранов: поэтому их проверяют тесты (app/IdreCupTests).
struct TrackRecorder {
    enum Step: Equatable {
        case skipped
        case saved
        /// Точка записана и открыла новый день.
        case newDay
        /// Точка записана, и час прошёл без движения: пора дремать.
        case dozed
    }

    enum Doze: Equatable {
        case still
        case moved
        /// Дремлет слишком долго: день кончился. С какого времени не было движения.
        case expired(since: Date)
    }

    static let idleLimit: TimeInterval = 60 * 60
    static let dozeLimit: TimeInterval = 4 * 60 * 60
    /// Точка могла прийти чуть раньше включения записи, но не из прошлого.
    private static let early: TimeInterval = 30

    private(set) var points: [TrackPoint] = []
    private(set) var day: String
    /// Когда запись включили или разбудили: по нему видно, пришла ли хоть одна новая точка.
    private(set) var since: Date?
    private(set) var isDozing = false
    /// Последнее место, где телефон двигался.
    private var anchor: TrackPoint?

    init(day: String) {
        self.day = day
    }

    /// Другой набор точек: сегодняшний день с диска или демо.
    mutating func show(_ points: [TrackPoint], day: String) {
        self.points = points
        self.day = day
    }

    mutating func begin(at now: Date) {
        since = now
        isDozing = false
        anchor = nil
    }

    mutating func end() {
        isDozing = false
        anchor = nil
    }

    mutating func take(_ point: TrackPoint, now: Date) -> Step {
        // Грубые точки отбрасываем. Опоздавшие — нет: система может отдать их пачкой.
        guard point.accuracy >= 0, point.accuracy <= 50 else { return .skipped }
        guard point.time >= (since ?? now).addingTimeInterval(-Self.early), point.time <= now.addingTimeInterval(Self.early) else { return .skipped }
        if let last = points.last, point.time <= last.time { return .skipped }

        let today = TrackStore.dayName(point.time)
        let isNewDay = today != day
        if isNewDay {
            day = today
            points = []
        }
        points.append(point)

        // Час без движения (обед, вечер в домике): запись дремлет, чтобы не сажать батарею.
        if let still = anchor, still.meters(to: point) < 60 {
            if point.time.timeIntervalSince(still.time) > Self.idleLimit {
                isDozing = true
                return isNewDay ? .newDay : .dozed
            }
        } else {
            anchor = point
        }
        return isNewDay ? .newDay : .saved
    }

    /// Дремлем: место известно грубо, поэтому «сдвинулся» — это дальше своей же погрешности.
    /// В горах без Wi-Fi погрешность бывает больше километра: такие точки тоже годятся, порог растёт вместе с ней.
    func doze(_ point: TrackPoint, now: Date) -> Doze {
        guard let still = anchor else { return .moved }
        if point.accuracy >= 0, point.accuracy <= 3_000, abs(point.time.timeIntervalSince(now)) < 60,
           still.meters(to: point) > max(80, point.accuracy) {
            return .moved
        }
        return now.timeIntervalSince(still.time) > Self.idleLimit + Self.dozeLimit ? .expired(since: still.time) : .still
    }
}
