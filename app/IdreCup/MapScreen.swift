import MapKit
import SwiftUI

/// Карта трасс: 3D-модель горы или рельеф Apple Maps, поверх трассы по цветам сложности,
/// подъёмники и значки с номерами. Нажатие на значок открывает карточку трассы.
struct MapScreen: View {
    /// Idre — модель по умолчанию; из листа курортов открывается и модель другого курорта (Åre).
    private let idreModel: ResortModel
    @State private var model: ResortModel
    private var data: PisteData { model.data }
    private var terrain: TerrainData? { model.terrain }
    private var scenery: SceneryData? { model.scenery }

    @EnvironmentObject private var tracker: Tracker
    @EnvironmentObject private var homeStore: HomeStore
    @EnvironmentObject private var session: Session
    /// Часы работы и меню для карточек мест.
    @EnvironmentObject private var guide: ResortGuide
    /// Скачанные аватары друзей для кружков на карте: ключ «id-версия».
    @State private var friendPhotos: [String: UIImage] = [:]
    /// Короны по номеру трассы: для карточки трассы и режима «Свободные короны». Загружаются, когда понадобились.
    @State private var crowns: [Int: CrownRow] = [:]
    @State private var position: MapCameraPosition
    @State private var look: MapLook
    @State private var modelCamera: ModelCamera
    @State private var activePreset: String?
    /// Курорты сезона вне Idre и открытый сейчас из них (рисуется поверх Apple Maps).
    @State private var otherResorts: [ResortSummary] = []
    @State private var otherResort: ResortDetail?
    /// Предложение 11: лист выбора курорта и условия на открытом курорте (часы, сколько открыто).
    @State private var showsPicker = UserDefaults.standard.bool(forKey: "resortPicker")
    @State private var otherConditions: ConditionsReply?
    /// Лист «Что на карте»: обозначения, источники, версия.
    @State private var showsLegend = UserDefaults.standard.bool(forKey: "mapLegend")
    /// Нажали «где я», а место ещё неизвестно: покажем, когда придёт.
    @State private var waitsForMe = false
    @State private var meNote: String?
    /// Низ шапки на экране: значки модели под неё не заезжают.
    @State private var headerBottom: CGFloat = 0
    /// Погода и условия курорта, открытого на карте (MapWeatherChip).
    @State private var mapConditions: ConditionsReply?
    /// Условия спросили и не получили: карта честно пишет, что статуса трасс нет.
    @State private var conditionsFailed = false
    @State private var showsMapConditions = false
    /// Что открыто по сайту курорта и что из этого бледнеет на карте (считается раз, когда приходят условия).
    @State private var pisteStatus = SlopeStatus.unknown
    @State private var slopes = SlopeStatus.unknown
    /// Последний курорт, открытый на карте: «Главная» показывает его, если телефон далеко от курортов.
    @AppStorage("mapResort") private var mapResort = "idre-fjall"
    @State private var distance: Double = MapScreen.overviewDistance
    @State private var selectedID: Int?
    /// Выбранное на модели место: ресторан, прокат, ски-центр.
    @State private var selectedPlace: SceneryData.Place?
    /// Режим «поставить жильё»: следующее нажатие на карту ставит звёздочку.
    @State private var isPlacingHome = false

    /// Запрос с «Главной» показать место (сбор лыжной школы, событие курорта, где я): меняется на каждое нажатие.
    private let focus: MapFocus?
    /// Режим «Свободные короны»: включает экран корон, выключает крестик или уход с карты.
    @Binding private var showsFreeCrowns: Bool
    /// Для снимков экрана: -focusPlace «Наш домик» открывает карту на своём месте, когда придёт план, а на метке курорта — сразу.
    @State private var askedFocus = UserDefaults.standard.string(forKey: "focusPlace")

    private static let overviewName = "Обзор"
    private static let overviewDistance: Double = 9_500

    init(data idreData: PisteData, terrain idreTerrain: TerrainData?, focus: MapFocus? = nil, showsFreeCrowns: Binding<Bool>) {
        self.focus = focus
        _showsFreeCrowns = showsFreeCrowns
        let idre = ResortModel.idre(data: idreData, terrain: idreTerrain)
        idreModel = idre
        // Вид, зону и модель курорта можно задать при запуске: -look Спутник -preset Nord -model are.
        // Так делаются снимки экрана при сборке.
        let defaults = UserDefaults.standard
        let start = defaults.string(forKey: "model").flatMap { ResortModel.load($0) } ?? idre
        _model = State(initialValue: start)
        let loaded = start.data
        let loadedTerrain = start.terrain
        let askedLook = defaults.string(forKey: "look").flatMap { MapLook(rawValue: $0) }
        let fallback: MapLook = loadedTerrain == nil ? .satellite : .model
        _look = State(initialValue: askedLook ?? fallback)

        // Для снимков экрана: -selectTrail 28 открывает карточку трассы с этим номером.
        let askedTrail = defaults.integer(forKey: "selectTrail")
        if askedTrail > 0, let piste = loaded.labelled.first(where: { $0.number == askedTrail }) {
            _selectedID = State(initialValue: piste.id)
        }

        let askedZone = defaults.string(forKey: "preset").flatMap { name in loaded.zones.first { $0.name == name } }
        if let zone = askedZone {
            _activePreset = State(initialValue: zone.name)
            _modelCamera = State(initialValue: MapScreen.modelCamera(for: zone, in: loaded))
            _position = State(initialValue: .camera(MapScreen.mapCamera(for: zone)))
        } else if defaults.string(forKey: "preset") == MapScreen.areaName {
            _activePreset = State(initialValue: MapScreen.areaName)
            _modelCamera = State(initialValue: start.area)
            _position = State(initialValue: .camera(start.areaMapCamera))
        } else {
            _activePreset = State(initialValue: MapScreen.overviewName)
            _modelCamera = State(initialValue: start.overview)
            _position = State(initialValue: .camera(start.overviewMapCamera))
        }
    }

