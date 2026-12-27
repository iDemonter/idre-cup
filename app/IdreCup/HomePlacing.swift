import CoreLocation
import MapKit
import SwiftUI
import UIKit

// Жильё на карте: режим «Где вы живёте?» и карточка жилья. Правила — docs/spec-additions-stay-2026-12.md.

/// Режим «Где вы живёте?»: карта смотрит отвесно вниз, посередине стоит метка, двигается карта, а не метка.
/// Нажимать по карте не нужно: на iOS 26 нажатие может не дойти до приложения, а с общего вида палец ошибается
/// на сотню метров. Экран лежит поверх карты курорта: её вид и камера не меняются, и «Отмена» просто его убирает.
struct HomePlacingScreen: View {
    private let model: ResortModel
    /// Место уйдёт группе: об этом сказано под заголовком.
    private let reachesGroup: Bool
    private let place: (CLLocationCoordinate2D) -> Void
    private let cancel: () -> Void
    private let start: CLLocationCoordinate2D?
    private let areas: [SceneryData.Area]

    @EnvironmentObject private var tracker: Tracker
    @State private var position: MapCameraPosition
    @State private var look: MapLook
    /// Высота камеры и точка под ней. От высоты зависит, какие значки и подписи видны.
    @State private var distance: Double
    @State private var center: CLLocationCoordinate2D?
    /// Точек экрана в метре.
    @State private var scale: Double
    /// Остриё метки на экране.
    @State private var tip: CGPoint?
    @State private var note: String?
    /// Нажали «Где я», а место ещё неизвестно: покажем, когда придёт.
    @State private var waitsForMe = false

    /// Высота камеры в метрах: дом (около 200 м в ширину экрана) и район. Весь посёлок — VillageView.
    private static let houseDistance: Double = 900
    private static let areaDistance: Double = 1_600
    /// Ниже этой высоты подписей районов нет: они закрывали бы крыши.
    private static let labelsAbove: Double = 2_500
    /// Размер значков трассы и подъёмника: подписи районов их обходят.
    private static let pisteBadge: CGFloat = 26
    private static let liftBadge: CGFloat = 22

    /// `start` — откуда начать; nil — со всего посёлка. `look` — вид, с которого пришли.
    init(
        model: ResortModel,
        start: CLLocationCoordinate2D?,
        look: MapLook,
        reachesGroup: Bool,
        place: @escaping (CLLocationCoordinate2D) -> Void,
        cancel: @escaping () -> Void
    ) {
        self.model = model
        self.start = start
        self.reachesGroup = reachesGroup
        self.place = place
        self.cancel = cancel
        let swedish = Locale(identifier: "sv_SE")
        areas = (model.scenery?.areas ?? []).sorted { $0.name.compare($1.name, locale: swedish) == .orderedAscending }

        let middle = LocalFrame(origin: model.data.summitCoordinate).coordinate(east: VillageView.east, north: VillageView.north)
        let far = start == nil ? VillageView.distance : Self.houseDistance
        _position = State(initialValue: .camera(Self.camera(over: start ?? middle, distance: far)))
        _distance = State(initialValue: far)
        _scale = State(initialValue: MapLabelLayout.scale(distance: far))
        // Крыши видны на «Спутнике» и «Гибриде»; с остальных видов переходим на «Спутник».
        _look = State(initialValue: look == .hybrid ? .hybrid : .satellite)
    }

    /// Отвесно вниз, север вверху.
    private static func camera(over spot: CLLocationCoordinate2D, distance: Double) -> MapCamera {
        MapCamera(centerCoordinate: spot, distance: distance, heading: 0, pitch: 0)
    }

    private func coordinate(of area: SceneryData.Area) -> CLLocationCoordinate2D {
        LocalFrame(origin: model.data.summitCoordinate).coordinate(east: area.east, north: area.north)
    }

