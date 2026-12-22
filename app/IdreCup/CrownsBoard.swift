import SwiftUI

extension CrownsReply {
    /// Свободные: трассу ещё никто не проехал.
    var free: [CrownRow] { trails.filter { $0.holder == nil } }

    /// Взятые, по номеру трассы.
    var taken: [CrownRow] { trails.filter { $0.holder != nil }.sorted { $0.number < $1.number } }

    /// Короны соперников, начиная с тех, что мне ближе всего отобрать: сначала трассы с моим временем
    /// по разнице с королём, потом те, где я ещё не был, по номеру.
    func targets(isMine: (CrownRow) -> Bool) -> [CrownRow] {
        let rivals = taken.filter { !isMine($0) }
        let tried = rivals.filter { $0.gap != nil }.sorted { ($0.gap ?? 0, $0.number) < ($1.gap ?? 0, $1.number) }
        return tried + rivals.filter { $0.gap == nil }
    }
}

extension CrownRow {
    /// Сколько секунд не хватает до времени короля; nil, если короля нет или я здесь ещё не был.
    var gap: Double? {
        guard let holder, let mine else { return nil }
        return max(mine - holder.seconds, 0)
    }
}

/// «Рейтинг» → «Короны»: что моё, что можно отобрать, где взять ещё. Свободные трассы не перечисляются:
/// строка ведёт на карту, где их видно. Макеты: Figma, раздел «17 · Короны».
struct CrownsBoard: View {
    let reply: CrownsReply
    /// Я в составе кубка. Нет — просто список корон с владельцами.
    let isPlaying: Bool
    let showFreeCrowns: () -> Void

    @EnvironmentObject private var session: Session
    @State private var showsAllTargets = false

    /// Сколько строк «Можно отобрать» видно сразу. Одну лишнюю строку под кнопку не прячем.
    private static let shownTargets = 3

    var body: some View {
        let taken = reply.taken
        if taken.isEmpty {
            EmptyState(
                symbol: CupSymbol.crown,
                title: "Корон пока ни у кого нет",
                text: "Первый, кто проедет трассу сверху донизу, забирает её корону. Проедет кто-то быстрее — корона уйдёт к нему. Каждая даёт +2 очка в конце дня.",
                button: "Свободные трассы на карте",
                action: showFreeCrowns
            )
        } else {
            Text("За лучшее время на трассе: +2 очка в конце дня")
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
            if isPlaying {
                mine(taken.filter(isMine))
                targets(reply.targets(isMine: isMine))
            } else {
                rows("КОРОНЫ КУБКА · \(taken.count)", taken) { .held($0) }
            }
            freeLine(reply.free.count)
        }
    }

    private func isMine(_ row: CrownRow) -> Bool { session.isMe(row.holder?.id) }

    @ViewBuilder
    private func mine(_ own: [CrownRow]) -> some View {
        if own.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.s) {
                SectionTitle("МОИ КОРОНЫ")
                Text("Пока ни одной")
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
            }
        } else {
            rows("МОИ КОРОНЫ · \(own.count)", own) { .mine($0) }
        }
    }

    @ViewBuilder
    private func targets(_ all: [CrownRow]) -> some View {
        if !all.isEmpty {
            let fold = !showsAllTargets && all.count > Self.shownTargets + 1
            VStack(spacing: Spacing.s) {
                rows("МОЖНО ОТОБРАТЬ · \(all.count)", fold ? Array(all.prefix(Self.shownTargets)) : all) {
                    $0.gap == nil ? .untried($0) : .target($0)
                }
                if fold {
                    ShowAllButton(title: "Показать все \(all.count)") {
                        withAnimation(.snappy) { showsAllTargets = true }
                    }
                }
            }
        }
    }

    private func rows(_ title: String, _ list: [CrownRow], kind: @escaping (CrownRow) -> CrownRowView.Kind) -> some View {
        VStack(spacing: Spacing.s) {
            SectionTitle(title)
            ForEach(list) { row in
                CrownRowView(kind: kind(row))
            }
        }
        .animation(.spring, value: list.map(\.id))
    }

    @ViewBuilder
    private func freeLine(_ count: Int) -> some View {
        if count > 0 {
            Button(action: showFreeCrowns) {
                NavRow(
                    symbol: CupSymbol.crown,
                    title: "\(Format.plural(count, "Свободна", "Свободно", "Свободно")) \(count) \(Format.plural(count, "корона", "короны", "корон"))",
                    caption: "Посмотреть трассы на карте"
                )
            }
            .buttonStyle(.plain)
        }
    }
}

