import SwiftUI

/// Прошедший кубок: сохранённая итоговая таблица, майки и короны. Только просмотр; админ может удалить. Figma 157:7227.
/// Итог сервер сохраняет один раз, на следующий день после последнего дня кубка, и больше не пересчитывает.
struct PastCupScreen: View {
    let id: String
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var state: Loadable<PastCupReply> = .loading
    @State private var removal: Removal?
    @State private var isRemoved = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: "Группа", onBack: { dismiss() }, onClose: onClose)
                switch state {
                case .loading:
                    // Название и даты известны из списка кубков: показываем их, пока грузится итог.
                    if let cup = session.group?.findCup(id) {
                        header(cup)
                    }
                    SkeletonList(rows: 4)
                case .failed(let failure):
                    if let cup = session.group?.findCup(id) {
                        header(cup)
                    }
                    GroupFailureView(failure: failure) {
                        Task { await load() }
                    }
                case .loaded(let reply):
                    header(reply.cup)
                    if let results = reply.results {
                        content(reply.cup, results)
                    } else {
                        EmptyState(
                            symbol: "hourglass",
                            title: "Итог ещё не сохранён",
                            text: "Сервер сохраняет итог на следующий день после последнего дня кубка, в полдень: к этому времени доходят треки последнего вечера."
                        )
                    }
                    if let group = session.group, group.isAdmin {
                        RemovalLink(title: "Удалить кубок") { removal = .cup(reply.cup, in: group) }
                            .disabled(session.isBusy)
                    }
                }
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { await load() }
        // Экран открыт раньше, чем пришли профиль и группа (запуск сразу на нём): загрузка повторится, когда они появятся.
        .task(id: [session.group?.id ?? "", session.hasProfile ? "profile" : ""]) { await load() }
        .sheet(item: $removal, onDismiss: { if isRemoved { dismiss() } }) { removal in
            RemovalScreen(removal: removal) { isRemoved = true }
                .environmentObject(session)
                .preferredColorScheme(.dark)
        }
    }

    private func load() async {
        do {
            state = .loaded(try await session.pastCup(id))
        } catch {
            state = .failed(Archive.failure(error))
        }
    }

    // MARK: - Шапка

    /// «2–8 МАРТА 2026 · ÅRE · 5 УЧАСТНИКОВ» и название кубка.
    private func header(_ cup: GroupCup) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(overline(cup).uppercased())
                .overlineStyle()
                .foregroundStyle(Palette.textSecondary)
            Text(cup.name)
                .font(Typo.title2)
                .foregroundStyle(Palette.textPrimary)
        }
    }

    private func overline(_ cup: GroupCup) -> String {
        var parts = [GroupFormat.range(cup.startsOn, cup.endsOn), cup.resort?.name].compactMap { $0 }
        if !cup.members.isEmpty { parts.append(GroupFormat.people(cup.members.count)) }
        return parts.joined(separator: " · ")
    }

    // MARK: - Итог

    @ViewBuilder
    private func content(_ cup: GroupCup, _ results: PastCupReply.Results) -> some View {
        let saved = (results.savedAt ?? cup.savedAt).map { " Итог сохранён \(GroupFormat.date(seconds: $0)) и больше не пересчитывается." }
        HintBanner(text: "Кубок завершён.\(saved ?? " Итог больше не пересчитывается.")")

        let rows = results.rows
        let showsTop = rows.count >= 3 && rows[0].points > 0
        if showsTop {
            TopThree(
                rows: rows.prefix(3).map { StandingRow(id: $0.id, name: $0.name, points: $0.points, days: $0.days ?? [], place: $0.place, joker: $0.joker) },
                myID: session.me?.id
            )
        }
        VStack(spacing: Spacing.s) {
            ForEach(showsTop ? Array(rows.dropFirst(3)) : rows) { row in
                LeaderboardRow(
                    place: row.place,
                    person: session.person(row.id, row.name),
                    detail: Text(GroupFormat.figures(days: row.ridden, vertical: row.vertical, runs: row.runs)),
                    points: String(row.points),
                    isMe: session.isMe(row.id)
                )
            }
        }
        if let prize = prizeLine(cup) {
            Text(prize)
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }

        let awards = tiles(results.awards)
        if !awards.isEmpty {
            SectionTitle("МАЙКИ")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Spacing.s), GridItem(.flexible())], spacing: Spacing.s) {
                ForEach(awards, id: \.title) { award in
                    AwardTile(title: award.title, name: award.name, value: award.value)
                }
            }
        }

        if let crowns = results.crowns, !crowns.isEmpty {
            SectionTitle("КОРОНЫ КУБКА")
            VStack(spacing: 6) {
                ForEach(crowns) { crown in
                    let isMine = session.isMe(crown.holder?.id)
                    SeasonCrownRow(
                        title: [crown.label, crown.name].compactMap { $0 }.joined(separator: " "),
                        caption: crownCaption(crown, isMine: isMine),
                        isMine: isMine
                    )
                }
            }
        }
    }

    /// «Приз: ужин за счёт остальных. Победитель — Макс.» Имя стоит в именительном падеже: склонять его приложение не умеет.
    private func prizeLine(_ cup: GroupCup) -> String? {
        let winner = cup.winner.map { "Победитель — \($0.name)." }
        guard let prize = cup.prize?.trimmingCharacters(in: .whitespaces), !prize.isEmpty else { return winner }
        let text = "Приз: \(prize.prefix(1).lowercased())\(prize.dropFirst())" + (prize.hasSuffix(".") ? "" : ".")
        return [text, winner].compactMap { $0 }.joined(separator: " ")
    }

    private struct Tile {
        let title: String
        let name: String
        let value: String
    }

    /// Лучшие в зачётах: скорость, высота, спуски, короны. Награду получает только единоличный лидер.
    private func tiles(_ awards: PastCupReply.Awards?) -> [Tile] {
        guard let awards else { return [] }
        var tiles: [Tile] = []
        if let award = awards.topSpeed, let name = award.name, let value = award.value {
            tiles.append(Tile(title: "БЫСТРЕЕ ВСЕХ", name: name, value: "\(Format.kmh(value)) км/ч"))
        }
        if let award = awards.vertical, let name = award.name, let value = award.value {
            tiles.append(Tile(title: "БОЛЬШЕ ВЫСОТЫ", name: name, value: "\(Format.meters(value)) м"))
        }
        if let award = awards.runs, let name = award.name, let value = award.value {
            tiles.append(Tile(title: "БОЛЬШЕ СПУСКОВ", name: name, value: GroupFormat.runs(Int(value.rounded()))))
        }
        if let award = awards.crowns, let name = award.name, let value = award.value {
            tiles.append(Tile(title: "БОЛЬШЕ КОРОН", name: name, value: GroupFormat.crowns(Int(value.rounded()))))
        }
        return tiles
    }

    /// «Åre · Макс 1:14,2 · моё 1:21,0».
    private func crownCaption(_ crown: PastCupReply.Crown, isMine: Bool) -> String {
        var parts: [String] = []
        if let resort = crown.resort { parts.append(resort) }
        if let holder = crown.holder {
            parts.append("\(holder.name ?? "?") \(Format.lap(holder.seconds))")
        }
        if let mine = crown.mine, !isMine {
            parts.append("моё \(Format.lap(mine))")
        }
        return parts.joined(separator: " · ")
    }
}
