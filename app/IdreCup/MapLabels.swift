import Foundation

/// Откуда режим «Где вы живёте?» показывает весь посёлок Idre Fjäll: высота камеры и точка под ней, метры от вершины.
/// Отсюда видны названия всех районов, а метка встаёт между ними и ни одного не закрывает (MapLabelsTests).
enum VillageView {
    static let distance = 7_000.0
    static let east = -1_132.0
    static let north = -567.0
}

/// Подпись или значок на карте: середина в метрах от вершины, размер в точках экрана.
struct MapBox: Equatable {
    var east: Double
    var north: Double
    let width: Double
    let height: Double
}

/// Расстановка подписей на карте, которая смотрит отвесно вниз. Подпись не накрывает значки и другие подписи:
/// если на своём месте тесно, она встаёт на ближайшее свободное, а если рядом свободного нет — её не видно.
/// Всё зависит только от масштаба: пока карту двигают, подписи стоят на местах.
struct MapLabelLayout {
    /// Точек экрана в метре.
    let scale: Double

    /// Дальше подпись от своего места не отходит, метры: между соседними районами около 250.
    static let reach = 130.0
    /// Просвет до соседней подписи и до значка, точки экрана.
    static let labelGap = 4.0
    static let badgeGap = 3.0
    private static let step = 2.0

    /// Куда сдвигать: сначала вверх, вниз, вправо и влево, потом наискосок.
    private static let ways: [(east: Double, north: Double)] = [0, 8, 4, 12, 1, 2, 3, 5, 6, 7, 9, 10, 11, 13, 14, 15].map {
        let angle = Double($0) * Double.pi / 8
        return (sin(angle), cos(angle))
    }

    /// Масштаб карты Apple по высоте камеры: угол камеры — 30° на высоту экрана (сверено по снимку).
    static func scale(distance: Double, screenHeight: Double = 874) -> Double {
        screenHeight / (2 * tan(Double.pi / 12) * distance)
    }

    /// Где встанут подписи, в том же порядке; nil — места нет. Кто раньше в списке, тот выбирает первым.
    func places(for labels: [MapBox], around badges: [MapBox]) -> [MapBox?] {
        var placed: [MapBox] = []
        return labels.map { label in
            let place = nearest(to: label) { box in
                !badges.contains { overlap(box, $0, gap: Self.badgeGap) } && !placed.contains { overlap(box, $0, gap: Self.labelGap) }
            }
            if let place { placed.append(place) }
            return place
        }
    }

    private func nearest(to label: MapBox, isFree: (MapBox) -> Bool) -> MapBox? {
        if isFree(label) { return label }
        for shift in stride(from: Self.step, through: Self.reach * scale, by: Self.step) {
            for way in Self.ways {
                var moved = label
                moved.east += way.east * shift / scale
                moved.north += way.north * shift / scale
                if isFree(moved) { return moved }
            }
        }
        return nil
    }

    private func overlap(_ one: MapBox, _ other: MapBox, gap: Double) -> Bool {
        abs(one.east - other.east) * scale < (one.width + other.width) / 2 + gap
            && abs(one.north - other.north) * scale < (one.height + other.height) / 2 + gap
    }
}
