import SwiftUI

/// «Вечер»: итоги дня (церемония) и игры на компанию — «Блеф», «Тайные задания» и викторина. Очки игр идут в сегодняшний день.
/// Макет карточек игр: Figma, 284:9946.
struct EveningScreen: View {
    let data: PisteData
    let terrain: TerrainData?
    @EnvironmentObject private var session: Session
    /// Повтор дня на модели. Для снимков экрана: -replay YES.
    @State private var showsReplay = UserDefaults.standard.bool(forKey: "replay")
    @State private var ceremony: Ceremony?
    /// Итоги дня историями на весь экран. Для снимков экрана: -stories YES.
    @State private var showsStories = UserDefaults.standard.bool(forKey: "stories")
    @State private var games: GamesReply?
    @State private var didLoad = false
    /// Открытая партия «Блефа».
    @State private var bluff: BluffState? = BluffDemo.mode?.game
    /// Открытая игра в «Тайные задания».
    @State private var missions: MissionsState? = MissionsDemo.mode?.game
    /// Собираем игроков или входим: второе нажатие не нужно.
    @State private var isOpening = false
    /// Сразу войти в собранную партию. Для снимков экрана с живым сервером: -bluffJoin YES.
    @State private var joinsAtOnce = UserDefaults.standard.bool(forKey: "bluffJoin")
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if session.phase != .signedIn {
                    note("Вечер идёт внутри группы. Создайте группу или войдите по коду в разделе «Рейтинг».")
                } else if case .none(let next) = session.cupMoment {
                    NoCupCard(text: "Итоги дня и игры на вечер идут только во время кубка. Между кубками копится зачёт сезона: он на вкладке «Рейтинг».", next: next)
                } else {
                    if session.cupMoment == .watching {
                        HintBanner(symbol: "eye.fill", text: "Вы не в составе этого кубка: итоги дня видны, очки игр идут только тем, кто едет.")
                    }
                    if let ceremony, ceremony.rows.contains(where: { $0.runs > 0 }) {
                        storiesButton
                    }
                    if terrain != nil {
                        replayButton
                    }
                    if let failure {
                        Text(failure)
                            .font(Typo.caption1)
                            .foregroundStyle(Palette.error)
                    }
                    bluffCard
                    missionsCard
                    quizCard
                    if let ceremony {
                        ceremonyCards(ceremony)
                    } else if didLoad {
                        note("Итоги дня не загрузились: нет связи или сервер ещё не обновлён.")
                    } else {
                        SkeletonList(rows: 2)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Palette.base.ignoresSafeArea())
        .refreshable { await load() }
        .task {
            while !Task.isCancelled {
                await load()
                // Карточка игры ждёт недолго: партию собирают, когда все уже сидят рядом.
                try? await Task.sleep(for: .seconds(5))
                if bluff == nil, missions == nil, session.cupIsOn, let value = await session.games() { games = value }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        // Во время викторины состояние нужно каждую секунду.
        .task(id: games?.games.first { $0.kind == "quiz" && $0.status == "open" }?.id) {
            while !Task.isCancelled, games?.games.contains(where: { $0.kind == "quiz" && $0.status == "open" }) == true {
                try? await Task.sleep(for: .seconds(1))
                if let value = await session.games() { games = value }
            }
        }
        .fullScreenCover(isPresented: $showsReplay) {
            if let terrain {
                ReplayView(data: data, terrain: terrain)
                    .environmentObject(session)
            }
        }
        .fullScreenCover(item: $bluff) { game in
            BluffScreen(game: game) {
                bluff = nil
                Task { await load() }
            }
            .environmentObject(session)
        }
        .fullScreenCover(item: $missions) { game in
            MissionsScreen(game: game) {
                missions = nil
                Task { await load() }
            }
            .environmentObject(session)
        }
    }

    private func load() async {
        guard session.phase == .signedIn, session.cupIsOn else { return }
        async let freshCeremony = session.ceremony()
        async let freshGames = session.games()
        if let value = await freshCeremony { ceremony = value }
        if let value = await freshGames { games = value }
        didLoad = true
        if joinsAtOnce, games?.bluff?.isOpen == true {
            joinsAtOnce = false
            openBluff()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(overline)
                .font(Typo.overline)
                .foregroundStyle(Palette.textSecondary)
            Text("Вечер")
                .font(Typo.largeTitle)
                .foregroundStyle(Palette.textPrimary)
        }
    }

    private var overline: String {
        guard let name = session.cup?.name else { return "ИТОГИ ДНЯ И ИГРЫ" }
        guard let number = ceremony?.dayNumber else { return name.uppercased() }
        return "\(name.uppercased()) · ДЕНЬ \(number)"
    }

    /// Предложение 6: итоги дня по одной награде на весь экран, финал с конфетти. Можно показать всем на ТВ через AirPlay.
    private var storiesButton: some View {
        Button {
            showsStories = true
        } label: {
            HStack(spacing: Spacing.m) {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.system(size: 24, weight: .bold))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Итоги дня")
                        .font(Typo.headline)
                    Text("По одной награде на экран, в конце лучший день")
                        .font(Typo.caption1)
                        .opacity(0.8)
                }
                Spacer()
                Image(systemName: "chevron.right")
            }
            .foregroundStyle(Palette.onAccent)
            .padding(Spacing.l)
            .background(Palette.accent, in: RoundedRectangle(cornerRadius: Radius.card + 2, style: .continuous))
        }
        .buttonStyle(.plain)
        .fullScreenCover(isPresented: $showsStories) {
            if let ceremony {
                CeremonyStories(ceremony: ceremony, people: session.people)
            }
        }
    }

