import Foundation

/// Спуск или подъём, найденный в треке.
struct TrackSegment: Identifiable {
    enum Kind {
        case run
        case lift
    }

    let id: Int
    let kind: Kind
    let start: Date
    let end: Date
    /// Перепад высоты, м (всегда положительный).
    let vertical: Double
    /// Путь по земле, м.
    let distance: Double
    /// Наибольшая скорость, которую держал несколько секунд подряд, м/с.
    let topSpeed: Double

    var duration: TimeInterval { end.timeIntervalSince(start) }
}

/// Итоги дня по треку.
struct DayStats {
    /// Лучшая удержанная скорость на спусках, м/с.
    var topSpeed = 0.0
    /// Сумма перепадов на спусках, м.
    var vertical = 0.0
    var runs = 0
    /// Путь на спусках, м.
    var runDistance = 0.0
    /// Весь записанный путь, м, и время в движении.
    var totalDistance = 0.0
    var movingTime: TimeInterval = 0
    var pointCount = 0
    var segments: [TrackSegment] = []

    static let empty = DayStats()
}

/// Пороги разбора трека. Позже придут с сервера вместе с остальными правилами.
struct TrackRules {
    /// Сколько секунд надо держать скорость, чтобы она засчиталась (защита от скачков GPS).
    var holdSeconds = 3.0
    /// На сколько метров высота должна развернуться, чтобы закончился спуск или подъём.
    var reversal = 10.0
    /// Меньший перепад спуском или подъёмом не считается.
    var minVertical = 20.0
    /// Пауза в записи длиннее этой рвёт трек на части, с.
    var gap = 120.0
    /// Медленнее этого считаем, что человек стоит, м/с.
    var movingSpeed = 1.5

    static let standard = TrackRules()
}

/// Что не похоже на катание. Те же числа и правила, что на сервере (server/src/analyzer.js).
private enum Sanity {
    /// Машина: столько секунд подряд быстро в горку или очень быстро по ровному. На лыжах так не выйдет.
    static let carSeconds = 30.0
    static let climbSpeed = 8.0
    static let climbRise = 4.0
    /// Круче дороги не бывают: если весь быстрый кусок в среднем круче, это трасса или канатная дорога.
    static let roadGrade = 0.18
    static let flatSpeed = 12.0
    /// Поездка кончилась, если столько секунд никто не двигался быстрее шага.
    static let parkedSeconds = 60.0
    static let walkSpeed = 2.5
    /// Положе и быстрее этого на лыжах вниз не едут: трение.
    static let coastGrade = 0.05
    static let coastSpeed = 8.0
    /// Спуск и подъём занимают место: в домике высота плывёт, а человек сидит.
    static let clearExtent = 200.0
    static let minExtent = 60.0
    static let minProgress = 0.6
    /// Быстрее этого по вертикали не бывает: сбой датчика, м/с.
    static let maxSink = 15.0
}

