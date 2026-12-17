import CoreLocation
import MapKit
import SwiftUI

/// 3D-модель курорта для вида «Модель»: трассы, рельеф, окружение и камеры.
/// У Idre файлы pistes.json, terrain.json, terrain.jpg, scenery.json; у других курортов
/// те же файлы с суффиксом «-<id>» (собирает workflow «3D-модель курорта», настройки — tools/models.json).
/// id совпадает с id курорта в каталоге сезона: по нему лист выбора курорта открывает модель.
struct ResortModel {
    let id: String
    let name: String
    let data: PisteData
    let terrain: TerrainData?
    let scenery: SceneryData?
    /// Имя раскраски горы в бандле (без .jpg).
    let textureName: String
    /// Общий вид модели и «Весь район».
    let overview: ModelCamera
    let area: ModelCamera
    /// Камера Apple Maps для «Весь район»: центр в метрах от вершины и расстояние.
    let areaMapCenter: (east: Double, north: Double)
    let areaMapDistance: Double

    var isIdre: Bool { id == "idre" }

    /// Idre Fjäll с соседним Himmelfjäll и вершиной Städjan.
    static func idre(data: PisteData, terrain: TerrainData?) -> ResortModel {
        ResortModel(
            id: "idre",
            name: "Idre Fjäll",
            data: data,
            terrain: terrain,
            scenery: SceneryData.load(),
            textureName: "terrain",
            // С юго-запада, как на официальной карте курорта.
            overview: ModelCamera(id: 0, east: -900, north: -350, distance: 6_400, heading: 55, pitch: 54),
            // С востока на запад: район вытянут с запада на восток и так целиком входит в высокий экран.
            area: ModelCamera(id: 0, east: -2_000, north: 1_350, distance: 16_000, heading: 270, pitch: 50),
            areaMapCenter: (-2_000, 1_350),
            areaMapDistance: 21_000
        )
    }

    /// Модели других курортов, которые лежат в приложении: id курорта в каталоге → название.
    /// Vemdalen — три модели: курорты стоят в 5–10 км друг от друга.
    static let names: [String: String] = [
        "are": "Åre",
        "vemdalsskalet": "Vemdalsskalet",
        "bjornrike": "Björnrike",
        "klovsjo-storhogna": "Klövsjö / Storhogna",
        // Предложение 11: остальные курорты Åre и горки Стокгольма в том же виде, что Idre.
        "duved-tegefjall": "Duved · Tegefjäll",
        "edsasdalen": "Edsåsdalen",
        "hammarbybacken": "Hammarbybacken",
        "flottsbro": "Flottsbro",
        "vasjobacken": "Väsjöbacken",
        "ekebyhovsbacken": "Ekebyhovsbacken",
    ]
    /// Курорты каталога, которые лежат на чужой модели: Vargliften — на модели Vemdalsskalet.
    static let aliases = ["vemdalsskalet-vargliften": "vemdalsskalet"]
    /// Где лежат трассы курорта: середина и радиус в метрах. По ним телефон понимает, на каком он курорте.
    private static let places: [(id: String, lat: Double, lon: Double, radius: Double)] = [
        ("idre", 61.8943, 12.8087, 3_600),
        ("are", 63.4112, 13.0993, 4_700),
        ("duved-tegefjall", 63.4064, 12.9512, 2_100),
        ("edsasdalen", 63.3452, 13.0594, 700),
        ("vemdalsskalet", 62.4896, 13.9563, 1_700),
        ("bjornrike", 62.4203, 13.9647, 1_400),
        ("klovsjo-storhogna", 62.5016, 14.1374, 2_500),
        ("hammarbybacken", 59.3003, 18.1124, 500),
        ("flottsbro", 59.2290, 17.8807, 500),
        ("vasjobacken", 59.4530, 17.9741, 500),
        ("ekebyhovsbacken", 59.2795, 17.8329, 500),
    ]