    private static func mapCamera(for zone: Zone) -> MapCamera {
        MapCamera(centerCoordinate: zone.coordinate, distance: 3_300, heading: zone.heading, pitch: 58)
    }

    /// Камера модели для зоны: смотрим от подножия к вершине, как и на карте Apple.
    private static func modelCamera(for zone: Zone, in data: PisteData) -> ModelCamera {
        let place = LocalFrame(origin: data.summitCoordinate).local(zone.center)
        return ModelCamera(id: 0, east: place.east, north: place.north, distance: 3_600, heading: zone.heading, pitch: 60)
    }

    /// «Весь район»: у Idre оба курорта и Städjan, у Åre — Åre by и Björnen. Камеры — в ResortModel.
    private static let areaName = "Весь район"

    private var showsModel: Bool { look == .model && terrain != nil }

    private func person(for friend: LivePosition) -> Person {
        session.people.first { $0.id == friend.id } ?? Person(id: friend.id, name: friend.name ?? "?", isAdmin: false, avatar: nil)
    }

    /// Друзья для 3D-модели: место, значок и фото, если оно уже скачано.
    private var friendMarks: [FriendMark] {
        session.friends.map { friend in
            let who = person(for: friend)
            let key = "\(who.id)-\(who.avatar ?? 0)"
            let photo = friendPhotos[key]
            return FriendMark(
                id: friend.id,
                coordinate: CLLocationCoordinate2D(latitude: friend.lat, longitude: friend.lon),
                icon: session.icon(for: who.id),
                photo: photo,
                photoKey: photo == nil ? "значок-\(session.icon(for: who.id).symbol)-\(session.icon(for: who.id).letter)" : key
            )
        }
    }

    private func loadFriendPhotos() async {
        for friend in session.friends {
            let who = person(for: friend)
            let key = "\(who.id)-\(who.avatar ?? 0)"
            if who.avatar != nil, friendPhotos[key] == nil, let image = await session.avatarImage(for: who) {
                friendPhotos[key] = image
            }
        }
    }

    /// Звёздочка жилья для карты Apple: одна или ни одной.
    private var homeMarks: [HomeMark] {
        shownHome.map { [HomeMark(coordinate: $0)] } ?? []
    }

    /// Звёздочка жилья, если рядом (150 м) не стоит свой домик из личного плана: два значка в одном месте не нужны.
    private var shownHome: CLLocationCoordinate2D? {
        guard let home = homeStore.home else { return nil }
        guard let cabin = session.plan?.stay?.coordinate else { return home }
        let meters = CLLocation(latitude: home.latitude, longitude: home.longitude)
            .distance(from: CLLocation(latitude: cabin.latitude, longitude: cabin.longitude))
        return meters < 150 ? nil : home
    }

    /// Свои места из личного плана (домик, сбор школы) — только на карте Idre.
    private var familyPlaces: [SceneryData.Place] {
        guard model.isIdre, let plan = session.plan else { return [] }
        return plan.places(frame: LocalFrame(origin: data.summitCoordinate))
    }

    private func coordinate(of place: SceneryData.Place) -> CLLocationCoordinate2D {
        LocalFrame(origin: data.summitCoordinate).coordinate(east: place.east, north: place.north)
    }