/// Разбор трека на спуски и подъёмы.
///
/// Высота сглаживается, затем ищутся развороты: вершины и низины, от которых высота ушла
/// больше чем на `reversal`. Участок между соседними разворотами вниз = спуск, вверх = подъём.
/// Остановки посреди спуска его не рвут: высота при этом не разворачивается.
enum TrackAnalyzer {
    static func analyze(_ points: [TrackPoint], rules: TrackRules = .standard) -> DayStats {
        var stats = DayStats()
        let count = points.count
        stats.pointCount = count
        guard count >= 2 else { return stats }

        // Шаг от предыдущей точки, скорость, разрывы записи.
        var step = [Double](repeating: 0, count: count)
        var speed = [Double](repeating: 0, count: count)
        var breakBefore = [Bool](repeating: false, count: count)
        speed[0] = max(points[0].speed, 0)
        for index in 1..<count {
            let seconds = points[index].time.timeIntervalSince(points[index - 1].time)
            if seconds <= 0 || seconds > rules.gap {
                breakBefore[index] = true
                speed[index] = max(points[index].speed, 0)
                continue
            }
            let moved = points[index - 1].meters(to: points[index])
            step[index] = moved
            speed[index] = points[index].speed >= 0 ? points[index].speed : moved / seconds
        }

        // Сглаженная высота: среднее по соседним точкам в пределах 10 секунд.
        let altitude = knownAltitudes(points)
        var height = [Double](repeating: 0, count: count)
        for index in 0..<count {
            var sum = 0.0
            var used = 0.0
            for near in max(0, index - 4)...min(count - 1, index + 4) {
                if abs(points[near].time.timeIntervalSince(points[index].time)) <= 10 {
                    sum += altitude[near]
                    used += 1
                }
            }
            height[index] = sum / max(used, 1)
        }

        // Дорога на машине в путь и время дня не входит.
        let driven = vehicleMask(points, speed: speed, height: height, step: step, breakBefore: breakBefore)
        for index in 1..<count {
            if driven[index] != driven[index - 1] { breakBefore[index] = true }
            if breakBefore[index] || driven[index] { continue }
            stats.totalDistance += step[index]
            if speed[index] >= rules.movingSpeed {
                stats.movingTime += points[index].time.timeIntervalSince(points[index - 1].time)
            }
        }

        // Развороты высоты. Каждый непрерывный кусок записи даёт свою цепочку.
        var chains: [[Int]] = []
        var chain: [Int] = [0]
        var direction = 0
        var extreme = 0
        for index in 1..<count {
            if breakBefore[index] {
                if chain.last != extreme { chain.append(extreme) }
                if chain.last != index - 1 { chain.append(index - 1) }
                chains.append(chain)
                chain = [index]
                direction = 0
                extreme = index
                continue
            }
            if direction == 0 {
                if height[index] >= height[extreme] + rules.reversal {
                    direction = 1
                    extreme = index
                } else if height[index] <= height[extreme] - rules.reversal {
                    direction = -1
                    extreme = index
                }
            } else if direction == 1 {
                if height[index] > height[extreme] {
                    extreme = index
                } else if height[index] <= height[extreme] - rules.reversal {
                    chain.append(extreme)
                    direction = -1
                    extreme = index
                }
            } else {
                if height[index] < height[extreme] {
                    extreme = index
                } else if height[index] >= height[extreme] + rules.reversal {
                    chain.append(extreme)
                    direction = 1
                    extreme = index
                }
            }
        }
        if chain.last != extreme { chain.append(extreme) }
        if chain.last != count - 1 { chain.append(count - 1) }
        chains.append(chain)

        // Участки между разворотами.
        var nextID = 0
        for pivots in chains where !driven[pivots[0]] {
            for position in 1..<max(pivots.count, 1) {
                let from = pivots[position - 1]
                let to = pivots[position]
                guard to > from else { continue }
                let change = height[to] - height[from]
                guard abs(change) >= rules.minVertical else { continue }

                // Стояние в начале и в конце участка в него не входит.
                var first = from
                var last = to
                while first < last && speed[first + 1] < rules.movingSpeed { first += 1 }
                while last > first && speed[last] < rules.movingSpeed { last -= 1 }
                guard last > first else { continue }

                var distance = 0.0
                for index in (first + 1)...last {
                    distance += step[index]
                }
                guard plausible(points, first: first, last: last, change: change, distance: distance) else { continue }
                nextID += 1
                stats.segments.append(TrackSegment(
                    id: nextID,
                    kind: change < 0 ? .run : .lift,
                    start: points[first].time,
                    end: points[last].time,
                    vertical: abs(change),
                    distance: distance,
                    topSpeed: heldSpeed(speed, points, from: first, to: last, hold: rules.holdSeconds)
                ))
            }
        }

        for segment in stats.segments where segment.kind == .run {
            stats.runs += 1
            stats.vertical += segment.vertical
            stats.runDistance += segment.distance
            stats.topSpeed = max(stats.topSpeed, segment.topSpeed)
        }
        return stats
    }

    /// Высота точек. Ровно 0 — телефон её не знает: берём последнюю известную.
    private static func knownAltitudes(_ points: [TrackPoint]) -> [Double] {
        var last = points.first { $0.altitude != 0 }?.altitude ?? 0
        return points.map { point in
            if point.altitude != 0 { last = point.altitude }
            return last
        }
    }

