import SwiftUI

/// «Мои сезоны»: личная статистика профиля за сезон или за всё время. Figma 156:6615.
/// Итоги, личные рекорды, дни (открываются как «Мой день», только для просмотра) и история по трассам.
/// Данные — архив дней на сервере (Archive.swift); группа для него не нужна.
struct SeasonsScreen: View {
    var back = "Профиль"
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    @State private var seasons: Loadable<MySeasonsReply> = .loading
    /// Выбранный сезон: год начала или `all`. До ответа сервера не выбран.
    /// Для снимков экрана: `-seasonsPick all` сразу открывает «Всё время».
    @State private var picked: String? = UserDefaults.standard.string(forKey: "seasonsPick")
    @State private var report: Loadable<MySeasonReply> = .loading
    /// Для какого сезона загружен `report`: при возврате с экрана дня список не перезагружается.
    @State private var reportSeason: String?
    @State private var showsAllDays = false
    @State private var showsAllTrails = false

    private static let everything = "all"
    /// Сколько дней и трасс видно, пока список не раскрыт.
    private static let shortList = 4
    private static let shortTrails = 3

    private struct Option: Identifiable, Hashable {
        let id: String
        let name: String
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: back, onBack: { dismiss() }, onClose: onClose)

                Text("Мои сезоны")
                    .font(Typo.title2)
                    .foregroundStyle(Palette.textPrimary)