    var body: some View {
        MapReader { proxy in
            map(proxy)
                .overlay { pin }
                .safeAreaInset(edge: .top, spacing: 0) { header }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: Spacing.s) {
                        MapMeButton(note: $note) { showMe() }
                        HomePlacingPanel(
                            areas: areas,
                            reachesGroup: reachesGroup,
                            show: { go(to: coordinate(of: $0), distance: Self.areaDistance) },
                            cancel: cancel,
                            place: {
                                if let spot = placeUnderPin(proxy) { place(spot) }
                            }
                        )
                    }
                }
                // Метка могла появиться позже карты: теперь масштаб есть чем измерить.
                .onChange(of: tip) { _, _ in scale = measuredScale(proxy) ?? scale }
                .task { await checkPin(proxy) }
        }
        .background(Palette.base.ignoresSafeArea())
        .onAppear { tracker.locateOnce() }
        .onChange(of: tracker.here?.latitude) { _, _ in
            if waitsForMe { showMe() }
        }
    }

    // MARK: - Карта

    private func map(_ proxy: MapProxy) -> some View {
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            // Трассы и подъёмники: по ним легче узнать свой дом.
            ForEach(model.data.lifts) { lift in
                MapPolyline(coordinates: lift.coordinates)
                    .stroke(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 5]))
            }
            ForEach(model.data.outlinedPistes) { piste in
                MapPolyline(coordinates: piste.coordinates)
                    .stroke(Color.white.opacity(0.9), style: piste.outline)
            }
            ForEach(model.data.pistes) { piste in
                MapPolyline(coordinates: piste.coordinates)
                    .stroke(piste.color, style: piste.stroke)
            }
            ForEach(visibleLiftBadges) { lift in
                Annotation("", coordinate: lift.midCoordinate) {
                    LiftBadge(kind: LiftKind(osm: lift.kind), size: Self.liftBadge)
                        .allowsHitTesting(false)
                }
            }
            ForEach(visiblePisteBadges) { piste in
                Annotation("", coordinate: piste.midCoordinate) {
                    PisteBadge(piste: piste, isSelected: false, size: Self.pisteBadge)
                        .allowsHitTesting(false)
                }
            }
            ForEach(visibleAreas) { area in
                Annotation("", coordinate: area.spot) {
                    AreaLabel(name: area.name)
                        .allowsHitTesting(false)
                }
            }
            UserAnnotation()
        }
        .mapStyle(look.flatStyle)
        .mapControls { MapScaleView() }
        .onMapCameraChange { context in
            distance = context.camera.distance
            center = context.camera.centerCoordinate
            scale = measuredScale(proxy) ?? MapLabelLayout.scale(distance: context.camera.distance)
            // Карту уже увели к дому рукой: опоздавшее место телефона её не сдвинет.
            waitsForMe = false
        }
    }

    /// Метка стоит посередине видимой части карты. Рядом с остриём — точка, по которой известно, где оно на экране.
    private var pin: some View {
        ZStack {
            HomePin()
                .offset(y: -HomePin.lift)
            Color.clear
                .frame(width: 1, height: 1)
                .onGeometryChange(for: CGPoint.self) { proxy in
                    let frame = proxy.frame(in: .global)
                    return CGPoint(x: frame.midX, y: frame.midY)
                } action: { tip = $0 }
        }
        .allowsHitTesting(false)
    }

    private var visiblePisteBadges: [Piste] {
        model.data.labelled.filter { distance <= ($0.show ?? 8_000) }
    }

    private var visibleLiftBadges: [Lift] {
        model.data.codedLifts.filter { distance <= ($0.show ?? 4_500) }
    }

    /// Подпись района и место, где она ничего не накрывает.
    private struct PlacedArea: Identifiable {
        let name: String
        let spot: CLLocationCoordinate2D

        var id: String { name }
    }

    /// Подписи районов: не на номерах трасс, не на значках подъёмников и не друг на друге (MapLabelLayout).
    private var visibleAreas: [PlacedArea] {
        guard distance > Self.labelsAbove else { return [] }
        let frame = LocalFrame(origin: model.data.summitCoordinate)
        func badge(_ coordinate: CLLocationCoordinate2D, side: CGFloat) -> MapBox {
            let at = frame.local(coordinate)
            return MapBox(east: at.east, north: at.north, width: side, height: side)
        }
        let badges: [MapBox] = visiblePisteBadges.map { badge($0.midCoordinate, side: Self.pisteBadge) }
            + visibleLiftBadges.map { badge($0.midCoordinate, side: Self.liftBadge) }
        let labels = areas.map { area in
            let size = AreaLabel.size(of: area.name)
            return MapBox(east: area.east, north: area.north, width: size.width, height: size.height)
        }
        let places = MapLabelLayout(scale: scale).places(for: labels, around: badges)
        return zip(areas, places).compactMap { area, place in
            place.map { PlacedArea(name: area.name, spot: frame.coordinate(east: $0.east, north: $0.north)) }
        }
    }

    /// Масштаб меряем по самой карте: при одной высоте камеры он зависит от высоты экрана.
    private func measuredScale(_ proxy: MapProxy) -> Double? {
        guard
            let tip,
            let here = proxy.convert(tip, from: .global),
            let above = proxy.convert(CGPoint(x: tip.x, y: tip.y - 100), from: .global)
        else { return nil }
        let meters = Self.meters(from: here, to: above)
        return meters > 0 ? 100 / meters : nil
    }

    private func go(to spot: CLLocationCoordinate2D, distance: Double) {
        withAnimation(.easeInOut(duration: 0.8)) {
            position = .camera(Self.camera(over: spot, distance: distance))
        }
    }

    /// Место под остриём метки.
    private func placeUnderPin(_ proxy: MapProxy) -> CLLocationCoordinate2D? {
        tip.flatMap { proxy.convert($0, from: .global) } ?? center
    }

    // MARK: - Шапка и «Где я»

    private var header: some View {
        HStack {
            Spacer()
            Menu {
                ForEach(MapLook.allCases.filter { $0 != .model }) { item in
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
            } label: {
                MapControlButton(symbol: "square.3.layers.3d", size: 48)
            }
            .accessibilityLabel("Вид карты")
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.top, Spacing.s)
        .padding(.bottom, Spacing.m)
        .mapHeaderShade()
    }

    private func showMe() {
        if tracker.isDenied {
            withAnimation { note = "Нет доступа к геопозиции" }
            return
        }
        guard let here = tracker.here else {
            waitsForMe = true
            tracker.requestAccess()
            tracker.locateOnce()
            withAnimation { note = "Ищу вас…" }
            return
        }
        waitsForMe = false
        tracker.locateOnce()
        let away = LocalFrame(origin: model.data.summitCoordinate).local(here)
        guard hypot(away.east, away.north) < 50_000 else {
            withAnimation { note = "Вы далеко от \(model.name)" }
            return
        }
        note = nil
        go(to: here, distance: Self.houseDistance)
    }

    // MARK: - Проверка метки

    /// Для сборки: -homePinCheck YES пишет в Documents/home-pin-check.txt, туда ли показывает метка. Карта начинает
    /// с заданного жилья, значит под остриём должно быть оно же. Промах — ошибка сборки.
    private func checkPin(_ proxy: MapProxy) async {
        guard UserDefaults.standard.bool(forKey: "homePinCheck"), let start else { return }
        var report = "failed: карта не ответила"
        for _ in 0..<15 {
            try? await Task.sleep(for: .seconds(1))
            guard let tip, let found = proxy.convert(tip, from: .global) else { continue }
            let miss = Self.meters(from: start, to: found)
            let middle = center.map { String(format: "%.1f", Self.meters(from: $0, to: found)) } ?? "?"
            report = "\(miss < 5 ? "ok" : "failed"): до жилья \(String(format: "%.1f", miss)) м, до середины карты \(middle) м, высота камеры \(Int(distance)) м, точек в метре \(String(format: "%.3f", scale))"
            if miss < 5 { break }
        }
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? report.write(to: folder.appendingPathComponent("home-pin-check.txt"), atomically: true, encoding: .utf8)
    }

    private static func meters(from one: CLLocationCoordinate2D, to other: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: one.latitude, longitude: one.longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}

/// Нижняя панель режима «Где вы живёте?». Figma HomePlacingPanel 337:13700.
struct HomePlacingPanel: View {
    let areas: [SceneryData.Area]
    let reachesGroup: Bool
    let show: (SceneryData.Area) -> Void
    let cancel: () -> Void
    let place: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Где вы живёте?")
                    .font(Typo.headline)
                Text(hint)
                    .font(Typo.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Palette.textPrimary)
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, 2)

            // Район написан в брони: по нему быстрее, чем искать свой дом по всему посёлку.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.s) {
                    ForEach(areas, id: \.name) { area in
                        MapChip(title: area.name) { show(area) }
                    }
                }
                .padding(.horizontal, Spacing.m)
            }

            HStack(spacing: Spacing.s) {
                IdreButton(title: "Отмена", kind: .secondary, action: cancel)
                IdreButton(title: "Поставить здесь", action: place)
            }
            .padding(.horizontal, Spacing.m)
        }
        .mapPanel()
    }

    private var hint: String {
        let move = "Двигайте карту, чтобы метка встала на ваш дом."
        return reachesGroup ? "\(move) Место увидит вся группа." : move
    }
}

