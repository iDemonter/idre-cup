import XCTest
#if canImport(IdreCupTrack)
@testable import IdreCupTrack
#endif

/// Названия районов на карте жилья: не накрывают значки и друг друга, а со всего посёлка видны все.
final class MapLabelsTests: XCTestCase {
    private let layout = MapLabelLayout(scale: 0.25)

    private func box(_ east: Double, _ north: Double, width: Double = 80, height: Double = 21) -> MapBox {
        MapBox(east: east, north: north, width: width, height: height)
    }

    private func meters(_ one: MapBox, _ other: MapBox) -> Double {
        hypot(one.east - other.east, one.north - other.north)
    }

    // MARK: - Правила

    func testFreeLabelStaysInPlace() {
        let label = box(0, 0)
        XCTAssertEqual(layout.places(for: [label], around: [box(0, 400, width: 26, height: 26)]), [label])
    }

    /// Значок стоит на конце подписи, как «10» на «Fjällbyn»: подпись отходит на ближайшее место, где его видно.
    func testLabelStepsAsideFromBadge() throws {
        let label = box(0, 0)
        let badge = box(144, 0, width: 26, height: 26)
        let place = try XCTUnwrap(layout.places(for: [label], around: [badge])[0])
        XCTAssertGreaterThan(meters(place, label), 0)
        XCTAssertTrue(isClear(place, badge, scale: 0.25))
        XCTAssertLessThan(meters(place, label) * 0.25, 24)
    }

    func testSecondLabelMakesRoomForFirst() throws {
        let first = box(0, 0)
        let second = box(100, -20)
        let places = layout.places(for: [first, second], around: [])
        XCTAssertEqual(places[0], first)
        let moved = try XCTUnwrap(places[1])
        XCTAssertTrue(isClear(moved, first, scale: 0.25))
        XCTAssertLessThanOrEqual(meters(moved, second), MapLabelLayout.reach)
    }

    func testLabelWithoutRoomIsHidden() {
        let wall = stride(from: -400.0, through: 400, by: 80).flatMap { east in
            stride(from: -400.0, through: 400, by: 80).map { box(east, $0, width: 26, height: 26) }
        }
        XCTAssertEqual(layout.places(for: [box(0, 0)], around: wall), [nil])
    }

    // MARK: - Idre Fjäll

    /// Экраны iPhone, на которых работает приложение, кроме SE: ширина и высота в точках.
    private let phones: [(width: Double, height: Double)] = [
        (375, 812), (390, 844), (393, 852), (402, 874), (414, 896), (420, 912), (428, 926), (430, 932), (440, 956),
    ]

    /// Режим начинает со всего посёлка: названия всех десяти районов видны целиком, метка ни одного не закрывает.
    func testWholeVillageShowsEveryName() throws {
        let resort = try Resort()
        for phone in phones {
            let scale = MapLabelLayout.scale(distance: VillageView.distance, screenHeight: phone.height)
            let places = resort.places(distance: VillageView.distance, scale: scale)
            // HomePin: 44 на 54 точки, остриё — в середине карты.
            let pin = box(VillageView.east, VillageView.north + 27 / scale, width: 44, height: 54)
            for (name, place) in zip(resort.names, places) where resort.isVillage(name) {
                guard let place else {
                    XCTFail("\(name) не видно на экране \(phone)")
                    continue
                }
                let edge = abs(place.east - VillageView.east) * scale + place.width / 2
                XCTAssertLessThanOrEqual(edge, phone.width / 2, "\(name) уходит за край экрана \(phone)")
                XCTAssertTrue(isClear(place, pin, scale: scale, gap: 1), "метка закрывает \(name) на экране \(phone)")
            }
        }
    }

    /// Название, которому не хватило места, появляется, когда карту приблизят: с четырёх километров видны все.
    func testEveryNameIsShownFromNearby() throws {
        let resort = try Resort()
        for height in [667.0, 812, 874, 956] {
            for distance in stride(from: 2_600.0, through: 4_000, by: 100) {
                let scale = MapLabelLayout.scale(distance: distance, screenHeight: height)
                for (name, place) in zip(resort.names, resort.places(distance: distance, scale: scale)) {
                    XCTAssertNotNil(place, "\(name) не видно: \(distance), \(height)")
                }
            }
        }
    }