    /// Где ехали на машине (или автобусе): true у каждой такой точки.
    private static func vehicleMask(_ points: [TrackPoint], speed: [Double], height: [Double], step: [Double], breakBefore: [Bool]) -> [Bool] {
        let count = points.count
        let time = points.map { $0.time.timeIntervalSinceReferenceDate }
        var mask = [Bool](repeating: false, count: count)
        // Уклон каждого быстрого куска целиком, от одной медленной точки до другой.
        var steep = [Bool](repeating: false, count: count)
        var begin = 0
        while begin < count {
            guard speed[begin] >= Sanity.climbSpeed else {
                begin += 1
                continue
            }
            var end = begin
            var length = 0.0
            while end + 1 < count && !breakBefore[end + 1] && speed[end + 1] >= Sanity.climbSpeed {
                end += 1
                length += step[end]
            }
            if abs(height[end] - height[begin]) > length * Sanity.roadGrade {
                for index in begin...end { steep[index] = true }
            }
            begin = end + 1
        }

        var slow = -1      // последняя точка медленнее climbSpeed или разрыв
        var cruise = -1    // то же для flatSpeed
        var from = 0
        var found = false
        for index in 0..<count {
            if breakBefore[index] {
                slow = index - 1
                cruise = index - 1
            }
            if speed[index] < Sanity.climbSpeed { slow = index }
            if speed[index] < Sanity.flatSpeed { cruise = index }
            // Окно: самое короткое, в котором набралось carSeconds.
            while from + 1 < index && time[index] - time[from + 1] >= Sanity.carSeconds {
                from += 1
            }
            if time[index] - time[from] < Sanity.carSeconds || slow >= from || steep[index] { continue }
            let rise = height[index] - height[from]
            guard rise >= Sanity.climbRise || (cruise < from && rise >= 0) else { continue }
            found = true
            var back = index
            while back >= from && !mask[back] {
                mask[back] = true
                back -= 1
            }
        }
        guard found else { return mask }

        // Вся поездка целиком: в обе стороны, пока не постояли.
        func spread(_ order: [Int]) {
            var active = false
            var lastFast = 0.0
            for index in order {
                if mask[index] {
                    active = true
                    lastFast = time[index]
                    continue
                }
                guard active else { continue }
                if speed[index] > Sanity.walkSpeed { lastFast = time[index] }
                if abs(time[index] - lastFast) > Sanity.parkedSeconds {
                    active = false
                } else {
                    mask[index] = true
                }
            }
        }
        spread(Array(0..<count))
        spread(Array((0..<count).reversed()))
        return mask
    }

    /// Похож ли участок на спуск или подъём, а не на домик, сбой датчика или спокойную дорогу вниз.
    private static func plausible(_ points: [TrackPoint], first: Int, last: Int, change: Double, distance: Double) -> Bool {
        let seconds = points[last].time.timeIntervalSince(points[first].time)
        if seconds <= 0 || abs(change) / seconds > Sanity.maxSink { return false }
        var extent = 0.0
        for index in first...last {
            extent = max(extent, points[first].meters(to: points[index]))
        }
        if extent < Sanity.clearExtent && (extent < Sanity.minExtent || extent / seconds < Sanity.minProgress) { return false }
        let coasting = change < 0 && -change < distance * Sanity.coastGrade && distance / seconds >= Sanity.coastSpeed
        return !coasting
    }

    /// Наибольшая скорость, которая держалась не меньше `hold` секунд подряд.
    private static func heldSpeed(_ speed: [Double], _ points: [TrackPoint], from: Int, to: Int, hold: Double) -> Double {
        var best = 0.0
        var end = from
        for start in from...to {
            if end < start { end = start }
            while end < to && points[end].time.timeIntervalSince(points[start].time) < hold {
                end += 1
            }
            let span = points[end].time.timeIntervalSince(points[start].time)
            if span < hold { break }          // до конца участка осталось меньше hold секунд
            if span > hold + 3 { continue }   // дыра в записи, окно не считается
            var lowest = Double.infinity
            for index in start...end {
                lowest = min(lowest, speed[index])
            }
            best = max(best, lowest)
        }
        return best
    }
}
