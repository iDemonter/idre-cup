import SwiftUI

/// «Тайные задания» вечером: сбор, «Чьё это задание?», раскрытие, итоги. Партия идёт на сервере, телефон — пульт.
/// Макеты: Figma, раздел 19 «Игры на вечер» (284:9944). Снимки экрана: `-missionsDemo lobby|guess|reveal|results`.
struct MissionsScreen: View {
    @EnvironmentObject private var session: Session
    @StateObject private var play: MissionsPlay
    let onClose: () -> Void

    @State private var asksToFinish = false
    @State private var asksDone = false
    /// Номер задания, которое предложено не засчитать: пока открыт вопрос, игра могла уйти дальше.
    @State private var rejected: Int?

    init(game: MissionsState, onClose: @escaping () -> Void) {
        _play = StateObject(wrappedValue: MissionsPlay(game))
        self.onClose = onClose
    }

    private var game: MissionsState { play.game }

    var body: some View {
        VStack(spacing: 0) {
            if play.isOffline {
                NoticeBanner(text: "Нет связи. Игра идёт дальше, вернёмся в неё, когда появится сеть.")
                    .padding(.top, Spacing.s)
            }
            content
        }
        .background(Palette.base.ignoresSafeArea())
        .animation(.snappy, value: game.stage)
        .task { await play.watch(session) }
        // Телефон лежит рядом и ждёт следующего задания: экран не гаснет.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: game.stage) { _, _ in
            play.failure = nil
            rejected = nil
        }
        .sensoryFeedback(.impact, trigger: game.stage)
        .confirmationDialog("Закончить игру для всех?", isPresented: $asksToFinish, titleVisibility: .visible) {
            Button("Закончить игру", role: .destructive) { run("finish") }
            Button("Играть дальше", role: .cancel) {}
        } message: {
            Text(game.phase == .lobby
                ? "Собрать игроков можно будет снова."
                : "Итоги посчитаем по показанным заданиям. Сыграть сегодня ещё раз будет нельзя.")
        }
        .alert("Задание выполнено?", isPresented: $asksDone) {
            Button("Выполнено") { Task { await play.markDone(session) } }
            Button("Ещё нет", role: .cancel) {}
        } message: {
            Text("Вернуть отметку нельзя. Об этом спросят при всех.")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch game.phase {
        case .lobby: lobbyPage
        case .guess: guessPage
        case .reveal: revealPage
        case .finished: resultsPage
        }
    }

    // MARK: - Сбор