    /// С любой высоты, на любом экране и с крупным текстом подписи ничего не накрывают и стоят у своих районов.
    func testNamesNeverCoverAnything() throws {
        let resort = try Resort()
        for height in [667.0, 812, 874, 956] {
            for text in [1.0, 1.5] {
                for distance in stride(from: 2_600.0, through: 20_000, by: 200) {
                    let scale = MapLabelLayout.scale(distance: distance, screenHeight: height)
                    let labels = resort.labels(text: text)
                    let badges = resort.badges(distance: distance)
                    let places = MapLabelLayout(scale: scale).places(for: labels, around: badges)
                    let shown = places.compactMap { $0 }
                    for (index, place) in shown.enumerated() {
                        XCTAssertTrue(badges.allSatisfy { isClear(place, $0, scale: scale) }, "значок накрыт: \(distance), \(height)")
                        XCTAssertTrue(shown[..<index].allSatisfy { isClear(place, $0, scale: scale) }, "подписи касаются: \(distance), \(height)")
                    }
                    for (label, place) in zip(labels, places) {
                        if let place { XCTAssertLessThanOrEqual(meters(label, place), MapLabelLayout.reach + 0.001) }
                    }
                }
            }
        }
    }

    /// Между прямоугольниками на экране есть просвет.
    private func isClear(_ one: MapBox, _ other: MapBox, scale: Double, gap: Double = 2) -> Bool {
        abs(one.east - other.east) * scale >= (one.width + other.width) / 2 + gap
            || abs(one.north - other.north) * scale >= (one.height + other.height) / 2 + gap
    }
}

/// Районы, номера трасс и подъёмники из файлов приложения.
private struct Resort {
    private struct Pistes: Decodable {
        struct Piste: Decodable {
            let label: Bool
            let show: Double?
            let mid: [Double]
        }

        struct Lift: Decodable {
            let code: String?
            let show: Double?
            let mid: [Double]?
        }

        let summit: [Double]
        let pistes: [Piste]
        let lifts: [Lift]
    }

    private struct Scenery: Decodable {
        struct Area: Decodable {
            let name: String
            let east: Double
            let north: Double
        }

        let areas: [Area]
    }

    private let pistes: Pistes
    private let areas: [Scenery.Area]

    /// Ширина подписей на iPhone с обычным размером текста, по снимку экрана.
    private let widths: [String: Double] = [
        "Askebyn": 74, "Centrum": 77, "Centrumbyn": 103, "Copernicus": 97, "Dalsbyn": 74, "Fjällbyn": 78, "Gammelbyn": 95,
        "Merkurius": 89, "Neptunus": 84, "Skogsbyn": 84, "Söderbyn": 84, "Söderhöjden": 110, "Toppheden": 91, "Västbyn": 74,
    ]

    init() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("IdreCup/Resources")
        let decoder = JSONDecoder()
        pistes = try decoder.decode(Pistes.self, from: Data(contentsOf: folder.appendingPathComponent("pistes.json")))
        areas = try decoder.decode(Scenery.self, from: Data(contentsOf: folder.appendingPathComponent("scenery.json"))).areas
            .sorted { $0.name.compare($1.name, locale: Locale(identifier: "sv_SE")) == .orderedAscending }
    }

    var names: [String] { areas.map(\.name) }

    /// Остальные четыре района — в соседнем Himmelfjäll, в трёх километрах к западу.
    func isVillage(_ name: String) -> Bool {
        areas.contains { $0.name == name && $0.east > -2_500 }
    }

    func labels(text: Double = 1) -> [MapBox] {
        areas.map { MapBox(east: $0.east, north: $0.north, width: (widths[$0.name] ?? 110) * text, height: 21 * text) }
    }

    /// Значки, которые видны с этой высоты: те же условия, что в HomePlacingScreen.
    func badges(distance: Double) -> [MapBox] {
        let numbers = pistes.pistes.filter { $0.label && distance <= ($0.show ?? 8_000) }.map { box($0.mid, side: 26) }
        let lifts = pistes.lifts.filter { $0.code != nil && distance <= ($0.show ?? 4_500) }.compactMap { lift in lift.mid.map { box($0, side: 22) } }
        return numbers + lifts
    }

    func places(distance: Double, scale: Double) -> [MapBox?] {
        MapLabelLayout(scale: scale).places(for: labels(), around: badges(distance: distance))
    }

    private func box(_ at: [Double], side: Double) -> MapBox {
        let north = (at[0] - pistes.summit[0]) * 111_320
        let east = (at[1] - pistes.summit[1]) * 111_320 * cos(pistes.summit[0] * .pi / 180)
        return MapBox(east: east, north: north, width: side, height: side)
    }
}