/// Карточка жилья: чьё оно, далеко ли и что с ним можно сделать. Figma HomeCard 337:13788.
struct HomeCard: View {
    let title: String
    let detail: String
    let owner: HomeOwner
    /// В личном плане есть домик: «Как было» возвращает его вместо «Убрать».
    let hasStay: Bool
    let move: () -> Void
    let remove: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: Spacing.s) {
            HStack(spacing: Spacing.m) {
                FamilyPlaceBadge(kind: "cabin", size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Typo.headline)
                        .foregroundStyle(Palette.textPrimary)
                    Text(detail)
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CardCloseButton(action: close)
            }
            .padding(Spacing.m)
            .background(Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))

            HStack(spacing: Spacing.s) {
                IdreButton(title: owner == .group ? "Поставить своё" : "Переставить", kind: .secondary, action: move)
                if owner == .mine {
                    IdreButton(title: hasStay ? "Как было" : "Убрать", kind: .secondary, action: remove)
                }
            }
        }
    }
}

/// Подпись района посёлка на снимке со спутника. Figma AreaLabel 339:13968.
struct AreaLabel: View {
    let name: String

    var body: some View {
        Text(name)
            .overlineStyle()
            .foregroundStyle(Palette.textPrimary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.xs)
            .background(Palette.base.opacity(0.78), in: Capsule())
    }

    /// Размер подписи до того, как она нарисована: по нему карта ищет ей место. Шрифт — как у overlineStyle().
    static func size(of name: String) -> CGSize {
        let points = UIFont.preferredFont(forTextStyle: .caption2).pointSize
        let font = UIFont.token(size: points, weight: DesignStyle.isStrict ? .semibold : .bold)
        let text = NSAttributedString(string: name.uppercased(), attributes: [.font: font, .kern: 0.66]).size()
        return CGSize(width: text.width.rounded(.up) + Spacing.s * 2, height: text.height.rounded(.up) + Spacing.xs * 2)
    }
}
