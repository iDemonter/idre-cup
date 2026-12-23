import SwiftUI

/// История по трассе из «Моих сезонов»: сколько раз пройдена и как менялось время. Figma 156:6929.
struct TrailHistoryScreen: View {
    /// Идентификатор трассы в архиве: «idre:28».
    let trail: String
    /// Сезон, из которого пришли; nil — за всё время.
    var season: String?
    var back = "Мои сезоны"
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    @State private var reply: Loadable<TrailHistoryReply> = .loading
    /// Сложность трассы: с сервера, а у трасс Idre — из данных приложения.
    @State private var difficulty: String?
    @State private var showsAll = false

    /// Сколько проходов видно, пока список не раскрыт.
    private static let shortList = 5

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: back, onBack: { dismiss() }, onClose: onClose)

                switch reply {
                case .loading:
                    SkeletonList()
                case .failed(let failure):
                    ArchiveFailureView(failure: failure) {
                        Task { await load() }
                    }
                case .loaded(let history):
                    content(history)
                }
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            if reply.value == nil { await load() }
        }
    }

    private func load() async {
        reply = .loading
        do {
            let history = try await session.trailHistory(trail, season: season)
            difficulty = history.trail.difficulty ?? Archive.difficulty(of: history.trail.label, resort: history.trail.resort)
            reply = .loaded(history)
        } catch {
            reply = .failed(Archive.failure(error))
        }
    }

    // MARK: - Трасса

    @ViewBuilder
    private func content(_ history: TrailHistoryReply) -> some View {
        header(history.trail)

        if history.list.isEmpty {
            EmptyState(
                symbol: "flag.checkered",
                title: "Трасса ещё не пройдена",
                text: "Проход засчитывается, когда трасса пройдена целиком: от верхнего створа до нижнего."
            )
        } else {
            totals(history)

            if !KidMode.hidesSpeed {
                // График читается слева направо: от первого прохода к последнему.
                let byTime = Array(history.list.reversed())
                PisteTimeChart(
                    times: byTime.map(\.seconds),
                    from: byTime.first.map { Format.dateBrief($0.day.date) },
                    to: byTime.last.map { Format.dateBrief($0.day.date) }
                )
            }

            let shown = showsAll ? history.list : Array(history.list.prefix(Self.shortList))
            SectionTitle("ПРОХОДЫ")
            VStack(spacing: 6) {
                ForEach(shown) { pass in
                    NavigationLink(value: ProfileScreen.Route.day(pass.day.id)) {
                        SeasonDayRow(
                            title: "\(Format.dateLong(pass.day.date)) · \(Format.clock(pass.start, zone: nil))",
                            caption: caption(pass),
                            value: KidMode.hidesSpeed ? nil : Format.lap(pass.seconds)
                        )
                    }
                    .buttonStyle(.plain)
                }
                if shown.count < history.list.count {
                    ShowAllButton(title: "Показать все \(Archive.passesCount(history.list.count))") {
                        showsAll = true
                    }
                }
            }
        }
    }

    private func header(_ trail: TrailHistoryReply.Trail) -> some View {
        HStack(spacing: Spacing.m) {
            if let label = trail.label, !label.isEmpty {
                ShapedPisteBadge(text: label, difficulty: difficulty, color: Archive.color(difficulty: difficulty), size: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(overline(trail))
                    .overlineStyle()
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                Text(trail.name ?? Archive.trailTitle(label: trail.label, name: nil))
                    .font(Typo.title2)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// «Idre Fjäll · красная · 1 240 м»: чего нет, то пропущено.
    private func overline(_ trail: TrailHistoryReply.Trail) -> String {
        var parts: [String] = []
        if let place = trail.place { parts.append(place) }
        if let name = Archive.difficultyName(difficulty) { parts.append(name) }
        if let length = trail.length, length > 0 { parts.append("\(Format.meters(length)) м") }
        return parts.joined(separator: " · ")
    }

    private func totals(_ history: TrailHistoryReply) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            StatTile(symbol: "flag.checkered.2.crossed", value: Format.count(history.passes), caption: Format.plural(history.passes, "проход", "прохода", "проходов"))
            if !KidMode.hidesSpeed {
                StatTile(symbol: "clock.fill", value: history.best.map { Format.lap($0) } ?? "—", caption: "лучшее")
                StatTile(symbol: "arrow.down.right", value: history.average.map { Format.lap($0) } ?? "—", caption: "среднее")
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }

    /// «лучшее время · 13-й спуск за день».
    private func caption(_ pass: TrailHistoryReply.Pass) -> String {
        var parts: [String] = []
        if pass.best == true, !KidMode.hidesSpeed { parts.append("лучшее время") }
        if let run = pass.run { parts.append("\(Format.ordinal(run)) спуск за день") }
        // Без номера спуска строка не остаётся пустой: тогда в ней место.
        return parts.isEmpty ? pass.day.place : parts.joined(separator: " · ")
    }
}