    private var lobbyPage: some View {
        PartyPage {
            PartyTitle(overline: "Тайные задания", name: "Кто играет", closeLabel: "Свернуть игру", close: onClose)
            Text("Гости наводят камеру на код на телевизоре и играют в браузере. Приложение им не нужно.")
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
            VStack(alignment: .leading, spacing: Spacing.m) {
                overline("В игре \(game.players.count)")
                PartyPeopleGrid {
                    ForEach(game.players) { player in
                        PlayerChip(person: session.player(player.id, player.name), status: .inGame)
                    }
                }
                caption("Выполненных заданий: \(game.done ?? 0). Гости угадывают вместе со всеми, своего задания у них нет.")
            }
            .partyCard()
            mineCard
            if let page = game.tv.flatMap({ session.tvLink($0) }) {
                PartyShareRow(symbol: "tv", title: "Открыть на телевизоре", detail: "\(page.host ?? "")\(page.path)", link: page)
            }
            if let page = game.play.flatMap({ session.tvLink($0) }) {
                PartyShareRow(symbol: "link", title: "Ссылка для гостей", detail: "Нет телевизора — всё будет на телефонах", link: page)
            }
            failureText
        } actions: {
            if game.canManage == true {
                if let waitReason {
                    note(waitReason)
                }
                IdreButton(title: "Начать игру", size: .large) { run("start") }
                    .disabled(game.canStart != true || play.isBusy)
                Button {
                    asksToFinish = true
                } label: {
                    Text("Отменить игру")
                        .font(Typo.subheadline)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(minWidth: 120, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                note("Игру начинает \(game.host?.name ?? "админ кубка").")
            }
        }
    }

    /// Моё задание без текста: рядом уже сидят все. Отметить его можно до начала игры.
    private var mineCard: some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                overline("Ваше задание")
                Text(game.mine == nil ? "Сегодня его не было" : game.mine?.done == true ? "Выполнено" : "Не отмечено")
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                if game.mine == nil {
                    caption("Вы угадываете вместе со всеми.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if game.mine?.done == false {
                Button {
                    asksDone = true
                } label: {
                    Text("Выполнено")
                        .font(Typo.subheadline)
                        .foregroundStyle(Palette.accentText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(play.isBusy)
            }
        }
        .partyCard()
    }

    /// Почему ещё нельзя начать.
    private var waitReason: String? {
        guard game.canStart != true else { return nil }
        let least = game.minPlayers ?? 3
        if game.players.count < least { return "Чтобы начать, нужно игроков: \(least), вместе с гостями." }
        return "Чтобы начать, нужно хотя бы одно выполненное задание."
    }

    // MARK: - Задание

    private var guessPage: some View {
        PartyPage {
            roundHeader
            overline("Чьё это задание?")
            Text(game.text ?? "")
                .font(Typo.title1)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: Spacing.l) {
                ForEach(game.people ?? []) { person in
                    Button {
                        run("pick", ["round": game.round, "person": person.id])
                    } label: {
                        BluffOption(text: person.name, kind: person.id == game.picked ? .picked : .plain)
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(game.canPick == true)
                    .accessibilityAddTraits(person.id == game.picked ? .isSelected : [])
                }
            }
            failureText
        } actions: {
            note(game.canPick == true
                ? "Выбор можно поменять, пока идёт время. Вас и того, кто назван в задании, в списке нет."
                : "В этот раз выбирать не из кого: ждём остальных.")
        }
        .sensoryFeedback(.selection, trigger: game.picked)
    }

    private var revealPage: some View {
        PartyPage(fills: true) {
            roundHeader
            Spacer(minLength: 0)
            if let reveal = game.reveal {
                VStack(spacing: 14) {
                    AvatarView(person: session.player(reveal.author.id, reveal.author.name), size: 112)
                    Text(reveal.author.id == game.me?.id ? "Это вы" : "Это \(reveal.author.name)")
                        .font(Typo.largeTitle)
                        .foregroundStyle(Palette.textPrimary)
                    Text(game.text ?? "")
                        .font(Typo.body)
                        .foregroundStyle(Palette.textSecondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    overline("Догадались \(reveal.guessed.count) из \(reveal.voters)")
                    Text(reveal.guessed.isEmpty ? "Никто" : names(reveal.guessed))
                        .font(Typo.headline)
                        .foregroundStyle(Palette.textPrimary)
                }
                .partyCard()
            }
            failureText
            Spacer(minLength: 0)
        } actions: {
            if game.canManage == true {
                IdreButton(title: "Не засчитать", kind: .secondary, size: .large) { rejected = game.round }
                    .disabled(play.isBusy)
                    .confirmationDialog("Не засчитать задание?", isPresented: asksToReject, titleVisibility: .visible, presenting: rejected) { round in
                        Button("Не засчитать", role: .destructive) { step("reject", round: round) }
                        Button("Оставить", role: .cancel) {}
                    } message: { _ in
                        Text("Очки за него снимутся у всех, и оно уйдёт к невыполненным.")
                    }
            }
        }
    }

    private var asksToReject: Binding<Bool> {
        Binding(get: { rejected != nil }, set: { if !$0 { rejected = nil } })
    }

    /// «Вы и Света»: я — первым.
    private func names(_ people: [BluffState.Named]) -> String {
        let others = people.filter { $0.id != game.me?.id }.map(\.name)
        let all = (others.count < people.count ? ["Вы"] : []) + others
        guard all.count > 1, let last = all.last else { return all.first ?? "" }
        return all.dropLast().joined(separator: ", ") + " и " + last
    }

    private var roundHeader: some View {
        RoundHeader(step: "Задание \(game.round + 1) из \(game.rounds)", left: game.left, total: game.total, gain: game.gain?.points) {
            Menu {
                Button("Свернуть игру", systemImage: "chevron.down", action: onClose)
                if game.canManage == true {
                    Button(game.phase == .guess ? "Раскрыть сейчас" : "Дальше", systemImage: "forward.end") { step("next", round: game.round) }
                    Button("Закончить игру", systemImage: "xmark", role: .destructive) { asksToFinish = true }
                }
            } label: {
                PartyMenuLabel()
            }
            .accessibilityLabel("Меню игры")
        }
    }

    // MARK: - Итоги

    private var resultsPage: some View {
        PartyPage {
            PartyTitle(overline: "Тайные задания", name: "Итоги", closeLabel: "Закрыть", close: onClose)
            if let rows = game.results, !rows.isEmpty {
                resultsCard(rows)
            } else {
                HintBanner(text: "Игру закрыли до первого задания.")
            }
            if let failed = game.failed, !failed.isEmpty {
                failedCard(failed)
            }
        } actions: {
            IdreButton(title: "Готово", size: .large, action: onClose)
        }
    }

    private func resultsCard(_ rows: [BluffState.Result]) -> some View {
        let counted = game.counted == true
        return VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(rows) { row in
                PartyResultRow(
                    place: row.place,
                    name: row.guest ? "\(row.name), гость" : row.name,
                    score: row.score,
                    points: row.cupPoints,
                    showsPoints: counted,
                    isMe: row.id == game.me?.id
                )
            }
            caption(counted
                ? "Справа — очки в сегодняшний день кубка."
                : "Без очков в кубок: их дают, когда играют хотя бы двое из кубка.")
        }
        .partyCard()
    }

    private func failedCard(_ failed: [MissionsState.Failed]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            overline("Не выполнено")
            ForEach(Array(failed.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(item.text)
                        .font(Typo.headline)
                        .foregroundStyle(Palette.textPrimary)
                    Text("Задание: \(item.author.name)")
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .partyCard()
    }

    // MARK: - Мелочи и действия

    private func overline(_ text: String) -> some View {
        Text(text)
            .overlineStyle()
            .foregroundStyle(Palette.textSecondary)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(Typo.caption1)
            .foregroundStyle(Palette.textSecondary)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Typo.footnote)
            .foregroundStyle(Palette.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var failureText: some View {
        if let failure = play.failure {
            Text(failure)
                .font(Typo.caption1)
                .foregroundStyle(Palette.error)
        }
    }

    private func run(_ step: String, _ body: [String: Any] = [:]) {
        Task { await play.act(session, step, body) }
    }

    /// Номер задания и шаг уходят с запросом: опоздавшее нажатие не тронет следующее.
    private func step(_ name: String, round: Int) {
        run(name, ["round": round, "phase": game.phase.rawValue])
    }
}
