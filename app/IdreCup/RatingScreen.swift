import SwiftUI

/// Аватар участника: его картинка или значок (свой цвет и символ). Свой выделен акцентом.
/// В строгом стиле без фото — первая буква имени в тонком кольце цвета участника (Figma AvatarView, Kind=Инициал).
struct AvatarView: View {
    @EnvironmentObject private var session: Session
    let person: Person
    var size: CGFloat = 40

    @State private var image: UIImage?

    var body: some View {
        let isMe = person.id == session.me?.id
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                // Без фото: свой цвет и символ участника, как на карте.
                let icon = session.icon(for: person.id)
                if DesignStyle.isStrict {
                    Text(person.name.first.map { String($0).uppercased() } ?? "?")
                        .font(.system(size: size * 0.42, weight: Typo.weightStrong, design: Typo.design))
                        .foregroundStyle(Palette.textPrimary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Palette.raised)
                } else {
                    Image(systemName: icon.symbol)
                        .font(.system(size: size * 0.44, weight: .bold))
                        .foregroundStyle(Color(icon.ink))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(icon.color))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(ring(isMe: isMe), lineWidth: size > 60 ? 3 : 2))
        .task(id: "\(person.id)-\(person.avatar ?? 0)") {
            image = await session.avatarImage(for: person)
        }
    }

    /// Обводка: у своего акцент; в строгом стиле у значка без фото — цвет участника.
    private func ring(isMe: Bool) -> Color {
        if isMe { return Palette.accent }
        if DesignStyle.isStrict, image == nil { return Color(session.icon(for: person.id).color) }
        return Palette.border
    }
}

/// «Рейтинг»: вход в кубок, рейтинг дня и общий зачёт. Макет: Figma, экран 01.
struct RatingScreen: View {
    enum Mode: String, CaseIterable {
        case day = "Сегодня"
        case week = "Неделя"
        case crowns = "Короны"
        case season = "Сезон"
    }

    @EnvironmentObject private var session: Session
    @State private var mode: Mode
    @State private var day: DayReply?
    @State private var standings: StandingsReply?
    @State private var crowns: CrownsReply?
    @State private var season: SeasonReply?
    @State private var events: EventsReply?
    /// Насколько часы сервера впереди часов телефона на момент загрузки событий, секунды.
    @State private var eventsOffset: Double = 0
    @State private var showsProfile: Bool

    init() {
        // Для снимков экрана: -ratingTab week -showProfile YES.
        let defaults = UserDefaults.standard
        let asked = defaults.string(forKey: "ratingTab")
        _mode = State(initialValue: Mode.allCases.first { "\($0)" == asked } ?? .day)
        _showsProfile = State(initialValue: defaults.bool(forKey: "showProfile"))
    }