    private var replayButton: some View {
        ReplayButton {
            showsReplay = true
        }
    }


    // MARK: - «Блеф»

    /// Смотрю кубок, но не еду: сервер в игру не пустит.
    private var isWatching: Bool { session.cupMoment == .watching }

    private var quizIsOn: Bool {
        games?.games.contains { $0.status == "open" } == true
    }

    /// Одновременно идёт одна игра: пока она не кончилась, другую не собрать.
    private var someGameIsOn: Bool {
        quizIsOn || games?.bluff?.isOpen == true || games?.missions?.open != nil
    }

    private var bluffCard: some View {
        let game = games?.bluff
        let isOpen = game?.isOpen == true
        return PartyGameCard(
            symbol: "theatermasks.fill",
            title: "Блеф",
            rule: "Придумайте ложь, в которую поверят, и найдите правду среди чужих выдумок.",
            details: isOpen ? "Идёт · в игре: \(game?.players ?? 0)" : "3–16 человек · 15 минут",
            button: !isOpen ? "Собрать игроков" : game?.joined == true ? "Вернуться в игру" : "Войти в игру",
            isEnabled: !isWatching && !isOpening && (isOpen || !someGameIsOn),
            action: { openBluff() }
        ) {
            if let game, isOpen, !game.joined, let host = game.host {
                Text("Собирает \(host).")
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
            if let game, !isOpen, !game.results.isEmpty {
                VStack(spacing: 6) {
                    ForEach(game.results.prefix(5)) { row in
                        PartyResultRow(
                            place: row.place, name: row.name, score: row.score,
                            points: row.cupPoints, isMe: row.id == session.me?.id
                        )
                    }
                }
            }
        }
    }

    /// Собрать игроков, войти в собранную партию или вернуться в свою.
    private func openBluff() {
        guard !isOpening else { return }
        isOpening = true
        failure = nil
        let open = games?.bluff.flatMap { $0.isOpen ? $0 : nil }
        Task {
            defer { isOpening = false }
            do {
                if let open, open.joined {
                    bluff = try await session.bluff("GET", "/\(open.id)")
                } else if let open {
                    bluff = try await session.bluff("POST", "/\(open.id)/join", body: [:])
                } else {
                    bluff = try await session.bluff("POST", "", body: [:])
                }
            } catch {
                failure = error.localizedDescription
                await load()
            }
        }
    }

    // MARK: - «Тайные задания»

    private var missionsCard: some View {
        let today = games?.missions
        let open = today?.open
        return PartyGameCard(
            symbol: "envelope.fill",
            title: "Тайные задания",
            rule: "Задания раздали утром. Угадайте, кто что выполнял весь день.",
            details: missionsDetails,
            button: missionsButton,
            kind: .secondary,
            isEnabled: !isWatching && !isOpening && (open != nil || !someGameIsOn),
            action: { openMissions() }
        ) {
            if didLoad, today == nil {
                Text("Задания приходят на «Главную» в 8:00 в день кубка, если в нём хотя бы четверо.")
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
            if let open, !open.joined, let host = open.host {
                Text("Собирает \(host).")
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
            if today?.played == true, let rows = today?.game?.results, !rows.isEmpty {
                VStack(spacing: 6) {
                    ForEach(rows.prefix(5)) { row in
                        PartyResultRow(
                            place: row.place, name: row.name, score: row.score,
                            points: row.cupPoints, isMe: row.id == session.me?.id
                        )
                    }
                }
            }
        }
    }

    /// nil — кнопки нет: заданий сегодня не было или в них уже сыграли.
    private var missionsButton: String? {
        guard let today = games?.missions else { return nil }
        if let open = today.open { return open.joined ? "Вернуться в игру" : "Войти в игру" }
        return today.played ? nil : "Собрать игроков"
    }

    private var missionsDetails: String {
        guard let today = games?.missions else { return "3–16 человек · 10 минут" }
        if let open = today.open { return "Идёт · в игре: \(open.players)" }
        return today.played ? "Сегодня уже сыграли" : "Выполнено \(today.done) из \(today.total) · 10 минут"
    }

    /// Собрать игроков, войти в собранную игру или вернуться в свою.
    private func openMissions() {
        guard !isOpening else { return }
        isOpening = true
        failure = nil
        let open = games?.missions?.open
        Task {
            defer { isOpening = false }
            do {
                if let open, open.joined {
                    missions = try await session.missions("GET", "/\(open.id)")
                } else if let open {
                    missions = try await session.missions("POST", "/\(open.id)/join", body: [:])
                } else {
                    missions = try await session.missions("POST", "", body: [:])
                }
            } catch {
                failure = error.localizedDescription
                await load()
            }
        }
    }

    // MARK: - Викторина

    private static let optionColors: [Color] = [Palette.pisteRed, Palette.pisteBlue, Palette.warning, Palette.pisteGreen]
    private static let letters = ["A", "B", "C", "D"]

    @ViewBuilder
    private var quizCard: some View {
        if let open = games?.games.first(where: { $0.kind == "quiz" && $0.status == "open" }), let state = open.quiz {
            VStack(alignment: .leading, spacing: Spacing.m) {
                HStack {
                    Text("Викторина")
                        .overlineStyle()
                        .foregroundStyle(Palette.textSecondary)
                    Spacer()
                    if state.phase != "intro" {
                        Text("Вопрос \(min(state.index + 1, state.count)) из \(state.count)")
                            .overlineStyle()
                            .foregroundStyle(Palette.accentText)
                    }
                }
                quizLive(open, state)
                tvRow
            }
            .partyCard()
        } else {
            let last = games?.games.first { $0.kind == "quiz" && $0.status == "finished" && $0.day == ceremony?.date }
            PartyGameCard(
                symbol: "questionmark.circle.fill",
                title: "Викторина",
                rule: "Десять вопросов: про горы и про ваш день. Чем быстрее ответ, тем больше очков.",
                details: session.isAdmin ? "2–16 человек · 6 минут" : "2–16 человек · 6 минут · начинает админ",
                button: session.isAdmin ? "Начать викторину" : nil,
                kind: .secondary,
                isEnabled: !someGameIsOn && !session.isBusy,
                action: { startQuiz() }
            ) {
                if let last, !last.results.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(last.results) { row in
                            PartyResultRow(
                                place: row.place, name: row.name, score: Int(row.score),
                                points: row.points, isMe: row.id == session.me?.id
                            )
                        }
                    }
                }
                tvRow
            }
        }
    }

    private func startQuiz() {
        Task {
            failure = nil
            if !(await session.startQuiz()) {
                failure = session.problem
                session.problem = nil
            }
            await load()
        }
    }

    /// Адрес страницы для телевизора: одна на все игры.
    @ViewBuilder
    private var tvRow: some View {
        if let path = games?.tv, let link = session.tvLink(path) {
            ShareLink(item: link) {
                HStack(spacing: Spacing.s) {
                    Image(systemName: "tv")
                    Text("На телевизоре: \(link.host ?? "")\(link.path)")
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: Spacing.xs)
                    Image(systemName: "square.and.arrow.up")
                }
                .font(Typo.caption1)
                .foregroundStyle(Palette.accentText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func quizLive(_ game: ReactionGame, _ state: QuizState) -> some View {
        switch state.phase {
        case "intro":
            Text("Начинаем через \(state.left) с")
                .font(Typo.title1)
                .foregroundStyle(Palette.textPrimary)
            Text("Смотрите на телевизор, отвечайте здесь.")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
        case "question", "reveal":
            if let question = state.question {
                HStack(alignment: .firstTextBaseline) {
                    Text(question.text)
                        .font(Typo.headline)
                        .foregroundStyle(Palette.textPrimary)
                    Spacer(minLength: 8)
                    if state.phase == "question" {
                        Text("\(state.left)")
                            .font(Typo.numberM)
                            .foregroundStyle(Palette.accentText)
                            .monospacedDigit()
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                        quizOption(game, state, index: index, text: option)
                    }
                }
                Text(quizNote(state))
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.accentText)
            }
        default:
            Text("Считаем итоги…")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
        }
        if !state.scores.isEmpty {
            VStack(spacing: 4) {
                ForEach(Array(state.scores.prefix(5).enumerated()), id: \.offset) { place, row in
                    HStack {
                        Text("\(place + 1). \(row.name)")
                            .foregroundStyle(row.id == session.me?.id ? Palette.accentText : Palette.textPrimary)
                        Spacer()
                        Text("\(row.score)")
                            .monospacedDigit()
                            .foregroundStyle(Palette.textSecondary)
                    }
                    .font(Typo.footnote)
                }
            }
        }
    }

    private func quizOption(_ game: ReactionGame, _ state: QuizState, index: Int, text: String) -> some View {
        let isReveal = state.phase == "reveal"
        let picked = state.mine?.choice == index
        let faded = (isReveal && index != state.correct) || (state.mine != nil && !picked && !isReveal)
        return Button {
            guard state.phase == "question", state.mine == nil else { return }
            Task {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if !(await session.answerQuiz(game, question: state.index, choice: index)) {
                    failure = session.problem
                    session.problem = nil
                }
                if let value = await session.games() { games = value }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.letters[index])
                    .font(Typo.overline)
                    .opacity(0.8)
                Text(text)
                    .font(Typo.subheadline)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(index == 2 ? Color.black : Color.white)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
            .padding(12)
            .background(Self.optionColors[index], in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .stroke(Color.white, lineWidth: picked ? 3 : 0)
            )
            .opacity(faded ? 0.3 : 1)
        }
        .buttonStyle(.plain)
    }

    private func quizNote(_ state: QuizState) -> String {
        if state.phase == "reveal" {
            guard let mine = state.mine else { return "Вы не ответили на этот вопрос." }
            return mine.points > 0 ? "Верно! +\(mine.points)" : "Мимо. Правильный ответ: \(Self.letters[state.correct ?? 0])"
        }
        if state.mine != nil { return "Ответ принят. Ждём остальных…" }
        return "Ответили: \(state.answered ?? 0)"
    }

    // MARK: - Церемония

    @ViewBuilder
    private func ceremonyCards(_ day: Ceremony) -> some View {
        if day.rows.allSatisfy({ $0.runs == 0 }) {
            note("Сегодня ещё никто не катался: итоги появятся после первых спусков.")
        } else {
            awards(day)
            if !day.crowns.isEmpty {
                section("КОРОНЫ ДНЯ") {
                    ForEach(day.crowns) { crown in
                        line(
                            "crown.fill",
                            "\(Format.trail(crown.number)) \(crown.name)",
                            crown.from.map { "\(crown.holder) отобрал у \($0) · \(Format.lap(crown.seconds))" } ?? "\(crown.holder) · \(Format.lap(crown.seconds))"
                        )
                    }
                }
            }
            if !day.duels.isEmpty {
                section("ДУЭЛИ") {
                    ForEach(Array(day.duels.enumerated()), id: \.offset) { _, duel in
                        line(
                            "flag.checkered.2.crossed",
                            "\(duel.challenger) — \(duel.opponent)",
                            duel.winner.map { "\($0) +\(duel.stake)" } ?? "ничья"
                        )
                    }
                }
            }
            if !day.events.isEmpty {
                section("СОБЫТИЯ") {
                    ForEach(Array(day.events.enumerated()), id: \.offset) { _, event in
                        line("bolt.fill", eventTitle(event.kind), eventOutcome(event))
                    }
                }
            }
            if let pairs = day.pairs, let best = pairs.first {
                section("ПАРНЫЙ ДЕНЬ") {
                    line("person.2.fill", best.names.joined(separator: " + "), "лучшая пара · \(best.score) очков")
                }
            }
            section("ОБЩИЙ ЗАЧЁТ ПОСЛЕ ДНЯ") {
                ForEach(Array(day.standings.enumerated()), id: \.offset) { _, row in
                    line(row.place == 1 ? "trophy.fill" : "medal.fill", "\(row.place). \(row.name)", "\(row.points) очков")
                }
                if let leader = day.jerseys["leader"] ?? nil {
                    line("tshirt.fill", "Майка лидера", leader)
                }
            }
        }
    }

    private func awards(_ day: Ceremony) -> some View {
        let top = day.rows.first
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                tile("ЛУЧШИЙ ДЕНЬ", top?.name, top.map { "+\($0.points)" })
                tile("БЫСТРЕЕ ВСЕХ", day.fastest?.name, day.fastest.map { "\(Format.kmh($0.value)) км/ч" })
            }
            HStack(spacing: 8) {
                tile("БОЛЬШЕ МЕТРОВ", day.vertical?.name, day.vertical.map { "\(Format.meters($0.value)) м" })
                tile("БОЛЬШЕ СПУСКОВ", day.runs?.name, day.runs.map { "\(Int($0.value))" })
            }
        }
    }

    private func tile(_ title: String, _ name: String?, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(Typo.overline)
                .foregroundStyle(Palette.textSecondary)
            Text(name ?? "—")
                .font(Typo.headline)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
            Text(value ?? " ")
                .font(Typo.title3)
                .foregroundStyle(Palette.accentText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Typo.overline)
                .foregroundStyle(Palette.textSecondary)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private func line(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Palette.accentText)
                .frame(width: 20)
            Text(title)
                .font(Typo.subheadline)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(detail)
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private func eventTitle(_ kind: String) -> String {
        switch kind {
        case "double": return "Двойной счёт"
        case "best": return "Быстрее себя"
        case "explore": return "Новая трасса"
        default: return "Охота на лидера"
        }
    }

    private func eventOutcome(_ event: Ceremony.EventResult) -> String {
        if event.kind == "double" { return "объём дважды" }
        if event.awards.isEmpty { return "никто" }
        return "+\(event.awards[0].points): " + event.awards.map(\.name).joined(separator: ", ")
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