    /// Показать своё место: на карту Idre, камера от места к вершине, карточка места открыта.
    private func showFamilyPlace(named name: String) {
        if !model.isIdre || otherResort != nil {
            if idreModel.terrain != nil { look = .model }
            otherResort = nil
            otherConditions = nil
            model = idreModel
        }
        let frame = LocalFrame(origin: idreModel.data.summitCoordinate)
        guard let place = session.plan?.places(frame: frame).first(where: { $0.name == name }) else { return }
        let spot = frame.coordinate(east: place.east, north: place.north)
        let heading = (atan2(-place.east, -place.north) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        selectedID = nil
        selectedPlace = place
        activePreset = nil
        modelCamera = ModelCamera(id: modelCamera.id + 1, east: place.east, north: place.north, distance: 1_600, heading: heading, pitch: 56)
        withAnimation(.easeInOut(duration: 1.2)) {
            position = .camera(MapCamera(centerCoordinate: spot, distance: 1_400, heading: heading, pitch: 55))
        }
    }

    private func placeHome(_ place: CLLocationCoordinate2D) {
        homeStore.set(place)
        isPlacingHome = false
    }

    /// Камера на жильё: смотрим от него в сторону вершины.
    private func showHome() {
        guard let home = homeStore.home else { return }
        let place = LocalFrame(origin: data.summitCoordinate).local(home)
        let heading = (atan2(-place.east, -place.north) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        activePreset = nil
        modelCamera = ModelCamera(id: modelCamera.id + 1, east: place.east, north: place.north, distance: 2_600, heading: heading, pitch: 58)
        withAnimation(.easeInOut(duration: 1.2)) {
            position = .camera(MapCamera(centerCoordinate: home, distance: 2_200, heading: heading, pitch: 55))
        }
    }

    /// «1,4 км» до жилья по прямой, если известно, где телефон.
    private var homeDistance: String? {
        guard let home = homeStore.home, let here = tracker.here else { return nil }
        let meters = CLLocation(latitude: here.latitude, longitude: here.longitude)
            .distance(from: CLLocation(latitude: home.latitude, longitude: home.longitude))
        guard meters < 50_000 else { return nil }
        return meters < 1_000 ? "\(Format.meters(meters)) м" : "\(Format.km(meters)) км"
    }

    /// Линия своего трека для карты Apple: одна или ни одной.
    private var trackLines: [TrackLine] {
        tracker.path.count > 1 ? [TrackLine(id: tracker.pathVersion, coordinates: tracker.path)] : []
    }

    private var selected: Piste? {
        guard let selectedID else { return nil }
        return data.pistes.first { $0.id == selectedID }
    }

    /// Все участки выбранной трассы: у одной трассы бывает несколько отрезков.
    private var selectedSegments: [Piste] {
        guard let selected else { return [] }
        guard let number = selected.number else {
            // У трасс других курортов номер только на значке: участки одной трассы — с тем же номером или именем.
            guard let key = selected.display ?? selected.name else { return [selected] }
            return data.pistes.filter { ($0.display ?? $0.name) == key }
        }
        return data.pistes.filter { $0.number == number }
    }

    /// Значки появляются по мере приближения: у каждого своя высота камеры, с которой
    /// он не задевает соседние. Значок выбранной трассы виден всегда.
    private var visiblePisteBadges: [Piste] {
        data.labelled.filter { ($0.number != nil && $0.number == selected?.number) || $0.id == selected?.id || distance <= ($0.show ?? 8_000) }
    }

    private var visibleLiftBadges: [Lift] {
        data.codedLifts.filter { distance <= ($0.show ?? 4_500) }
    }

    var body: some View {
        Group {
            if showsModel, let terrain {
                TerrainView(
                    data: data,
                    terrain: terrain,
                    camera: modelCamera,
                    path: tracker.path,
                    pathVersion: tracker.pathVersion,
                    here: tracker.here,
                    // Жильё у кубка одно, в Idre: на модели другого курорта звёздочки нет.
                    home: model.isIdre ? shownHome : nil,
                    isPlacingHome: isPlacingHome && model.isIdre,
                    onPlaceHome: placeHome,
                    friends: friendMarks,
                    scenery: scenery,
                    selectedPlace: $selectedPlace,
                    selectedID: $selectedID,
                    familyPlaces: familyPlaces,
                    textureName: model.textureName,
                    slopes: slopes,
                    freeCrowns: freeCrowns ?? [],
                    headerBottom: headerBottom
                )
                    // Другой курорт — другая сцена: строим её заново. Значки личного плана добавляются в готовую сцену.
                    .id(model.id)
                    .ignoresSafeArea()
            } else {
                appleMap
            }
        }
        .background(Palette.base.ignoresSafeArea())
        .safeAreaInset(edge: .top, spacing: 0) {
            header
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Spacing.s) {
                if !isPlacingHome { meButton }
                bottomPanel
            }
        }
        .onChange(of: tracker.here?.latitude) { _, _ in
            if waitsForMe { showMe() }
        }
        .onChange(of: focus) { _, asked in
            if let asked { showPlace(asked.name) }
        }
        .onChange(of: session.plan, initial: true) { _, plan in
            // Снимок экрана: своё место открывается, как только известен план.
            if let name = askedFocus, plan != nil || mark(name) != nil {
                askedFocus = nil
                showPlace(name)
            }
        }
        .sheet(isPresented: $showsLegend) {
            MapLegendSheet(summary: mapSummary, source: showsModel ? "Карта: © участники OpenStreetMap. Высоты: Copernicus DEM." : "Трассы: © участники OpenStreetMap.")
                .preferredColorScheme(.dark)
                .presentationDetents([.medium, .large])
        }
        .onAppear {
            tracker.requestAccess()
            tracker.locateOnce()
        }
        .task(id: session.phase == .signedIn) {
            // Пока карта жива, раз в 15 секунд узнаём, где друзья.
            while !Task.isCancelled {
                await session.loadFriends()
                await loadFriendPhotos()
                // Своя точка на карте: без записи трека место узнаём раз в 15 секунд.
                tracker.locateOnce()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private var appleMap: some View {
        MapReader { proxy in
            appleMapContent
                // Нажатие ставит жильё только в режиме «поставить жильё», в остальное время жест не мешает карте.
                .gesture(isPlacingHome ? SpatialTapGesture().onEnded { tap in
                    if let place = proxy.convert(tap.location, from: .local) {
                        placeHome(place)
                    }
                } : nil)
        }
    }

    private var appleMapContent: some View {
        Map(position: $position) {
            ForEach(data.lifts) { lift in
                MapPolyline(coordinates: lift.coordinates)
                    .stroke(liftColor(lift), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 5]))
            }

            if let other = otherResort {
                ForEach(other.lifts) { lift in
                    MapPolyline(coordinates: lift.coordinates)
                        .stroke(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 5]))
                }
                ForEach(other.trails) { trail in
                    MapPolyline(coordinates: trail.coordinates)
                        .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                }
                ForEach(other.trails) { trail in
                    MapPolyline(coordinates: trail.coordinates)
                        .stroke(trail.color, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
                ForEach(other.trails.filter { $0.label != nil }) { trail in
                    Annotation("", coordinate: trail.mid) {
                        ShapedPisteBadge(text: trail.label ?? "", difficulty: trail.difficulty, color: trail.color, size: 24)
                    }
                }
            }

            ForEach(selectedSegments) { piste in
                MapPolyline(coordinates: piste.coordinates)
                    .stroke(Palette.accent.opacity(0.7), style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round))
            }

            ForEach(data.outlinedPistes.filter { slopes.state(of: $0) != .closed }) { piste in
                MapPolyline(coordinates: piste.coordinates)
                    .stroke(Color.white.opacity(0.9), style: piste.outline)
            }

            ForEach(data.pistes) { piste in
                MapPolyline(coordinates: piste.coordinates)
                    .stroke(piste.color.opacity(isClosed(piste) ? 0.35 : 1), style: piste.stroke)
            }

            ForEach(visibleLiftBadges) { lift in
                Annotation("", coordinate: lift.midCoordinate) {
                    LiftBadge(kind: LiftKind(osm: lift.kind))
                        .modifier(ClosedMark(isClosed: slopes.state(of: lift) == .closed))
                }
            }

            ForEach(visiblePisteBadges) { piste in
                Annotation("", coordinate: piste.midCoordinate) {
                    Button {
                        selectedID = piste.id
                    } label: {
                        PisteBadge(piste: piste, isSelected: piste.id == selected?.id || (piste.number != nil && piste.number == selected?.number), isClosed: isClosed(piste), hasFreeCrown: hasFreeCrown(piste))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            if let peaks = data.peaks, !peaks.isEmpty {
                ForEach(peaks) { peak in
                    Annotation(peak.title, coordinate: peak.coordinate) {
                        SummitMarker()
                    }
                }
            } else {
                Annotation(Resort.name, coordinate: data.summitCoordinate) {
                    SummitMarker()
                }
            }

            // Друзья.
            ForEach(session.friends) { friend in
                Annotation(friend.name ?? "", coordinate: CLLocationCoordinate2D(latitude: friend.lat, longitude: friend.lon)) {
                    AvatarView(person: person(for: friend), size: 30)
                        .environmentObject(session)
                }
            }

            // Свои места: домик и сбор лыжной школы.
            ForEach(familyPlaces, id: \.name) { place in
                Annotation(place.name ?? "", coordinate: coordinate(of: place)) {
                    Button {
                        selectedID = nil
                        selectedPlace = place
                    } label: {
                        FamilyPlaceBadge(kind: place.kind)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Жильё.
            ForEach(homeMarks) { mark in
                Annotation("", coordinate: mark.coordinate) {
                    HomeBadge()
                }
            }

            // Свой трек за день.
            ForEach(trackLines) { line in
                MapPolyline(coordinates: line.coordinates)
                    .stroke(Palette.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }

            UserAnnotation()
        }
        .mapStyle(look.style)
        .mapControls {
            MapCompass()
            MapPitchToggle()
            MapScaleView()
        }
        .onMapCameraChange { context in
            distance = context.camera.distance
        }
    }

    // MARK: - Шапка

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                // Предложение 11: название курорта — кнопка выбора курорта.
                ResortSwitcher(title: otherResort?.name ?? model.name) { showsPicker = true }
                if let mapConditions {
                    MapWeatherChip(conditions: mapConditions) { showsMapConditions = true }
                        .padding(.top, Spacing.xs)
                } else if hasNoStatus {
                    noStatusNote
                        .padding(.top, Spacing.xs)
                }
            }
            Spacer()
            lookMenu
        }
        // Курорты и условия на них нужны и без группы: хватает профиля.
        .task(id: session.hasProfile) {
            if otherResorts.isEmpty { otherResorts = await session.resorts() }
        }
        .task(id: "\(currentResortID)|\(session.hasProfile)") {
            // Погода выбранного курорта: сервер обновляет её не чаще раза в 10 минут.
            let id = currentResortID
            if mapConditions?.resort.id != id { show(conditions: nil) }
            mapResort = id
            conditionsFailed = false
            while !Task.isCancelled && session.hasProfile {
                let fresh = await session.conditions(resort: id)
                if Task.isCancelled { return }
                if let fresh { show(conditions: fresh) }
                conditionsFailed = fresh == nil
                // Без связи спрашиваем чаще: на подъёмнике сеть то есть, то нет.
                try? await Task.sleep(for: .seconds(fresh == nil ? 30 : 300))
            }
        }
        .sheet(isPresented: $showsMapConditions) {
            if let mapConditions {
                ConditionsDetails(conditions: mapConditions)
                    .preferredColorScheme(.dark)
                    .presentationDetents([.medium, .large])
            }
        }
        .sheet(isPresented: $showsPicker) {
            ResortPickerSheet(resorts: otherResorts, here: tracker.here) { choice in
                Task { await choose(choice) }
            }
            .environmentObject(session)
            .presentationDetents([.medium, .large])
            .preferredColorScheme(.dark)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { headerBottom = $0 }
        .background(
            LinearGradient(
                colors: [Palette.base.opacity(0.95), Palette.base.opacity(0.0)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .top)
        )
    }

    /// Курорт, открытый на карте, по id каталога сервера.
    private var currentResortID: String {
        otherResort?.id ?? (model.isIdre ? "idre-fjall" : model.id)
    }

    /// «41 трасса · Himmelfjäll 25»: для листа «Что на карте».
    private var mapSummary: String {
        if let other = otherResort {
            return "\(other.name): \(other.trails.count) \(Format.plural(other.trails.count, "трасса", "трассы", "трасс"))"
        }
        let neighbour = data.labelled.filter { $0.resort == "himmel" }.count
        let own = data.labelled.count - neighbour
        let title = "\(model.name): \(own) \(Format.plural(own, "трасса", "трассы", "трасс"))"
        return neighbour > 0 ? "\(title), Himmelfjäll: \(neighbour)" : title
    }

    /// Вид карты и «Что на карте». Круг 48 pt: попасть можно и в перчатке.
    private var lookMenu: some View {
        Menu {
            ForEach(MapLook.allCases) { item in
                Button {
                    look = item
                } label: {
                    if item == look {
                        Label(item.rawValue, systemImage: "checkmark")
                    } else {
                        Text(item.rawValue)
                    }
                }
            }
            Divider()
            Button {
                showsLegend = true
            } label: {
                Label("Что на карте", systemImage: "info.circle")
            }
        } label: {
            Image(systemName: "square.3.layers.3d")
                .font(Typo.headline)
                .foregroundStyle(Palette.accentText)
                .frame(width: 48, height: 48)
                .glassBackground(in: Circle())
                .overlay(Circle().stroke(Palette.glassStroke, lineWidth: 1))
                .contentShape(Circle())
        }
        .accessibilityLabel("Вид карты и обозначения")
    }

    // MARK: - Нижняя панель

    private var bottomPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isPlacingHome {
                placingBanner
                    .padding(.horizontal, Spacing.m)
            } else if let selected {
                pisteCard(selected)
                    .padding(.horizontal, Spacing.m)
            } else if let place = selectedPlace, showsModel || place.isFamily {
                placePanel(place)
                    .padding(.horizontal, Spacing.m)
            } else if isCrownMapOn {
                FreeCrownsBar(count: freeCrowns?.count) { showsFreeCrowns = false }
                    .padding(.horizontal, Spacing.m)
            }

            if let other = otherResort {
                // Предложение 11: у горки или курорта вместо чипов зон — сегодняшние часы и список трасс.
                HillInfoSheet(resort: other, conditions: otherConditions)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if model.isIdre { homeChip }
                        presetChip(MapScreen.overviewName, model: model.overview) {
                            model.overviewMapCamera
                        }
                        ForEach(data.zones) { zone in
                            presetChip(zone.name, model: MapScreen.modelCamera(for: zone, in: data)) {
                                MapScreen.mapCamera(for: zone)
                            }
                        }
                        // У Idre оба курорта и Städjan разом, у Åre — Åre by и Björnen.
                        presetChip(MapScreen.areaName, model: model.area) {
                            model.areaMapCamera
                        }
                    }
                    .padding(.horizontal, Spacing.m)
                }
            }
        }
        .padding(.vertical, Spacing.m)
        // Предложение 1: панель над картой — стекло, карта видна под ней.
        .glassBackground(in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous).stroke(Palette.glassStroke, lineWidth: 1))
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, Spacing.s)
        .onChange(of: showsFreeCrowns, initial: true) { _, isOn in
            if isOn { openCrownMap() }
        }
        // Ключ включает вход в кубок, как у карточки трассы.
        .task(id: "\(showsFreeCrowns)-\(session.phase == .signedIn)") {
            while showsFreeCrowns, !Task.isCancelled {
                await loadCrowns()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    // MARK: - Свободные короны

    /// Короны считаются только на трассах Idre: на другом курорте режим молчит.
    private var isCrownMapOn: Bool { showsFreeCrowns && model.isIdre && otherResort == nil }

    /// Номера свободных трасс в режиме «Свободные короны»; nil — режим выключен или короны ещё не пришли.
    private var freeCrowns: Set<Int>? {
        guard isCrownMapOn, !crowns.isEmpty else { return nil }
        return Set(crowns.values.filter { $0.holder == nil }.map(\.number))
    }

    private func hasFreeCrown(_ piste: Piste) -> Bool {
        guard isCrownMapOn, let number = piste.number, let row = crowns[number] else { return false }
        return row.holder == nil
    }

    private func loadCrowns() async {
        guard let reply = await session.crowns() else { return }
        crowns = Dictionary(reply.trails.map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Вся гора Idre на модели, без открытых карточек.
    private func openCrownMap() {
        if idreModel.terrain != nil { look = .model }
        otherResort = nil
        otherConditions = nil
        selectedID = nil
        selectedPlace = nil
        isPlacingHome = false
        model = idreModel
        apply(preset: MapScreen.overviewName, model: idreModel.overview, camera: idreModel.overviewMapCamera)
    }

    // MARK: - Жильё

    /// Кнопка со звёздочкой: ставит жильё, а если оно уже стоит, показывает его.
    @ViewBuilder
    private var homeChip: some View {
        if homeStore.home == nil {
            Button {
                isPlacingHome = true
                tracker.locateOnce()
            } label: {
                homeChipLabel("Жильё")
            }
            .buttonStyle(.plain)
        } else {
            Menu {
                Button {
                    showHome()
                } label: {
                    Label("Показать на карте", systemImage: "scope")
                }
                Button {
                    isPlacingHome = true
                    tracker.locateOnce()
                } label: {
                    Label("Переставить", systemImage: "mappin.and.ellipse")
                }
                Button(role: .destructive) {
                    homeStore.clear()
                } label: {
                    Label("Убрать", systemImage: "trash")
                }
            } label: {
                homeChipLabel(homeDistance ?? "Жильё")
            } primaryAction: {
                showHome()
            }
        }
    }

    private func homeChipLabel(_ title: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "star.fill")
                .font(.system(size: 11, weight: .bold))
            Text(title)
        }
        .font(Typo.subheadline)
        .foregroundStyle(Palette.accentText)
        .padding(.horizontal, Spacing.l)
        .frame(minHeight: 44)
        .background(Palette.accentSoft, in: Capsule())
    }

    /// Крестик карточки: 44 pt.
    private func closeButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(Typo.subheadline)
                .foregroundStyle(Palette.textPrimary)
                .frame(width: 44, height: 44)
                .background(Palette.raised, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Закрыть карточку")
    }

    private var placingBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                HomeBadge()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Нажмите на карту, где ваше жильё")
                        .font(Typo.subheadline)
                        .foregroundStyle(Palette.textPrimary)
                    Text("Точнее всего на виде «Спутник»: там видны дома.")
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if let here = tracker.here {
                    Button {
                        placeHome(here)
                    } label: {
                        Text("Я сейчас в нём")
                            .font(Typo.subheadline)
                            .foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, Spacing.l)
                            .frame(minHeight: 44)
                            .background(Palette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    isPlacingHome = false
                } label: {
                    Text("Отмена")
                        .font(Typo.subheadline)
                        .foregroundStyle(Palette.textPrimary)
                        .padding(.horizontal, Spacing.l)
                        .frame(minHeight: 44)
                        .background(Palette.raised, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private func placeCard(_ place: SceneryData.Place) -> some View {
        HStack(spacing: 12) {
            if place.isFamily {
                FamilyPlaceBadge(kind: place.kind, size: 40)
            } else {
                Image(systemName: place.symbol)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Palette.base)
                    .frame(width: 40, height: 40)
                    .background(Color.white, in: Circle())
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name ?? place.kindTitle)
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                Text(place.detail ?? place.kindTitle)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
            Spacer()
            closeButton { selectedPlace = nil }
        }
        .padding(12)
        .background(Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    /// У места с часами работы — открыто ли сейчас и меню, у остальных — обычная карточка.
    @ViewBuilder
    private func placePanel(_ place: SceneryData.Place) -> some View {
        if model.isIdre, !place.isFamily, let line = place.name.flatMap({ guide.book?.hours(label: $0, at: guide.now) }) {
            PlaceCard(place: place, line: line) { selectedPlace = nil }
        } else {
            placeCard(place)
        }
    }

    private func pisteCard(_ piste: Piste) -> some View {
        HStack(spacing: 12) {
            PisteBadge(piste: piste, isSelected: false, size: 40, showsName: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(piste.name ?? "Трасса без названия")
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                if let state = openState(piste) {
                    OpenStatusLabel(state: state)
                }
                Text(pisteDetails(piste))
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
                if let line = crownLine(piste) {
                    HStack(spacing: 5) {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text(line)
                            .font(Typo.caption1)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(Palette.accentText)
                }
            }
            Spacer()
            closeButton { selectedID = nil }
        }
        .padding(12)
        .background(Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        // Ключ включает вход в кубок: карточка могла открыться раньше, чем приложение узнало участника.
        .task(id: "\(piste.id)-\(session.phase == .signedIn)") {
            await loadCrowns()
        }
    }

    /// Король трассы и его время; у незачётных трасс и вне кубка строки нет.
    private func crownLine(_ piste: Piste) -> String? {
        guard let number = piste.number, let row = crowns[number] else { return nil }
        guard let holder = row.holder else { return "корона свободна" }
        var text = "\(holder.name ?? "?") · \(Format.lap(holder.seconds))"
        if holder.id != session.me?.id, !session.isKid {
            text += row.mine.map { " · моё \(Format.lap($0))" } ?? " · я здесь ещё не был"
        }
        return text
    }

    private func pisteDetails(_ piste: Piste) -> String {
        var parts: [String] = []
        if let zone = piste.zone { parts.append(zone) }
        parts.append(piste.difficultyName)
        let total = selectedSegments.filter { !$0.isAlternative }.reduce(0) { $0 + $1.length }
        if total > 0 { parts.append(piste.isApproximate ? "около \(total)\u{00A0}м" : "\(total)\u{00A0}м") }
        if piste.lit { parts.append("освещена") }
        if piste.isApproximate { parts.append("линия примерная") }
        // Точка не отрывается от слова перед ней: перенос строки — только после неё.
        return parts.joined(separator: "\u{00A0}· ")
    }

    /// Открытый лифт белый, закрытый едва виден, без данных как раньше.
    private func liftColor(_ lift: Lift) -> Color {
        switch slopes.state(of: lift) {
        case .open: return Color.white.opacity(0.95)
        case .closed: return Color.white.opacity(0.3)
        case .unknown: return Color.white.opacity(0.75)
        }
    }

    private func isClosed(_ piste: Piste) -> Bool { slopes.state(of: piste) == .closed }

    /// Статус линий открытого курорта. Когда закрыто всё (выходной, не сезон), карту не бледним:
    /// об этом говорит строка под названием, а трассы ещё хочется рассмотреть.
    private func show(conditions: ConditionsReply?) {
        mapConditions = conditions
        let status = conditions?.status
        // У курорта без своей модели трасс на карте нет: его статус не относится к линиям Idre.
        pisteStatus = SlopeStatus(data: data, status: otherResort == nil ? status : nil)
        slopes = status?.isShut == true ? .unknown : pisteStatus
    }

    /// Открыта ли выбранная трасса; nil — условия ещё не загружены.
    private func openState(_ piste: Piste) -> OpenState? {
        if mapConditions == nil { return hasNoStatus ? .unknown : nil }
        return pisteStatus.state(of: piste)
    }

    /// Условия спросили и не получили или спросить не у кого. Пока загружаются — молчим.
    private var hasNoStatus: Bool {
        mapConditions == nil && (conditionsFailed || session.phase == .signedOut || session.phase == .noServer)
    }

    /// Условий нет (нет связи или не вошёл): трассы нарисованы как обычно, но это не значит «открыты».
    private var noStatusNote: some View {
        Text("Нет данных, какие трассы открыты")
            .font(Typo.caption1)
            .foregroundStyle(Palette.textPrimary)
            .padding(.horizontal, Spacing.m)
            .frame(minHeight: 32)
            .glassBackground(in: Capsule())
            .overlay(Capsule().stroke(Palette.glassStroke, lineWidth: 1))
    }

    // MARK: - Где я

    /// Одна и та же кнопка на модели и на Apple Maps: камера возвращается ко мне.
    private var meButton: some View {
        HStack(spacing: Spacing.s) {
            if let meNote {
                Text(meNote)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.horizontal, Spacing.m)
                    .frame(minHeight: 44)
                    .glassBackground(in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    .transition(.opacity)
            }
            Button {
                showMe()
            } label: {
                Image(systemName: "location.fill")
                    .font(Typo.title3)
                    .foregroundStyle(Palette.accentText)
                    .frame(width: 56, height: 56)
                    .glassBackground(in: Circle())
                    .overlay(Circle().stroke(Palette.glassStroke, lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Показать, где я")
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, Spacing.l)
        .task(id: meNote) {
            guard meNote != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { withAnimation { meNote = nil } }
        }
    }

    private func showMe() {
        if tracker.isDenied {
            withAnimation { meNote = "Нет доступа к геопозиции" }
            return
        }
        guard let here = tracker.here else {
            // Место ещё неизвестно: спросим и покажем, как только придёт.
            waitsForMe = true
            tracker.requestAccess()
            tracker.locateOnce()
            withAnimation { meNote = "Ищу тебя…" }
            return
        }
        waitsForMe = false
        tracker.locateOnce()
        if showsModel, !isOnModel(here) {
            // Я на другом курорте, и у него есть своя модель: открываем её.
            guard let id = ResortModel.nearest(to: here), let next = id == "idre" ? idreModel : ResortModel.load(id), next.id != model.id else {
                withAnimation { meNote = "Ты далеко от \(model.name)" }
                return
            }
            otherResort = nil
            selectedID = nil
            selectedPlace = nil
            model = next
            guard isOnModel(here) else {
                apply(preset: MapScreen.overviewName, model: next.overview, camera: next.overviewMapCamera)
                return
            }
        }
        let place = LocalFrame(origin: data.summitCoordinate).local(here)
        let heading = (atan2(-place.east, -place.north) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        activePreset = nil
        meNote = nil
        // Вдали от курорта двигаем только Apple Maps: камера модели улетела бы в пустоту.
        if isOnModel(here) {
            modelCamera = ModelCamera(id: modelCamera.id + 1, east: place.east, north: place.north, distance: 1_900, heading: heading, pitch: 56)
        }
        withAnimation(.easeInOut(duration: 1)) {
            position = .camera(MapCamera(centerCoordinate: here, distance: 1_800, heading: heading, pitch: 50))
        }
    }

    private func isOnModel(_ spot: CLLocationCoordinate2D) -> Bool {
        let place = LocalFrame(origin: data.summitCoordinate).local(spot)
        return terrain?.contains(east: place.east, north: place.north) ?? false
    }

    // MARK: - Показать место

    /// Запрос с «Главной»: своё место, метка курорта, а без имени — где я.
    private func showPlace(_ name: String?) {
        guard let name else { return showMe() }
        let own = session.plan?.places(frame: LocalFrame(origin: idreModel.data.summitCoordinate)) ?? []
        if let found = mark(name), !own.contains(where: { $0.name == name }) {
            show(mark: found)
        } else {
            showFamilyPlace(named: name)
        }
    }

    /// Метка курорта на модели Idre: ресторан, прокат, ски-центр.
    private func mark(_ name: String) -> SceneryData.Place? {
        idreModel.scenery?.places.first { $0.name == name }
    }

    /// Метки курорта есть только на модели: открываем её, камера смотрит от места к вершине.
    private func show(mark: SceneryData.Place) {
        look = .model
        otherResort = nil
        otherConditions = nil
        model = idreModel
        isPlacingHome = false
        selectedID = nil
        selectedPlace = mark
        activePreset = nil
        let heading = (atan2(-mark.east, -mark.north) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        modelCamera = ModelCamera(id: modelCamera.id + 1, east: mark.east, north: mark.north, distance: 1_600, heading: heading, pitch: 56)
    }

    /// Выбор в листе курортов: Idre (обзор или Himmelfjäll) или другой курорт из каталога.
    private func choose(_ choice: ResortChoice) async {
        switch choice {
        case .idre(let zone):
            // Возвращаемся с другого курорта: снова своя 3D-модель.
            if otherResort != nil || !model.isIdre, idreModel.terrain != nil { look = .model }
            otherResort = nil
            otherConditions = nil
            selectedID = nil
            selectedPlace = nil
            model = idreModel
            if let zone, let found = data.zones.first(where: { $0.name == zone }) {
                apply(preset: found.name, model: MapScreen.modelCamera(for: found, in: data), camera: MapScreen.mapCamera(for: found))
            } else {
                apply(preset: MapScreen.overviewName, model: model.overview, camera: model.overviewMapCamera)
            }
        case .other(let summary):
            if let own = ResortModel.load(summary.id) {
                // У курорта есть своя 3D-модель (Åre): открываем её, как Idre.
                otherResort = nil
                selectedID = nil
                selectedPlace = nil
                model = own
                look = .model
                apply(preset: MapScreen.overviewName, model: own.overview, camera: own.overviewMapCamera)
            } else {
                model = idreModel
                await openResort(summary)
            }
            otherConditions = await session.conditions(resort: summary.id)
        }
    }

    private func apply(preset name: String, model: ModelCamera, camera: MapCamera) {
        activePreset = name
        var next = model
        next.id = modelCamera.id + 1
        modelCamera = next
        withAnimation(.easeInOut(duration: 1.2)) {
            position = .camera(camera)
        }
    }

    private func openResort(_ summary: ResortSummary) async {
        guard let detail = await session.resort(summary.id) else { return }
        otherResort = detail
        activePreset = detail.name
        // Своей 3D-модели у других курортов нет: показываем их на Apple Maps.
        if look == .model { look = .hybrid }
        withAnimation(.easeInOut(duration: 1.2)) {
            position = .camera(detail.camera)
        }
    }

    private func presetChip(_ name: String, model: ModelCamera, camera: @escaping () -> MapCamera) -> some View {
        let isActive = name == activePreset
        return Button {
            activePreset = name
            var next = model
            next.id = modelCamera.id + 1
            modelCamera = next
            withAnimation(.easeInOut(duration: 1.2)) {
                position = .camera(camera())
            }
        } label: {
            Text(name)
                .font(Typo.subheadline)
                .foregroundStyle(isActive ? Palette.onAccent : Palette.textPrimary)
                .padding(.horizontal, Spacing.l)
                .frame(minHeight: 44)
                .background(isActive ? Palette.accent : Palette.raised, in: Capsule())
        }
        .buttonStyle(.plain)
    }

}

/// Жильё как элемент списка для карты.
private struct HomeMark: Identifiable {
    let id = "home"
    let coordinate: CLLocationCoordinate2D
}

/// Звёздочка жилья.
private struct HomeBadge: View {
    var body: some View {
        Image(systemName: "star.fill")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Palette.onAccent)
            .frame(width: 28, height: 28)
            .background(Palette.accent, in: Circle())
            .overlay(Circle().stroke(Palette.base, lineWidth: 2))
    }
}

/// Линия трека как элемент списка для карты.
private struct TrackLine: Identifiable {
    let id: Int
    let coordinates: [CLLocationCoordinate2D]
}

/// Значок трассы: номер на цвете сложности, как на официальной карте.
private struct PisteBadge: View {
    let piste: Piste
    let isSelected: Bool
    var size: CGFloat = 26
    /// На карте трасса без номера подписана именем; в карточке имя и так рядом.
    var showsName = true
    var isClosed = false
    /// Режим «Свободные короны»: маленькая корона справа сверху.
    var hasFreeCrown = false

    private var closedInk: Color { piste.difficulty == "black" ? Color.white.opacity(0.6) : piste.color }

    var body: some View {
        if showsName, let name = piste.nameOnly {
            Text(name)
                .font(Typo.footnote)
                .foregroundStyle(Color.white)
                .shadow(color: isClosed ? Palette.raised : .clear, radius: 1)
                .padding(.horizontal, Spacing.s)
                .frame(minHeight: size)
                .background {
                    if isClosed { ClosedSlash().stroke(closedInk, style: StrokeStyle(lineWidth: 2, lineCap: .round)) }
                }
                .background(isClosed ? Palette.raised : piste.color, in: Capsule())
                .overlay(Capsule().stroke(isSelected ? Palette.accent : isClosed ? closedInk : Color.white.opacity(0.75), lineWidth: isSelected ? 3 : 1.5))
        } else {
            shaped
        }
    }

    private var shaped: some View {
        // Предложение 11: форма по сложности (круг, квадрат, шестиугольник, ромб).
        ShapedPisteBadge(text: piste.badgeText, difficulty: piste.difficulty, color: piste.color, size: size, isSelected: isSelected, isClosed: isClosed)
            .overlay(alignment: .topTrailing) {
                if hasFreeCrown {
                    CrownMark().offset(x: 6, y: -6)
                }
            }
    }
}

/// Значок подъёмника: рисунок по типу (гондола, кресельный, бугель, якорный, лента).
private struct LiftBadge: View {
    let kind: LiftKind
    var size: CGFloat = 22

    var body: some View {
        Image(uiImage: LiftIcon.badge(kind))
            .resizable()
            .frame(width: size, height: size)
    }
}

/// Метка вершины.
private struct SummitMarker: View {
    var body: some View {
        Image(systemName: "mountain.2.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(Palette.onAccent)
            .frame(width: 24, height: 24)
            .background(Palette.accent, in: Circle())
            .overlay(Circle().stroke(Palette.base, lineWidth: 2))
    }
}