    var body: some View {
        Group {
            switch session.phase {
            case .loading:
                ProgressView()
                    .tint(Palette.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .noServer:
                noServer
            case .signedOut:
                JoinView()
            case .signedIn:
                board
            }
        }
        .background(Palette.base.ignoresSafeArea())
    }

    private var noServer: some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(Palette.textSecondary)
            Text("Нет связи с сервером игры")
                .font(Typo.headline)
                .foregroundStyle(Palette.textPrimary)
            Text("Карта и запись трека работают и так. Рейтинг появится, когда будет интернет.")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                Task { await session.retry() }
            } label: {
                Text("Попробовать ещё раз")
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.onAccent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Palette.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Рейтинг

    private var board: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                Picker("", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                switch mode {
                case .day: dayList
                case .week: weekList
                case .crowns: crownList
                case .season: seasonList
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .refreshable {
            await load()
        }
        // Предложение 5: обогнал кого-то за день — сильный толчок.
        .sensoryFeedback(trigger: myDayPlace) { old, new in
            guard let old, let new, new < old else { return nil }
            return .impact(weight: .heavy)
        }
        .task {
            // Пока экран открыт, рейтинг обновляется сам.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(20))
            }
        }
        .sheet(isPresented: $showsProfile) {
            ProfileScreen()
                .environmentObject(session)
                .preferredColorScheme(.dark)
        }
    }

    private func load() async {
        await session.refresh()
        async let freshDay = session.day()
        async let freshStandings = session.standings()
        if let reply = await freshDay {
            day = reply
            session.publishToWidget(reply)
        }
        if let reply = await freshStandings { standings = reply }
        if let reply = await session.crowns() { crowns = reply }
        if let reply = await session.season() { season = reply }
        if let reply = await session.events() {
            events = reply
            eventsOffset = reply.now - Date().timeIntervalSince1970
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(overline.uppercased())
                    .font(Typo.overline)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                Text("Рейтинг")
                    .font(Typo.largeTitle)
                    .foregroundStyle(Palette.textPrimary)
            }
            Spacer()
            if let me = session.me {
                Button {
                    showsProfile = true
                } label: {
                    AvatarView(person: me, size: 44)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var overline: String {
        var parts = [session.cup?.name ?? "Кубок"]
        if let number = day?.dayNumber {
            parts.append("день \(number)")
        }
        return parts.joined(separator: " · ")
    }

    /// Моё место за сегодня (только если есть очки): по его улучшению телефон вибрирует.
    private var myDayPlace: Int? {
        guard let day, let index = day.rows.firstIndex(where: { $0.id == session.me?.id }), day.rows[index].points > 0 else { return nil }
        return index + 1
    }

    private func person(_ id: String, _ name: String) -> Person {
        session.people.first { $0.id == id } ?? Person(id: id, name: name, isAdmin: false, avatar: nil)
    }

    @ViewBuilder
    private var dayList: some View {
        if let day {
            if day.multiplier > 1 {
                note("Последний день кубка: очки ×\(day.multiplier)")
            }
            if let pairs = day.pairs, !pairs.isEmpty {
                note(pairNote(pairs))
            }
            if let events, !events.events.isEmpty {
                EventsCard(reply: events, clockOffset: eventsOffset, myID: session.me?.id)
            }
            if day.rows.allSatisfy({ $0.runs == 0 }) {
                note("Сегодня ещё никто не катался. Включите запись в «Моём дне» и сделайте первый спуск.")
            }
            VStack(spacing: 8) {
                ForEach(Array(day.rows.enumerated()), id: \.element.id) { index, row in
                    rowCard(
                        place: row.points > 0 ? index + 1 : nil,
                        person: person(row.id, row.name),
                        detail: Text(row.runs > 0
                            ? "\(Format.kmh(row.topSpeed)) км/ч · \(Format.meters(row.vertical)) м · \(row.runs) \(Format.plural(row.runs, "спуск", "спуска", "спусков"))"
                            : "ещё не катался"),
                        points: signed(row.points),
                        footnote: dayFootnote(row)
                    )
                }
            }
            if let others = day.elsewhere, !others.isEmpty {
                sectionTitle("В ДРУГИХ МЕСТАХ")
                VStack(spacing: 8) {
                    ForEach(Array(others.enumerated()), id: \.offset) { _, other in
                        rowCard(
                            place: nil,
                            person: person(other.id, other.name),
                            detail: Text("\(Format.kmh(other.topSpeed)) км/ч · \(Format.meters(other.vertical)) м · \(other.runs) \(Format.plural(other.runs, "спуск", "спуска", "спусков"))"),
                            points: "",
                            footnote: Text("\(other.resort) · в зачёт недели не идёт, в сезон идёт")
                        )
                    }
                }
            }
        } else {
            SkeletonList()
        }
    }

    @ViewBuilder
    private var weekList: some View {
        if let standings {
            if standings.dates.isEmpty {
                note("Зачёт начнётся с первого дня с треками.")
            }
            // Предложение 4: подиум топ-3, ниже остальные со стрелкой «сколько мест отыграл за сегодня».
            let showsPodium = standings.rows.count >= 3 && standings.rows[0].points > 0
            let changes = standings.placeChanges
            if showsPodium {
                if DesignStyle.isStrict {
                    TopThree(rows: Array(standings.rows.prefix(3)), myID: session.me?.id)
                } else {
                    PodiumView(rows: Array(standings.rows.prefix(3)), person: { person($0.id, $0.name) }, myID: session.me?.id)
                }
            }
            VStack(spacing: 8) {
                ForEach(showsPodium ? Array(standings.rows.dropFirst(3)) : standings.rows) { row in
                    rowCard(
                        place: row.place,
                        person: person(row.id, row.name),
                        detail: row.days.isEmpty ? Text("пока без очков") : daySum(row.days, joker: row.joker),
                        points: String(row.points),
                        footnote: weekFootnote(row, standings.jerseys),
                        delta: changes[row.id]
                    )
                }
            }
            .animation(.spring, value: standings.rows.map(\.id))
        } else {
            SkeletonList()
        }
    }

    /// «10 + [карта]8 + 19»: очки по дням, день под джокером отмечен значком карты.
    private func daySum(_ days: [Int], joker: Int? = nil) -> Text {
        var text = Text(verbatim: "")
        for (index, value) in days.enumerated() {
            let number = Text(verbatim: index == 0 ? (value < 0 ? "−\(-value)" : String(value)) : String(abs(value)))
            let marked = index == joker ? Text("\(Image(systemName: CupSymbol.joker))\(number)") : number
            let sign = index == 0 ? "" : (value < 0 ? " − " : " + ")
            text = Text("\(text)\(sign)\(marked)")
        }
        return text
    }

    /// Подпись из частей через « · »; nil, если частей нет.
    private func joined(_ parts: [Text]) -> Text? {
        guard let first = parts.first else { return nil }
        return parts.dropFirst().reduce(first) { Text("\($0) · \($1)") }
    }

    /// Значок SF Symbols и текст после него.
    private func badge(_ symbol: String, _ text: String) -> Text {
        Text("\(Image(systemName: symbol)) \(text)")
    }

    /// «Парный день: ты с Олегом. Пары: Иван + Олег 31 · Анна (одна, ×2) 24». Лучшие пары получают бонус каждому.
    private func pairNote(_ pairs: [DayPair]) -> String {
        let mine = pairs.first { $0.ids.contains(session.me?.id ?? "") }
        var text = "Парный день"
        if let mine {
            let partner = zip(mine.ids, mine.names).first { $0.0 != session.me?.id }?.1
            text += partner.map { ". Твоя пара: \($0)." } ?? ". Ты без пары: твои очки считаются за двоих."
        } else {
            text += "."
        }
        let list = pairs.map { pair in
            "\(pair.place). \(pair.names.joined(separator: " + ")) · \(pair.score)" + (pair.bonus > 0 ? " (+\(pair.bonus))" : "")
        }
        return text + " Очки пары = сумма очков дня обоих, лучшие пары получают бонус каждому.\n" + list.joined(separator: "\n")
    }

    /// Майки и джокер под строкой недели.
    private func weekFootnote(_ row: StandingRow, _ jerseys: Jerseys?) -> Text? {
        var parts: [Text] = []
        if jerseys?.leader == row.id { parts.append(badge(CupSymbol.leader, "майка лидера")) }
        if jerseys?.crowns == row.id { parts.append(badge(CupSymbol.crown, "майка корон")) }
        if jerseys?.volume == row.id { parts.append(badge(CupSymbol.volume, "майка объёма")) }
        if row.joker != nil { parts.append(badge(CupSymbol.joker, "джокер сыгран")) }
        return joined(parts)
    }

    /// «+19», «−5»: в день можно уйти в минус, проиграв дуэль.
    private func signed(_ points: Int) -> String {
        points < 0 ? "−\(-points)" : "+\(points)"
    }

    private func dayFootnote(_ row: DayRow) -> Text? {
        var parts: [Text] = []
        if row.runs > 0 {
            parts = [Text("скорость \(place(row.speedPlace))"), Text("объём \(place(row.volumePlace))")]
        }
        if let count = row.crowns, count > 0 {
            parts.append(badge(CupSymbol.crown, String(count)))
        }
        if let wins = row.raceWins, wins > 0 {
            parts.append(badge(CupSymbol.race, String(wins)))
        }
        if let train = row.trainPoints, train != 0 {
            parts.append(Text("паровоз \(signed(train))"))
        }
        if let duels = row.duelPoints, duels != 0 {
            parts.append(Text("дуэли \(signed(duels))"))
        }
        if let bets = row.betPoints, bets != 0 {
            parts.append(Text("ставки \(signed(bets))"))
        }
        if let events = row.eventPoints, events != 0 {
            parts.append(Text("события \(signed(events))"))
        }
        if let pair = row.pairPoints {
            parts.append(Text(row.partner.map { "пара: \($0) \(signed(pair))" } ?? "без пары \(signed(pair))"))
        }
        return joined(parts)
    }

    /// Короны: у каждой зачётной трассы король с лучшим временем недели. Рядом своё лучшее время.
    @ViewBuilder
    private var crownList: some View {
        if let crowns {
            let taken = crowns.trails.filter { $0.holder != nil }
            let free = crowns.trails.filter { $0.holder == nil }
            note("Корона у того, кто быстрее всех прошёл трассу сверху донизу. Каждая корона на конец дня даёт +2 очка, отобрать её можно в любой момент.")
            VStack(spacing: 8) {
                ForEach(taken) { row in
                    crownCard(row)
                }
            }
            if !free.isEmpty {
                Text("СВОБОДНЫЕ КОРОНЫ · \(free.count)")
                    .font(Typo.overline)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.top, 6)
                Text(free.map { "\(Format.trail($0.number)) \($0.name)" }.joined(separator: " · "))
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
        } else {
            SkeletonList()
        }
    }

    private func crownCard(_ row: CrownRow) -> some View {
        let holder = row.holder
        let isMine = holder?.id == session.me?.id
        return HStack(spacing: 12) {
            Text(Format.trail(row.number))
                .font(Typo.subheadline)
                .foregroundStyle(Palette.textPrimary)
                .frame(width: 34, height: 34)
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(row.mine.map { "моё время \(Format.lap($0))" } ?? "я здесь ещё не был")
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 8)
            if let holder {
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 5) {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 11, weight: .bold))
                            // Предложение 5: корона подпрыгивает, когда её отобрали.
                            .symbolEffect(.bounce, value: holder.id)
                        Text(holder.name ?? "?")
                            .font(Typo.caption1)
                            .lineLimit(1)
                    }
                    .foregroundStyle(Palette.accentText)
                    Text(Format.lap(holder.seconds))
                        .font(Typo.headline)
                        .foregroundStyle(Palette.textPrimary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .stroke(Palette.accent.opacity(isMine ? 0.7 : 0), lineWidth: 1.5)
        )
    }

    // MARK: - Сезон

    /// Сезон: каждый катается где хочет, очки копятся с начала до конца сезона.
    @ViewBuilder
    private var seasonList: some View {
        if let season {
            let rules = season.rules
            note("Сезон \(Format.date(season.from)) – \(Format.date(season.to)): Idre, Åre, Vemdalen, горки Стокгольма. День на склоне +\(rules.dayPoints), +1 за каждые \(rules.verticalPer) м перепада (до \(rules.verticalMax)), катались вместе на одном курорте +\(rules.meetPoints), корона сезона +\(rules.crownPoints).")
            VStack(spacing: 8) {
                ForEach(season.rows) { row in
                    rowCard(
                        place: row.days > 0 ? row.place : nil,
                        person: person(row.id, row.name),
                        detail: Text(row.days > 0
                            ? "\(row.days) \(Format.plural(row.days, "день", "дня", "дней")) · \(Format.meters(row.vertical)) м · \(Format.kmh(row.topSpeed)) км/ч"
                            : "ещё не катался в этом сезоне"),
                        points: String(row.points),
                        footnote: seasonFootnote(row)
                    )
                }
            }
            if let mine = season.rows.first(where: { $0.id == session.me?.id }), !mine.history.isEmpty {
                sectionTitle("МОИ ДНИ")
                VStack(spacing: 6) {
                    ForEach(mine.history) { day in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(Format.date(day.date)) · \(day.resorts.joined(separator: ", "))")
                                    .font(Typo.subheadline)
                                    .foregroundStyle(Palette.textPrimary)
                                    .lineLimit(1)
                                Text("\(Format.meters(day.vertical)) м · \(day.runs) \(Format.plural(day.runs, "спуск", "спуска", "спусков")) · \(Format.kmh(day.topSpeed)) км/ч\(day.met ? " · вместе" : "")")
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
                        let isMine = crown.holder.id == session.me?.id
                        HStack(spacing: 10) {
                            Image(systemName: "crown.fill")
                                .foregroundStyle(isMine ? Palette.accentText : Palette.textSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text([crown.label, crown.name].compactMap { $0 }.joined(separator: " "))
                                    .font(Typo.subheadline)
                                    .foregroundStyle(Palette.textPrimary)
                                    .lineLimit(1)
                                Text("\(crown.resort) · \(crown.holder.name ?? "?") \(Format.lap(crown.holder.seconds))\(crown.mine.map { isMine ? "" : " · моё \(Format.lap($0))" } ?? "")")
                                    .font(Typo.caption1)
                                    .foregroundStyle(Palette.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                    }
                }
            }
        } else {
            SkeletonList()
        }
    }

    private func seasonFootnote(_ row: SeasonReply.Row) -> Text? {
        var parts: [Text] = []
        if !row.resorts.isEmpty { parts.append(Text(row.resorts.joined(separator: ", "))) }
        if row.meets > 0 { parts.append(Text("вместе \(row.meets)")) }
        if row.crowns > 0 { parts.append(Text("корон \(row.crowns)")) }
        if row.bestDay > 0 { parts.append(Text("лучший день \(Format.meters(row.bestDay)) м")) }
        return joined(parts)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(Typo.overline)
            .foregroundStyle(Palette.textSecondary)
            .padding(.top, 6)
    }

    private func place(_ value: Int?) -> String {
        value.map { "\($0)-е" } ?? "нет"
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Typo.caption1)
            .foregroundStyle(Palette.accentText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }

    private func rowCard(place: Int?, person: Person, detail: Text, points: String, footnote: Text?, delta: Int? = nil) -> some View {
        let isMe = person.id == session.me?.id
        return HStack(spacing: 12) {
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

/// Первый экран для того, кто ещё не в кубке: войти по коду или создать свой.
private struct JoinView: View {
    enum Way: String, CaseIterable {
        case join = "Войти по коду"
        case create = "Создать кубок"
    }

    @EnvironmentObject private var session: Session
    @State private var way: Way = .join
    @State private var name = ""
    @State private var code = ""
    @State private var cupName = "Idre Cup 2027"
    @State private var anywhere = false

    /// Восемь знаков = код возврата от админа: имя вводить не нужно.
    private var isRestore: Bool {
        code.trimmingCharacters(in: .whitespaces).count == 8
    }

    private var isReady: Bool {
        let hasName = !name.trimmingCharacters(in: .whitespaces).isEmpty
        if way == .join, isRestore { return true }
        return hasName && (way == .join ? code.count >= 6 : !cupName.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("IDRE FJÄLL · ЯНВАРЬ 2027")
                        .font(Typo.overline)
                        .foregroundStyle(Palette.textSecondary)
                    Text("Idre Cup")
                        .font(Typo.largeTitle)
                        .foregroundStyle(Palette.textPrimary)
                    Text("Неделя на склоне, шесть зачётных дней. Проигравшие кормят победителя ужином.")
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.textSecondary)
                        .padding(.top, 4)
                }

                Picker("", selection: $way) {
                    ForEach(Way.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                field("Как вас зовут", text: $name)
                    .textContentType(.givenName)

                if way == .join {
                    field("Код кубка, 6 знаков", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.system(size: 20, weight: .heavy, design: .monospaced))
                    Text("Код кубка: 6 знаков. Если вы уже были в кубке и сменили телефон, введите код возврата из 8 знаков, его выдаёт админ.")
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                } else {
                    field("Название кубка", text: $cupName)
                    Toggle(isOn: $anywhere) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Пробный кубок")
                                .font(Typo.subheadline)
                                .foregroundStyle(Palette.textPrimary)
                            Text("Считать спуски где угодно, а не только в Idre Fjäll. Для проверки дома.")
                                .font(Typo.caption1)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .tint(Palette.accent)
                    .padding(14)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                }

                if let problem = session.problem {
                    Text(problem)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.error)
                }

                Button {
                    Task {
                        let cleanName = name.trimmingCharacters(in: .whitespaces)
                        if way == .join, isRestore {
                            await session.restore(code: code.trimmingCharacters(in: .whitespaces))
                        } else if way == .join {
                            await session.join(name: cleanName, code: code.trimmingCharacters(in: .whitespaces))
                        } else {
                            await session.createCup(name: cleanName, cupName: cupName.trimmingCharacters(in: .whitespaces), anywhere: anywhere)
                        }
                    }
                } label: {
                    Text(way == .create ? "Создать кубок" : (isRestore ? "Вернуться в кубок" : "Войти в кубок"))
                        .font(Typo.headline)
                        .foregroundStyle(Palette.onAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Palette.accent, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!isReady || session.isBusy)
                .opacity(isReady && !session.isBusy ? 1 : 0.4)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        TextField("", text: text, prompt: Text(title).foregroundStyle(Palette.textSecondary.opacity(0.7)))
            .font(Typo.headline)
            .foregroundStyle(Palette.textPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}
