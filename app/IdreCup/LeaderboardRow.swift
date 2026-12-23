import SwiftUI

/// Строка рейтинга: место, аватар, имя, детали, сноска, очки. Своя — с обводкой акцентом. Figma LeaderboardRow 121:737.
/// Стоит в рейтинге дня, недели и сезона, в зачёте группы и в итоговой таблице прошедшего кубка.
struct LeaderboardRow: View {
    let place: Int?
    let person: Person
    let detail: Text
    let points: String
    var footnote: Text?
    /// Сколько мест отыграл за сегодня.
    var delta: Int?
    let isMe: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text(place.map { String($0) } ?? "–")
                    .font(Typo.headline)
                    .foregroundStyle(place == 1 ? Palette.accentText : Palette.textSecondary)
                if let delta {
                    RankDelta(change: delta)
                }
            }
            .frame(width: 26)
            AvatarView(person: person, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                detail
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let footnote {
                    footnote
                        .font(Typo.caption2)
                        .foregroundStyle(Palette.textSecondary.opacity(0.75))
                        .lineLimit(3)
                }
            }
            Spacer(minLength: 8)
            Text(points)
                .font(Typo.numberM)
                .foregroundStyle(Palette.accentText)
                .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .stroke(Palette.accent.opacity(isMe ? 0.7 : 0), lineWidth: 1.5)
        )
    }
}

/// Корона: трасса, курорт, король и его время. Своя — корона акцентом. Figma SeasonCrownRow 50:735.
struct SeasonCrownRow: View {
    let title: String
    /// «Åre · Макс 1:14,2».
    let caption: String
    var isMine = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: CupSymbol.crown)
                .foregroundStyle(isMine ? Palette.accentText : Palette.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(caption)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Зачёт сезона группы: правила, таблица, мои дни и короны сезона. Каждый катается где хочет, очки копятся весь сезон.
/// Показывается на вкладке «Рейтинг» (сегмент «Сезон» и всё время между кубками) и на экране группы.
struct SeasonBoard: View {
    /// nil — ответ ещё не пришёл: заготовки вместо списка.
    let season: SeasonReply?

    @EnvironmentObject private var session: Session

    var body: some View {
        if let season {
            let rules = season.rules
            note("Сезон \(Format.date(season.from)) – \(Format.date(season.to)): Idre, Åre, Vemdalen, горки Стокгольма. День на склоне +\(rules.dayPoints), +1 за каждые \(rules.verticalPer) м перепада (до \(rules.verticalMax)), катались вместе на одном курорте +\(rules.meetPoints), корона сезона +\(rules.crownPoints).")
            VStack(spacing: 8) {
                ForEach(season.rows) { row in
                    LeaderboardRow(
                        place: row.days > 0 ? row.place : nil,
                        person: session.person(row.id, row.name),
                        detail: Text(row.days > 0 ? figures(row) : "ещё не катался в этом сезоне"),
                        points: String(row.points),
                        footnote: footnote(row),
                        isMe: session.isMe(row.id)
                    )
                }
            }
            if let mine = season.rows.first(where: { session.isMe($0.id) }), !mine.history.isEmpty {
                sectionTitle("МОИ ДНИ")
                VStack(spacing: 6) {
                    ForEach(mine.history) { day in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(Format.date(day.date)) · \(day.resorts.joined(separator: ", "))")
                                    .font(Typo.subheadline)
                                    .foregroundStyle(Palette.textPrimary)
                                    .lineLimit(1)
                                Text(figures(day))
                                    .font(Typo.caption1)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                            Spacer()
                            Text("+\(day.points)")
                                .font(Typo.callout)
                                .foregroundStyle(Palette.accentText)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                    }
                }
            }
            if !season.crowns.isEmpty {
                sectionTitle("КОРОНЫ СЕЗОНА · \(season.crowns.count)")
                VStack(spacing: 6) {
                    ForEach(season.crowns) { crown in
                        let isMine = session.isMe(crown.holder.id)
                        SeasonCrownRow(
                            title: [crown.label, crown.name].compactMap { $0 }.joined(separator: " "),
                            caption: "\(crown.resort) · \(crown.holder.name ?? "?") \(Format.lap(crown.holder.seconds))\(crown.mine.map { isMine ? "" : " · моё \(Format.lap($0))" } ?? "")",
                            isMine: isMine
                        )
                    }
                }
            }
        } else {
            SkeletonList()
        }
    }

    /// «6 дней · 8 420 м · 58,2 км/ч»; у ребёнка вместо скорости — спуски.
    private func figures(_ row: SeasonReply.Row) -> String {
        if row.kid == true { return GroupFormat.figures(days: row.days, vertical: row.vertical, runs: row.runs) }
        return "\(row.days) \(Format.plural(row.days, "день", "дня", "дней")) · \(Format.meters(row.vertical)) м · \(Format.kmh(row.topSpeed)) км/ч"
    }

    /// Мой день: «1 420 м · 17 спусков · 58,2 км/ч · вместе».
    private func figures(_ day: SeasonReply.Day) -> String {
        var parts = ["\(Format.meters(day.vertical)) м", "\(day.runs) \(Format.plural(day.runs, "спуск", "спуска", "спусков"))"]
        if !KidMode.hidesSpeed { parts.append("\(Format.kmh(day.topSpeed)) км/ч") }
        if day.met { parts.append("вместе") }
        return parts.joined(separator: " · ")
    }

    private func footnote(_ row: SeasonReply.Row) -> Text? {
        var parts: [String] = []
        if !row.resorts.isEmpty { parts.append(row.resorts.joined(separator: ", ")) }
        if row.meets > 0 { parts.append("вместе \(row.meets)") }
        if row.crowns > 0 { parts.append("корон \(row.crowns)") }
        if row.bestDay > 0 { parts.append("лучший день \(Format.meters(row.bestDay)) м") }
        return parts.isEmpty ? nil : Text(parts.joined(separator: " · "))
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(Typo.overline)
            .foregroundStyle(Palette.textSecondary)
            .padding(.top, 6)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Typo.caption1)
            .foregroundStyle(Palette.accentText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }
}
