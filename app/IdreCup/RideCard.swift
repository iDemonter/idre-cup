import SwiftUI

/// Что сейчас и как прошёл последний спуск (Figma: RideCard 97:595). Это и есть ответ на «ну как?»
/// за десять секунд на подъёмнике: скорость, время и сравнение с прошлым разом по той же трассе.
struct RideCard: View {
    @ObservedObject var tracker: Tracker

    var body: some View {
        if !tracker.stats.segments.isEmpty {
            // Пропал GPS — новых точек нет, а «сейчас» должно погаснуть само.
            TimelineView(.periodic(from: .now, by: 15)) { _ in card }
        }
    }

    @ViewBuilder
    private var card: some View {
        let segments = tracker.stats.segments
        let current = tracker.currentSegment
        let runs = segments.filter { $0.kind == .run && $0.id != current?.id }
        if current != nil || !runs.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.m) {
                if let current {
                    now(current)
                }
                if current != nil && !runs.isEmpty {
                    Rectangle()
                        .fill(Palette.border)
                        .frame(height: 1)
                }
                if let last = runs.last {
                    lastRun(last, earlier: Array(runs.dropLast()))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Spacing.l)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
        }
    }

    private func now(_ segment: TrackSegment) -> some View {
        let isRun = segment.kind == .run
        let name = tracker.name(of: segment)?.title
        return HStack(spacing: Spacing.s) {
            Image(systemName: isRun ? "arrow.down.right" : "arrow.up.right")
                .foregroundStyle(Palette.accentText)
            Text([isRun ? "Спуск" : "Подъём", name].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(2)
            Spacer(minLength: Spacing.s)
            Text(progress(segment))
                .foregroundStyle(Palette.accentText)
                .monospacedDigit()
                .fixedSize()
        }
        .font(Typo.headline)
        .accessibilityElement(children: .combine)
    }

    /// «−92 м · 0:41»; время спуска ребёнку не показываем.
    private func progress(_ segment: TrackSegment) -> String {
        let isRun = segment.kind == .run
        let height = "\(isRun ? "−" : "+")\(Format.meters(segment.vertical)) м"
        return isRun && KidMode.hidesSpeed ? height : "\(height) · \(Format.duration(segment.duration))"
    }

    private func lastRun(_ run: TrackSegment, earlier: [TrackSegment]) -> some View {
        let name = tracker.name(of: run)
        let verdict = KidMode.hidesSpeed ? nil : name.flatMap { compare(run, $0, with: earlier) }
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(["Последний спуск", name?.title].compactMap { $0 }.joined(separator: " · "))
                .font(Typo.subheadline)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(2)
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                // На телефоне ребёнка — перепад: без скорости, времени и сравнения с прошлым разом. Figma 295:1372.
                Text(KidMode.hidesSpeed ? Format.meters(run.vertical) : Format.kmh(run.topSpeed))
                    .font(Typo.numberXL)
                    .foregroundStyle(Palette.accentText)
                Text(KidMode.hidesSpeed ? "м перепада" : "км/ч")
                    .font(Typo.title3)
                    .foregroundStyle(Palette.textSecondary)
                if !KidMode.hidesSpeed {
                    Text(Format.duration(name?.lap ?? run.duration))
                        .font(Typo.numberL)
                        .foregroundStyle(Palette.textPrimary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            if let verdict {
                Text(verdict.text)
                    .font(Typo.subheadline)
                    .foregroundStyle(verdict.isBetter ? Palette.success : Palette.textPrimary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// «на 4,2 км/ч быстрее и на 8 с короче, чем в 10:47». Время сравнивается, только если оба раза трасса пройдена целиком.
    private func compare(_ run: TrackSegment, _ name: SlopeName, with earlier: [TrackSegment]) -> (text: String, isBetter: Bool)? {
        guard let before = earlier.last(where: { tracker.name(of: $0)?.key == name.key }) else {
            return ("первый раз по этой трассе сегодня", false)
        }
        let faster = run.topSpeed - before.topSpeed
        var parts: [String] = []
        if abs(faster) * 3.6 >= 0.5 {
            parts.append("на \(Format.kmh(abs(faster))) км/ч \(faster > 0 ? "быстрее" : "медленнее")")
        }
        var shorter = 0.0
        if let lap = name.lap, let past = tracker.name(of: before)?.lap, abs(past - lap) >= 1 {
            shorter = past - lap
            parts.append("на \(Format.seconds(abs(shorter))) \(shorter > 0 ? "короче" : "дольше")")
        }
        let when = Format.clock(before.start)
        guard !parts.isEmpty else { return ("так же, как в \(when)", false) }
        return ("\(parts.joined(separator: " и ")), чем в \(when)", faster * 3.6 >= 0.5 || (faster * 3.6 > -0.5 && shorter > 0))
    }
}

/// Итог дня под главными цифрами (Figma: DayFacts 97:596): лучший спуск, трассы, подъёмы, путь.
/// Сегодня строки считаются по треку на телефоне, у прошлого дня («Мои сезоны») — по записи с сервера.
struct DayFacts: View {
    struct Fact: Identifiable {
        let title: String
        let value: String
        var id: String { title }
    }

    let facts: [Fact]

    /// Сегодняшний день: имена трасс и лифтов узнаёт трекер.
    init(tracker: Tracker) {
        facts = Self.facts(stats: tracker.stats) { tracker.name(of: $0) }
    }

    /// Любой день: `lead` — строки сверху, `name` — трасса или лифт участка.
    init(stats: DayStats, lead: [Fact] = [], name: (TrackSegment) -> SlopeName?) {
        facts = lead + Self.facts(stats: stats, name: name)
    }

    private static func facts(stats: DayStats, name: (TrackSegment) -> SlopeName?) -> [Fact] {
        let runs = stats.segments.filter { $0.kind == .run }
        let lifts = stats.segments.filter { $0.kind == .lift }
        var items: [Fact] = []
        if !KidMode.hidesSpeed, let best = runs.max(by: { $0.topSpeed < $1.topSpeed }) {
            let place = name(best)?.title ?? "в \(Format.clock(best.start))"
            items.append(Fact(title: "Лучший спуск", value: "\(place) · \(Format.kmh(best.topSpeed)) км/ч"))
        }
        let names = runs.compactMap { name($0) }
        let counts = Dictionary(grouping: names, by: \.key)
        if !counts.isEmpty {
            var text = "\(counts.count) \(Format.plural(counts.count, "разная", "разные", "разных"))"
            // При равенстве — та, где каталась раньше: иначе подпись прыгала бы.
            let most = counts.values.map(\.count).max() ?? 0
            if most > 1, let favourite = names.first(where: { counts[$0.key]?.count == most }) {
                text += ", чаще всего \(favourite.title) ×\(most)"
            }
            items.append(Fact(title: "Трассы", value: text))
        }
        if !lifts.isEmpty {
            let time = lifts.reduce(0) { $0 + $1.duration }
            items.append(Fact(title: "Подъёмы", value: "\(lifts.count) · на лифтах \(Format.span(time))"))
        }
        items.append(Fact(title: "В движении", value: "\(Format.span(stats.movingTime)) · \(Format.km(stats.totalDistance)) км"))
        return items
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.title)
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.textSecondary)
                    Text(fact.value)
                        .font(Typo.headline)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.l)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
    }
}
