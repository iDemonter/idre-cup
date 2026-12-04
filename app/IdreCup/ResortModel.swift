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
        // Небольшие курорты: камера с юга на середину трасс, расстояние — по разбросу трасс.
        let frame = LocalFrame(origin: data.summitCoordinate)
        let mids = data.pistes.map { frame.local($0.mid) }
        let east = mids.map(\.east), north = mids.map(\.north)
        let middle = (
            east: ((east.min() ?? 0) + (east.max() ?? 0)) / 2,
            north: ((north.min() ?? 0) + (north.max() ?? 0)) / 2
        )
        let wide = (east.max() ?? 0) - (east.min() ?? 0)
        let tall = (north.max() ?? 0) - (north.min() ?? 0)
        // Курорт вытянут с запада на восток (Klövsjö — Storhogna): смотрим вдоль, с востока,
        // чтобы на высоком экране он вошёл целиком, как «Весь район» у Idre.
        let along = wide > tall * 1.5
        // Горка (трассы умещаются в километр): камера ближе, иначе склон в 300 м теряется на экране.
        let span = max(wide, tall)
        let size = span < 1_000
            ? span * 2.2 + 600
            // Экран высокий: чтобы широкий курорт (Duved — Tegefjäll) вошёл по ширине, камера дальше.
            : (along ? max(wide * 1.1 + 1_500, 2_500) : max(span * 1.5 + 1_500, wide * 2.2 + 1_000, 2_500))
        let heading: Double = along ? 270 : 0
        return ResortModel(
            id: id,
            name: name,
            data: data,
            terrain: terrain,
            scenery: scenery,
            textureName: "terrain-\(id)",
            overview: ModelCamera(id: 0, east: middle.east, north: middle.north, distance: size, heading: heading, pitch: 52),
            area: ModelCamera(id: 0, east: middle.east, north: middle.north, distance: size * 1.5, heading: heading + 20, pitch: 46),
            areaMapCenter: middle,
            areaMapDistance: size * 1.6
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
