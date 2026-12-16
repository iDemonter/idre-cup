import Foundation

/// Общий вид небольшого курорта: камера стоит у подножия и смотрит в гору, а расстояние такое,
/// чтобы все трассы вошли в экран между шапкой и нижней панелью.
/// Углы и поля подобраны под высокий экран iPhone; объектив модели — 50° по высоте (TerrainView).
enum ResortOverview {
    private struct Spot {
        let east: Double
        let north: Double
        let up: Double
    }

    /// Какую долю расстояния до точки можно занять вбок и вверх от середины экрана (с запасом под значки).
    private static let sideRoom = 0.172
    private static let heightRoom = 0.235
    private static let pitch: Double = 50

    /// usual — куда смотреть, если трассы спускаются в разные стороны и «в гору» не определить.
    static func camera(for data: PisteData, terrain: TerrainData, usual: Double) -> ModelCamera? {
        let frame = LocalFrame(origin: data.summitCoordinate)
        let lines = data.pistes.map { piste in
            piste.coords.map { pair -> Spot in
                let place = frame.local(pair)
                return spot(place.east, place.north, terrain)
            }
        }
        let spots = lines.flatMap { $0 }
        guard !spots.isEmpty else { return nil }
        var headings = [usual]
        if let uphill = uphill(lines) {
            headings = stride(from: -45.0, through: 45, by: 15).map { uphill + $0 }
        }
        return headings.map { fit(spots, heading: $0, terrain: terrain) }.min { $0.distance < $1.distance }
    }

    private static func spot(_ east: Double, _ north: Double, _ terrain: TerrainData) -> Spot {
        Spot(east: east, north: north, up: terrain.height(east: east, north: north) * terrain.exaggeration)
    }

    /// Курс от подножия к вершине, средний по трассам (чем больше перепад, тем важнее трасса).
    /// nil — трассы смотрят в разные стороны.
    private static func uphill(_ lines: [[Spot]]) -> Double? {
        var east = 0.0, north = 0.0, total = 0.0
        for line in lines {
            guard let top = line.max(by: { $0.up < $1.up }), let bottom = line.min(by: { $0.up < $1.up }) else { continue }
            let length = hypot(top.east - bottom.east, top.north - bottom.north)
            let drop = top.up - bottom.up
            guard length > 1 else { continue }
            east += (top.east - bottom.east) / length * drop
            north += (top.north - bottom.north) / length * drop
            total += drop
        }
        guard total > 0, hypot(east, north) / total > 0.7 else { return nil }
        return atan2(east, north) * 180 / .pi
    }

    /// Самая близкая камера с этим курсом, при которой видны все точки.
    private static func fit(_ spots: [Spot], heading: Double, terrain: TerrainData) -> ModelCamera {
        let turn = heading * .pi / 180
        let tilt = pitch * .pi / 180
        // Вправо и вперёд от камеры по земле.
        let turned = spots.map { (right: $0.east * cos(turn) - $0.north * sin(turn), ahead: $0.east * sin(turn) + $0.north * cos(turn), up: $0.up) }
        let rights = turned.map(\.right), aheads = turned.map(\.ahead)
        let right = ((rights.min() ?? 0) + (rights.max() ?? 0)) / 2
        let near = aheads.min() ?? 0
        let deep = (aheads.max() ?? 0) - near
        var best: ModelCamera?
        for step in 0...12 {
            let ahead = near + deep * (Double(step) / 12 * 1.4 - 0.2)
            let east = right * cos(turn) + ahead * sin(turn)
            let north = -right * sin(turn) + ahead * cos(turn)
            let up = spot(east, north, terrain).up
            var distance = 300.0
            for point in turned {
                let side = point.right - right
                let far = point.ahead - ahead
                let rise = point.up - up
                // Насколько точка ближе к камере, чем середина кадра.
                let closer = rise * cos(tilt) - far * sin(tilt)
                distance = max(distance, abs(side) / sideRoom + closer, abs(far * cos(tilt) + rise * sin(tilt)) / heightRoom + closer)
            }
            if best.map({ distance < $0.distance }) ?? true {
                best = ModelCamera(id: 0, east: east, north: north, distance: distance, heading: (heading + 720).truncatingRemainder(dividingBy: 360), pitch: pitch)
            }
        }
        return best ?? ModelCamera(id: 0, east: 0, north: 0, distance: 2_500, heading: heading, pitch: pitch)
    }
}
