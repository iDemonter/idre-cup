import CoreLocation
import Foundation

/// Трасса или лифт, по которым прошёл участок трека.
struct SlopeName: Equatable {
    /// Одинаков у всех отрезков одной трассы: по нему ищется прошлый спуск там же.
    let key: String
    /// «28 Carvingsvängen», «Nord 6:an».
    let title: String
    /// Время на самой трассе, с. Только если она пройдена почти целиком: иначе сравнивать нечестно.
    let lap: Double?
}

/// Узнаёт трассу и лифт по линиям карты, прямо на телефоне: без связи и сразу, а не после пересчёта на сервере.
/// Путь участка делится между ближайшими линиями; имя даёт та, вдоль которой пройдено больше всего.
/// Проверено на выдуманных днях server/test/day-sim.js: 98 спусков и 101 подъём в Idre, Åre и Vemdalsskalet — без ошибок.
final class SlopeNames {
    static let shared = SlopeNames()

    private struct Line {
        let key: String
        let title: String
        let path: [(east: Double, north: Double)]
    }

    private struct Hill {
        let frame: LocalFrame
        let runs: [Line]
        let lifts: [Line]
        /// Длина трассы целиком, м.
        let lengths: [String: Double]
    }

    private struct Span: Hashable {
        let start: Date
        let end: Date
    }

    private struct Answer {
        let name: SlopeName?
    }

    /// Дальше этого от линии — уже не она, м.
    private static let runReach = 40.0
    private static let liftReach = 35.0
    /// Какую часть пути надо пройти вдоль линии, чтобы участок получил её имя.
    private static let runShare = 0.3
    private static let liftShare = 0.5
    /// Какая часть трассы считается «целиком».
    private static let lapShare = 0.85

    private var hills: [String: Hill] = [:]
    private var known: [Span: Answer] = [:]

    /// Незаконченный участок ещё растёт: его ответ не запоминается.
    func name(kind: TrackSegment.Kind, points: ArraySlice<TrackPoint>, isFinished: Bool) -> SlopeName? {
        guard let first = points.first, let last = points.last else { return nil }
        let span = Span(start: first.time, end: last.time)
        if let answer = known[span] { return answer.name }
        let name = find(kind: kind, points: points, from: first)
        if isFinished { known[span] = Answer(name: name) }
        return name
    }

    private func find(kind: TrackSegment.Kind, points: ArraySlice<TrackPoint>, from first: TrackPoint) -> SlopeName? {
        guard let id = ResortModel.nearest(to: first.coordinate), let place = hill(id) else { return nil }
        let lines = kind == .run ? place.runs : place.lifts
        let reach = kind == .run ? Self.runReach : Self.liftReach

        struct Passed {
            let title: String
            var length: Double
            let from: Date
            var to: Date
        }
        var passed: [String: Passed] = [:]
        var total = 0.0
        var previous: (east: Double, north: Double)?
        for point in points {
            let spot = place.frame.local(point.coordinate)
            var step = 0.0
            if let before = previous {
                step = hypot(spot.east - before.east, spot.north - before.north)
                if step < 10 { continue }
            }
            previous = spot
            total += step
            var best: Line?
            var gap = reach
            for line in lines {
                for index in line.path.indices.dropFirst() {
                    let away = Self.distance(spot, line.path[index - 1], line.path[index])
                    if away < gap {
                        gap = away
                        best = line
                    }
                }
            }
            guard let best else { continue }
            var entry = passed[best.key] ?? Passed(title: best.title, length: 0, from: point.time, to: point.time)
            entry.length += step
            entry.to = point.time
            passed[best.key] = entry
        }

        guard let top = passed.max(by: { $0.value.length < $1.value.length }),
              top.value.length >= total * (kind == .run ? Self.runShare : Self.liftShare), top.value.length > 0 else { return nil }
        let whole = place.lengths[top.key] ?? .infinity
        let lap = kind == .run && top.value.length >= whole * Self.lapShare ? top.value.to.timeIntervalSince(top.value.from) : nil
        return SlopeName(key: top.key, title: top.value.title, lap: lap)
    }

    /// Трасса, на которой стоит человек: ближайшая линия карты не дальше `reach` метров. «39 Glidaren».
    func nearest(to spot: CLLocationCoordinate2D, within reach: Double = 60) -> String? {
        guard let id = ResortModel.nearest(to: spot), let place = hill(id) else { return nil }
        let here = place.frame.local(spot)
        var title: String?
        var gap = reach
        for line in place.runs {
            for index in line.path.indices.dropFirst() {
                let away = Self.distance(here, line.path[index - 1], line.path[index])
                if away < gap {
                    gap = away
                    title = line.title
                }
            }
        }
        return title
    }

    private func hill(_ id: String) -> Hill? {
        if let ready = hills[id] { return ready }
        let data = PisteData.load(id == "idre" ? "pistes" : "pistes-\(id)")
        guard !data.pistes.isEmpty else { return nil }
        let frame = LocalFrame(origin: data.summitCoordinate)
        var lengths: [String: Double] = [:]
        var runs: [Line] = []
        for piste in data.pistes {
            let isHimmel = piste.resort == "himmel"
            let number = isHimmel ? piste.number.map { Format.trail($0) } : piste.display ?? piste.number.map { String($0) }
            // Без номера и имени подписать нечем.
            guard let key = number ?? piste.name else { continue }
            let title = [number, piste.name].compactMap { $0 }.joined(separator: " ")
            runs.append(Line(key: key, title: piste.name == nil ? "Трасса \(title)" : title, path: piste.coords.map { frame.local($0) }))
            if !piste.isAlternative { lengths[key, default: 0] += Double(piste.length) }
        }
        let lifts = data.lifts.compactMap { lift -> Line? in
            guard let title = lift.name ?? lift.code.map({ "Лифт \($0)" }) else { return nil }
            return Line(key: String(lift.id), title: title, path: lift.coords.map { frame.local($0) })
        }
        let ready = Hill(frame: frame, runs: runs, lifts: lifts, lengths: lengths)
        hills[id] = ready
        return ready
    }

    /// Расстояние от точки до отрезка, м.
    private static func distance(_ spot: (east: Double, north: Double), _ from: (east: Double, north: Double), _ to: (east: Double, north: Double)) -> Double {
        let dx = to.east - from.east
        let dy = to.north - from.north
        let square = dx * dx + dy * dy
        let share = square > 0 ? min(1, max(0, ((spot.east - from.east) * dx + (spot.north - from.north) * dy) / square)) : 0
        return hypot(spot.east - from.east - dx * share, spot.north - from.north - dy * share)
    }
}