                switch seasons {
                case .loading:
                    SkeletonList()
                case .failed(let failure):
                    ArchiveFailureView(failure: failure) {
                        Task { await loadSeasons() }
                    }
                case .loaded(let list):
                    picker(list)
                    switch report {
                    case .loading:
                        SkeletonList(rows: 3)
                    case .failed(let failure):
                        ArchiveFailureView(failure: failure) {
                            Task { await loadReport() }
                        }
                    case .loaded(let season):
                        content(season)
                    }
                }
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            if seasons.value == nil { await loadSeasons() }
        }
        .task(id: picked) {
            if reportSeason != picked || report.value == nil { await loadReport() }
        }
    }

    // MARK: - Загрузка

    private func loadSeasons() async {
        seasons = .loading
        do {
            let list = try await session.mySeasons()
            seasons = .loaded(list)
            if picked == nil { picked = list.current }
        } catch {
            seasons = .failed(Archive.failure(error))
        }
    }

    private func loadReport() async {
        guard let picked else { return }
        report = .loading
        reportSeason = nil
        showsAllDays = false
        showsAllTrails = false
        do {
            let season = try await session.mySeason(picked)
            // Пока шёл запрос, могли выбрать другой сезон: чужой ответ не показываем.
            guard picked == self.picked, !Task.isCancelled else { return }
            report = .loaded(season)
            reportSeason = picked
        } catch {
            guard picked == self.picked, !Task.isCancelled else { return }
            report = .failed(Archive.failure(error))
        }
    }

    // MARK: - Выбор сезона

    /// До трёх вариантов — сегменты, как в макете; больше в строку не входит, тогда меню.
    @ViewBuilder
    private func picker(_ list: MySeasonsReply) -> some View {
        let options = list.seasons.map { Option(id: $0.id, name: $0.name) } + [Option(id: Self.everything, name: "Всё время")]
        let selection = Binding(get: { picked ?? list.current }, set: { picked = $0 })
        if options.count <= 3 {
            Picker("Сезон", selection: selection) {
                ForEach(options) { option in
                    Text(option.name).tag(option.id)
                }
            }
            .pickerStyle(.segmented)
        } else {
            Picker("Сезон", selection: selection) {
                ForEach(options) { option in
                    Text(option.name).tag(option.id)
                }
            }
            .pickerStyle(.menu)
            .tint(Palette.accentText)
            .frame(minHeight: 44)
        }
    }

    private var isEverything: Bool { picked == Self.everything }

    // MARK: - Сезон

    @ViewBuilder
    private func content(_ season: MySeasonReply) -> some View {
        if season.days.isEmpty {
            EmptyState(
                symbol: "figure.skiing.downhill",
                title: isEverything ? "Ещё не катались" : "В этом сезоне ещё не катались",
                text: "Включите запись на «Главной» перед первым спуском: день, спуски и пройденные трассы появятся здесь сами."
            )
        } else {
            SectionTitle(isEverything ? "ИТОГИ ЗА ВСЁ ВРЕМЯ" : "ИТОГИ СЕЗОНА \(season.season.name)")
            tiles(season)
            records(season)
            days(season.days)
            trails(season.trails)
        }
    }

    private func tiles(_ season: MySeasonReply) -> some View {
        let totals = season.totals
        // Столбики идут от старых дней к новым: последний — самый свежий.
        let byDay = Array(season.days.reversed())
        let columns = [GridItem(.flexible(), spacing: Spacing.l), GridItem(.flexible(), spacing: Spacing.l)]
        return LazyVGrid(columns: columns, spacing: Spacing.m) {
            StatChartTile(title: "Дни на склоне", value: Format.count(totals.days), chart: .dots(totals.days))
            StatChartTile(title: "Перепад", value: "\(Format.meters(totals.vertical)) м", chart: .bars(byDay.map(\.vertical)))
            StatChartTile(title: "Спуски", value: Format.count(totals.runs), chart: .bars(byDay.map { Double($0.runs) }))
            StatChartTile(title: "Путь на спусках", value: "\(distance(totals.distance)) км", chart: moving(totals.movingTime))
            StatChartTile(title: "Курорты", value: Format.count(totals.resorts.count), chart: .note(totals.resorts.map(\.name).joined(separator: ", ")))
            if !KidMode.hidesSpeed {
                StatChartTile(title: "Макс. скорость", value: "\(Format.kmh(totals.topSpeed)) км/ч", chart: fastest(totals.topSpeedDay))
            }
        }
    }

    private func moving(_ time: Double?) -> StatChartTile.Chart {
        guard let time, time > 0 else { return StatChartTile.Chart.none }
        return StatChartTile.Chart.note("в движении \(Format.span(time))")
    }

    private func fastest(_ day: RideDayRef?) -> StatChartTile.Chart {
        guard let day else { return StatChartTile.Chart.none }
        return StatChartTile.Chart.note("\(date(day.date)) · \(day.place)")
    }

    /// Путь за сезон: «58 км»; меньше десяти километров — с десятыми.
    private func distance(_ meters: Double) -> String {
        meters >= 10_000 ? Format.count(Int((meters / 1_000).rounded())) : Format.km(meters)
    }

    /// Дата дня в списках: в сезоне год понятен и так, за всё время он нужен.
    private func date(_ iso: String) -> String {
        isEverything ? Format.dateShort(iso) : Format.date(iso)
    }

    // MARK: - Рекорды

    @ViewBuilder
    private func records(_ season: MySeasonReply) -> some View {
        // Лучшее время на трассе ребёнку не показываем.
        let trailTime = KidMode.hidesSpeed ? nil : season.records?.trailTime
        if let records = season.records, records.vertical != nil || records.runs != nil || trailTime != nil {
            SectionTitle("ЛИЧНЫЕ РЕКОРДЫ")
            VStack(spacing: Spacing.s) {
                if let best = records.vertical {
                    NavigationLink(value: ProfileScreen.Route.day(best.day.id)) {
                        RecordRow(
                            symbol: "mountain.2.fill",
                            title: "Перепад за день",
                            value: "\(Format.meters(best.value)) м",
                            place: best.day.place,
                            date: Format.dateShort(best.day.date)
                        )
                    }
                    .buttonStyle(.plain)
                }
                if let best = records.runs {
                    NavigationLink(value: ProfileScreen.Route.day(best.day.id)) {
                        RecordRow(
                            symbol: "figure.skiing.downhill",
                            title: "Спусков за день",
                            value: Format.count(Int(best.value.rounded())),
                            place: best.day.place,
                            date: Format.dateShort(best.day.date)
                        )
                    }
                    .buttonStyle(.plain)
                }
                if let best = trailTime {
                    NavigationLink(value: ProfileScreen.Route.trail(best.trail.id, seasonFilter)) {
                        RecordRow(
                            symbol: "clock.fill",
                            title: "Лучшее время",
                            value: Format.lap(best.seconds),
                            place: best.trail.title,
                            date: Format.dateShort(best.day.date)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Сезон для истории по трассе: за всё время фильтра нет.
    private var seasonFilter: String? {
        isEverything ? nil : picked
    }

    // MARK: - Дни

    @ViewBuilder
    private func days(_ all: [RideDay]) -> some View {
        let shown = showsAllDays ? all : Array(all.prefix(Self.shortList))
        SectionTitle("ДНИ · \(all.count)")
        VStack(spacing: 6) {
            ForEach(shown) { day in
                NavigationLink(value: ProfileScreen.Route.day(day.id)) {
                    SeasonDayRow(title: "\(date(day.date)) · \(day.place)", caption: Archive.dayFigures(day), chevron: true)
                }
                .buttonStyle(.plain)
            }
            if shown.count < all.count {
                ShowAllButton(title: "Показать все \(Archive.daysCount(all.count))") {
                    showsAllDays = true
                }
            }
        }
    }

    // MARK: - Трассы

    @ViewBuilder
    private func trails(_ all: [MySeasonReply.Trail]) -> some View {
        if !all.isEmpty {
            let shown = showsAllTrails ? all : Array(all.prefix(Self.shortTrails))
            SectionTitle("ПО ТРАССАМ")
            VStack(spacing: 6) {
                ForEach(shown) { trail in
                    NavigationLink(value: ProfileScreen.Route.trail(trail.id, seasonFilter)) {
                        SeasonDayRow(
                            title: trail.title,
                            caption: [trail.place, Archive.passesCount(trail.passes)].compactMap { $0 }.joined(separator: " · "),
                            value: KidMode.hidesSpeed ? nil : trail.best.map { Format.lap($0) }
                        )
                    }
                    .buttonStyle(.plain)
                }
                if shown.count < all.count {
                    ShowAllButton(title: "Показать все трассы: \(all.count)") {
                        showsAllTrails = true
                    }
                }
            }
        }
    }
}