    /// Курорт, на котором сейчас это место (с запасом в полтора километра), или nil.
    static func nearest(to spot: CLLocationCoordinate2D) -> String? {
        let here = CLLocation(latitude: spot.latitude, longitude: spot.longitude)
        let gaps = places.map { place in
            (id: place.id, gap: here.distance(from: CLLocation(latitude: place.lat, longitude: place.lon)) - place.radius)
        }
        return gaps.min { $0.gap < $1.gap }.flatMap { $0.gap < 1_500 ? $0.id : nil }
    }

    /// Сколько трасс нарисовано на карте курорта: то же число, что в листе «Что на карте».
    /// В каталоге сервера только зачётные трассы, без нарисованных от руки, поэтому у Åre там меньше.
    /// Читается из бандла один раз. Курорта на чужой модели (aliases) здесь нет: у модели трассы соседа.
    static let trailCounts: [String: Int] = Dictionary(
        uniqueKeysWithValues: names.keys.map { ($0, PisteData.load("pistes-\($0)").labelled.count) }
    )

    static var bundled: [String] { Array(names.keys) + Array(aliases.keys) }

    static func load(_ asked: String) -> ResortModel? {
        let id = aliases[asked] ?? asked
        guard let name = names[id], let terrain = TerrainData.load("terrain-\(id)") else { return nil }
        let data = PisteData.load("pistes-\(id)")
        guard !data.pistes.isEmpty else { return nil }
        let scenery = SceneryData.load("scenery-\(id)")
        if id == "are" {
            return ResortModel(
                id: id,
                name: name,
                data: data,
                terrain: terrain,
                scenery: scenery,
                textureName: "terrain-are",
                // С юга, из долины: внизу посёлок, вверху Åreskutan, справа Björnen.
                overview: ModelCamera(id: 0, east: 300, north: -2_600, distance: 9_000, heading: 0, pitch: 52),
                // Åre by и Björnen целиком, с юго-востока.
                area: ModelCamera(id: 0, east: 900, north: -2_800, distance: 15_000, heading: 340, pitch: 48),
                areaMapCenter: (900, -2_800),
                areaMapDistance: 17_000
            )
        }
        // Небольшие курорты: от подножия в гору, расстояние — чтобы вошли все трассы (ResortOverview).
        // Курорт вытянут с запада на восток, а склоны смотрят в разные стороны: смотрим вдоль, с востока.
        let frame = LocalFrame(origin: data.summitCoordinate)
        let mids = data.pistes.map { frame.local($0.mid) }
        let east = mids.map(\.east), north = mids.map(\.north)
        let wide = (east.max() ?? 0) - (east.min() ?? 0)
        let tall = (north.max() ?? 0) - (north.min() ?? 0)
        let overview = ResortOverview.camera(for: data, terrain: terrain, usual: wide > tall * 1.5 ? 270 : 0)
            ?? ModelCamera(id: 0, east: 0, north: 0, distance: 2_500, heading: 0, pitch: 50)
        return ResortModel(
            id: id,
            name: name,
            data: data,
            terrain: terrain,
            scenery: scenery,
            textureName: "terrain-\(id)",
            overview: overview,
            area: ModelCamera(id: 0, east: overview.east, north: overview.north, distance: overview.distance * 1.5, heading: overview.heading + 20, pitch: 46),
            areaMapCenter: (overview.east, overview.north),
            areaMapDistance: overview.distance * 2
        )
    }

    /// «Обзор» на Apple Maps: у Idre от вершины, у остальных то же место и тот же курс, что у модели.
    var overviewMapCamera: MapCamera {
        if isIdre {
            return MapCamera(centerCoordinate: data.summitCoordinate, distance: 9_500, heading: 0, pitch: 45)
        }
        return MapCamera(
            centerCoordinate: LocalFrame(origin: data.summitCoordinate).coordinate(east: overview.east, north: overview.north),
            distance: overview.distance * 1.4,
            heading: overview.heading,
            pitch: 45
        )
    }

    /// «Весь район» на Apple Maps.
    var areaMapCamera: MapCamera {
        MapCamera(
            centerCoordinate: LocalFrame(origin: data.summitCoordinate).coordinate(east: areaMapCenter.east, north: areaMapCenter.north),
            distance: areaMapDistance,
            heading: area.heading,
            pitch: 40
        )
    }
}