/// Корона одной трассы. Figma CrownRowView 254:1023.
struct CrownRowView: View {
    enum Kind {
        /// Моя: справа корона и моё время.
        case mine(CrownRow)
        /// Соперника, моё время есть: справа — сколько не хватает.
        case target(CrownRow)
        /// Соперника, я здесь ещё не был: справа король и его время.
        case untried(CrownRow)
        /// Кто держит корону: для того, кто не в составе кубка.
        case held(CrownRow)

        var row: CrownRow {
            switch self {
            case .mine(let row), .target(let row), .untried(let row), .held(let row): return row
            }
        }
    }

    let kind: Kind

    /// Сложность по номеру трассы: файл трасс читается один раз.
    private static let difficulties = Dictionary(
        PisteData.load().labelled.compactMap { piste in piste.number.map { ($0, piste.difficulty) } },
        uniquingKeysWith: { first, _ in first }
    )

    private var row: CrownRow { kind.row }
    private var kingName: String { row.holder?.name ?? "?" }
    private var kingTime: String { row.holder.map { Format.lap($0.seconds) } ?? "" }

    var body: some View {
        let difficulty = Self.difficulties[row.number]
        HStack(spacing: Spacing.m) {
            ShapedPisteBadge(text: Format.trail(row.number), difficulty: difficulty, color: Archive.color(difficulty: difficulty), size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                if let caption {
                    Text(caption)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            result
        }
        .padding(.horizontal, 14)
        .padding(.vertical, Spacing.m)
        .frame(minHeight: 60)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var caption: String? {
        switch kind {
        case .mine, .held: return nil
        case .target(let row): return "\(kingName) \(kingTime) · моё \(row.mine.map(Format.lap) ?? "")"
        case .untried: return "я здесь ещё не был"
        }
    }

    @ViewBuilder
    private var result: some View {
        switch kind {
        case .mine:
            HStack(spacing: 6) {
                crown(size: 14)
                    .foregroundStyle(Palette.accentText)
                    .accessibilityLabel("Моя корона")
                time(kingTime)
            }
        case .target(let row):
            VStack(alignment: .trailing, spacing: 2) {
                Text("не хватает")
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                time(Format.gap(row.gap ?? 0))
            }
        case .untried, .held:
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: Spacing.xs) {
                    crown(size: 10)
                        .accessibilityHidden(true)
                    Text(kingName)
                        .font(Typo.caption1)
                        .lineLimit(1)
                }
                .foregroundStyle(Palette.textSecondary)
                time(kingTime)
            }
        }
    }

    /// Предложение 5: корона подпрыгивает, когда её отобрали.
    private func crown(size: CGFloat) -> some View {
        Image(systemName: CupSymbol.crown)
            .font(.system(size: size, weight: .semibold))
            .symbolEffect(.bounce, value: row.holder?.id)
    }

    private func time(_ text: String) -> some View {
        Text(text)
            .font(Typo.headline)
            .foregroundStyle(Palette.textPrimary)
            .monospacedDigit()
            .lineLimit(1)
    }
}

/// Маленькая корона на значке свободной трассы: только в режиме «Свободные короны» на карте. Figma CrownMark 254:1026.
struct CrownMark: View {
    var size: CGFloat = 15

    var body: some View {
        Image(systemName: CupSymbol.crown)
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(Palette.onAccent)
            .frame(width: size, height: size)
            .background(Palette.accent, in: Circle())
            .overlay(Circle().stroke(Palette.base, lineWidth: 1.5))
            .accessibilityLabel("Корона свободна")
    }
}

/// Строка режима «Свободные короны» в нижней панели карты: сколько их и крестик. Figma FreeCrownsBar 254:1035.
struct FreeCrownsBar: View {
    /// nil — короны ещё не загружены.
    let count: Int?
    let onClose: () -> Void

    private var caption: String {
        guard let count else { return "Ждём ответа сервера" }
        return count == 0 ? "Все короны уже у кого-то" : "Кто проедет первым, тот и король"
    }

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: CupSymbol.crown)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.onAccent)
                .frame(width: 32, height: 32)
                .background(Palette.accent, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(count.map { "Свободные короны · \($0)" } ?? "Свободные короны")
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                Text(caption)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Убрать короны с карты")
        }
        .padding(.leading, Spacing.m)
        .padding(.trailing, Spacing.xs)
        .padding(.vertical, Spacing.s)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}
