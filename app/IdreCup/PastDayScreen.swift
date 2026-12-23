import CoreLocation
import SwiftUI

/// Прошлый день из «Моих сезонов»: тот же вид, что день на «Главной», только для просмотра. Figma 156:6839.
/// Итог, спуски и подъёмы приходят с сервера (архив дней); записи, событий и очков кубка здесь нет.
/// Вьюхи те же, что у «Главной»: DayFacts, SegmentRow, ReplayButton и ReplayView.
struct PastDayScreen: View {
    let id: String
    var back = "Мои сезоны"
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    @State private var reply: Loadable<RideDayReply> = .loading
    /// Трасса или лифт каждого участка: ключ — `index` участка.
    @State private var names: [Int: SlopeName] = [:]
    /// Модель курорта для повтора. У дня вне каталога её нет.
    @State private var model: ResortModel?
    @State private var showsReplay = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: back, onBack: { dismiss() }, onClose: onClose)
                header

                switch reply {
                case .loading:
                    SkeletonList()
                case .failed(let failure):
                    ArchiveFailureView(failure: failure) {
                        Task { await load() }
                    }
                case .loaded(let day):
                    content(day)
                }
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            if reply.value == nil { await load() }
        }
        .fullScreenCover(isPresented: $showsReplay) {
            if let model, let terrain = model.terrain, let day = reply.value, let track = day.track {
                ReplayView(
                    data: model.data,
                    terrain: terrain,
                    day: ReplayReply(date: day.day.date, tracks: [ReplayReply.Track(id: "me", name: "Вы", points: track.points)]),
                    model: model,
                    zone: day.day.timeZone
                )
                .environmentObject(session)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let day = reply.value?.day {
                Text("\(Format.dateLong(day.date)) · \(day.place)")
                    .overlineStyle()
                    .foregroundStyle(Palette.textSecondary)
            }
            Text("Мой день")
                .font(Typo.title2)
                .foregroundStyle(Palette.textPrimary)
        }
    }

    // MARK: - Загрузка

    private func load() async {
        reply = .loading
        do {
            let day = try await session.rideDay(id)
            let found = Self.names(for: day)
            // Модель читается из бандла: только когда по ней есть что показать.
            let place = Self.canReplay(day.track) ? Archive.model(for: day.day.resort) : nil
            names = found
            model = place
            reply = .loaded(day)
            // Для снимков экрана: -dayReplay YES сразу открывает повтор.
            if place?.terrain != nil, UserDefaults.standard.bool(forKey: "dayReplay") {
                showsReplay = true
            }
        } catch {
            reply = .failed(Archive.failure(error))
        }
    }

    private static func canReplay(_ track: RideDayReply.Track?) -> Bool {
        (track?.points.filter { $0.count >= 3 }.count ?? 0) >= 2
    }

    /// Названия участков. Трассу и лифт называет сервер; где он их не знает (лифты Idre, спуск не от створа до створа),
    /// участок узнаётся на телефоне по линиям карты, как на «Главной».
    private static func names(for day: RideDayReply) -> [Int: SlopeName] {
        let points = (day.track?.points ?? []).filter { $0.count >= 3 }.map {
            TrackPoint(time: Date(timeIntervalSince1970: $0[0]), latitude: $0[1], longitude: $0[2], altitude: 0, speed: -1, accuracy: 0)
        }
        var found: [Int: SlopeName] = [:]
        for segment in day.segments {
            if let passed = segment.trails?.first {
                found[segment.index] = SlopeName(key: passed.title, title: passed.title, lap: passed.seconds)
            } else if let lift = Archive.liftTitle(segment.lift) {
                found[segment.index] = SlopeName(key: lift, title: lift, lap: nil)
            } else if day.day.resort != nil,
                      let from = points.firstIndex(where: { $0.time.timeIntervalSince1970 >= segment.start }),
                      let to = points.lastIndex(where: { $0.time.timeIntervalSince1970 <= segment.end }), to > from,
                      let seen = SlopeNames.shared.name(kind: segment.isRun ? .run : .lift, points: points[from...to], isFinished: true) {
                // Зачётного времени у такого спуска нет: сервер трассу целиком не засчитал.
                found[segment.index] = SlopeName(key: seen.title, title: seen.title, lap: nil)
            }
        }
        return found
    }

    // MARK: - День

    @ViewBuilder
    private func content(_ reply: RideDayReply) -> some View {
        let day = reply.day
        let segments = reply.segments.map(Self.segment)
        let stats = DayStats(
            topSpeed: day.topSpeed,
            vertical: day.vertical,
            runs: day.runs,
            runDistance: day.distance,
            totalDistance: day.totalDistance ?? day.distance,
            movingTime: day.movingTime ?? 0,
            pointCount: reply.track?.points.count ?? 0,
            segments: segments
        )

        HintBanner(text: "Прошлый день: только просмотр. Запись, события и очки кубка здесь не показываются.")

        DayFacts(
            stats: stats,
            lead: [DayFacts.Fact(title: "Итог дня", value: Archive.dayFigures(day))],
            name: { names[$0.id] }
        )

        if model?.terrain != nil {
            ReplayButton(title: "Повтор дня на модели", caption: "Ваш трек на модели курорта, час за минуту") {
                showsReplay = true
            }
        } else {
            Text(replayNote(day, hasTrack: Self.canReplay(reply.track)))
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        if !segments.isEmpty {
            SectionTitle("СПУСКИ И ПОДЪЁМЫ · \(segments.count)")
            VStack(alignment: .leading, spacing: 0) {
                // Как на «Главной»: последние сверху.
                ForEach(Array(segments.reversed())) { segment in
                    SegmentRow(segment: segment, name: names[segment.id]?.title, lap: names[segment.id]?.lap, zone: day.timeZone)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
    }

    private static func segment(_ segment: RideDayReply.Segment) -> TrackSegment {
        TrackSegment(
            id: segment.index,
            kind: segment.isRun ? .run : .lift,
            start: Date(timeIntervalSince1970: segment.start),
            end: Date(timeIntervalSince1970: segment.end),
            vertical: segment.vertical,
            distance: segment.distance,
            topSpeed: segment.topSpeed
        )
    }

    /// Почему повтора нет.
    private func replayNote(_ day: RideDay, hasTrack: Bool) -> String {
        if day.resort == nil {
            return "Это место не из каталога курортов: модели и названий трасс здесь нет. Цифры посчитаны по вашему треку."
        }
        if !hasTrack {
            return "Трек этого дня не сохранился: повтора на модели нет."
        }
        return "Модели этого курорта в приложении нет: повтор недоступен."
    }
}
