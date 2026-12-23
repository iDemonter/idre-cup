import SwiftUI

/// «Блеф» на телефоне: от правды о себе до итогов. Партия идёт на сервере, телефон — пульт; телевизор не обязателен.
/// Макеты: Figma, раздел 19 «Игры на вечер» (284:9944). Снимки экрана: `-bluffDemo truth|lobby|lie|hero|pick|reveal|results`.
struct BluffScreen: View {
    @EnvironmentObject private var session: Session
    @StateObject private var play: BluffPlay
    let onClose: () -> Void

    /// Набранный ответ. Отказ сервера («слишком близко к правде») его не стирает.
    @State private var text = ""
    /// Человек переписывает уже отправленный ответ.
    @State private var isEditing = false
    @State private var asksToFinish = false

    init(game: BluffState, onClose: @escaping () -> Void) {
        _play = StateObject(wrappedValue: BluffPlay(game))
        self.onClose = onClose
    }

    private var game: BluffState { play.game }

    var body: some View {
        VStack(spacing: 0) {
            if play.isOffline {
                NoticeBanner(text: "Нет связи. Игра идёт дальше, вернёмся в неё, когда появится сеть.")
                    .padding(.top, Spacing.s)
            }
            content
        }
        .background(Palette.base.ignoresSafeArea())
        .animation(.snappy, value: game.step)
        .task { await play.watch(session) }
        // Телефон лежит рядом и ждёт своего вопроса: экран не гаснет.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: game.stage) { _, _ in
            text = ""
            isEditing = false
            play.failure = nil
        }
        .onChange(of: text) { _, value in
            let limit = game.answerLength ?? 60
            if value.count > limit { text = String(value.prefix(limit)) }
        }
        .sensoryFeedback(.impact, trigger: game.stage)
        .confirmationDialog("Закончить игру для всех?", isPresented: $asksToFinish, titleVisibility: .visible) {
            Button("Закончить игру", role: .destructive) { run("finish") }
            Button("Играть дальше", role: .cancel) {}
        } message: {
            Text("Итоги посчитаем по сыгранным вопросам.")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch game.phase {
        case .lobby:
            if let mine = game.mine, isEditing || (mine.truth == nil && !mine.skipped) {
                truthPage(mine)
            } else {
                lobbyPage
            }
        case .lie:
            if game.isHero { heroPage("Сейчас врут про вас") } else { liePage }
        case .pick:
            if game.isHero { heroPage("Сейчас ищут вашу правду") } else { pickPage }
        case .reveal:
            revealPage
        case .finished:
            resultsPage
        }
    }

    // MARK: - Перед игрой

    private func truthPage(_ mine: BluffState.Mine) -> some View {
        let fromDay = mine.source == "day"
        return page {
            title("Блеф · только для вас", fromDay ? "Как было?" : "Как на самом деле?", closeLabel: "Без вопроса про меня") {
                // Крестик — отказ от вопроса. Если ответ уже есть, просто возвращаемся к сбору.
                if isEditing {
                    isEditing = false
                } else {
                    run("truth", ["skip": true])
                }
            }
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(fromDay ? "Из вашего дня" : "О вас")
                    .overlineStyle()
                    .foregroundStyle(Palette.accentText)
                Text(mine.question)
                    .font(Typo.title3)
                    .foregroundStyle(Palette.textPrimary)
            }
            .partyCard()
            answerField("Правда") { sendTruth() }
            Text("Остальные увидят: «\(mine.shown)» Ответьте так, как ответили бы про другого человека: ложь будет такой же.")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
            HintBanner(text: fromDay
                ? "Пока вы не ответите, об этом никто не узнает. Правду откроют в конце вопроса."
                : "Пока вы не ответите, вопроса про вас не будет. Правду откроют в конце вопроса.")
        } actions: {
            IdreButton(title: "Готово", size: .large) { sendTruth() }
                .disabled(!canSend)
            if mine.more {
                IdreButton(title: "Другой вопрос", kind: .secondary, size: .large) { askAnother() }
                    .disabled(play.isBusy)
            }
        }
    }

    private var lobbyPage: some View {
        page {
            title("Блеф", "Кто играет", closeLabel: "Свернуть игру", close: onClose)
            Text("Гости наводят камеру на код на телевизоре и играют в браузере. Приложение им не нужно.")
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
            playersCard("Готовы \(game.players.filter { $0.ready }.count) из \(game.players.count)", game.players)
            if let mine = game.mine {
                ownAnswer("Ваша правда", mine.truth ?? "Вопроса про вас не будет", edit: mine.truth == nil ? "Ответить" : "Изменить") {
                    text = mine.truth ?? ""
                    isEditing = true
                }
            }
            if let page = address(game.tv) {
                shareRow("tv", "Открыть на телевизоре", "\(page.host ?? "")\(page.path)", page)
            }
            if let page = address(game.play) {
                shareRow("link", "Ссылка для гостей", "Нет телевизора — всё будет на телефонах", page)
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

    /// Почему ещё нельзя начать.
    private var waitReason: String? {
        guard game.canStart != true else { return nil }
        let least = game.minPlayers ?? 3
        if game.players.count < least { return "Чтобы начать, нужно игроков: \(least), вместе с гостями." }
        return "Чтобы начать, нужна хотя бы одна правда о себе."
    }

    // MARK: - Вопрос

    private var liePage: some View {
        page {
            roundHeader
            questionBlock("Вопрос: \(game.question?.heroName ?? "")")
            if let lie = game.lie, !isEditing {
                ownAnswer("Ваша ложь", lie, edit: "Изменить") {
                    text = lie
                    isEditing = true
                }
            } else {
                answerField("Ваша ложь") { sendLie() }
                Text("Пишите так, чтобы поверили. За каждого обманутого — очко.")
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                IdreButton(title: "Отправить", size: .large) { sendLie() }
                    .disabled(!canSend)
            }
            answeredCard
        } actions: {
            EmptyView()
        }
    }

    private var pickPage: some View {
        page {
            roundHeader
            questionBlock("Где правда?")
            VStack(spacing: 10) {
                ForEach(game.options ?? []) { option in
                    Button {
                        run("pick", ["round": game.round, "option": option.id])
                    } label: {
                        BluffOption(text: option.text, caption: option.own ? "Ваш ответ" : nil, kind: kind(option))
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(!option.own && game.canPick == true)
                    .accessibilityAddTraits(option.id == game.picked ? .isSelected : [])
                }
            }
            failureText
            answeredCard
        } actions: {
            note(game.canPick == true ? "Выбор можно поменять, пока идёт время." : "В этот раз выбирать не из чего: ждём остальных.")
        }
        .sensoryFeedback(.selection, trigger: game.picked)
    }

    private func kind(_ option: BluffState.Option) -> BluffOption.Kind {
        if option.own { return .own }
        return option.id == game.picked ? .picked : .plain
    }

    /// Вопрос про меня: правду знаю только я, остаётся держать лицо.
    private func heroPage(_ headline: String) -> some View {
        page {
            roundHeader
            VStack(spacing: Spacing.m) {
                avatar(game.me?.id, game.me?.name, size: 112)
                    .padding(.top, Spacing.xl)
                Text(headline)
                    .font(Typo.title2)
                    .foregroundStyle(Palette.textPrimary)
                Text("Не подсказывайте и держите лицо.")
                    .font(Typo.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(game.question?.text ?? "")
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
                Text("Ваша правда")
                    .overlineStyle()
                    .foregroundStyle(Palette.textSecondary)
                Text(game.truth ?? "")
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
            }
            .partyCard()
            answeredCard
        } actions: {
            note("Очко за каждого, кто не найдёт правду, но не больше трёх.")
        }
    }

    private var revealPage: some View {
        page {
            roundHeader
            questionBlock(revealTitle)
            VStack(spacing: 10) {
                ForEach(game.reveal?.items ?? []) { item in
                    BluffOption(text: item.text, caption: caption(item), kind: item.truth ? .truth : .lie)
                        .accessibilityElement(children: .combine)
                }
            }
        } actions: {
            if game.canManage == true {
                IdreButton(title: "Дальше", kind: .secondary, size: .large) { next() }
                    .disabled(play.isBusy)
            }
        }
    }

    private var revealTitle: String {
        guard game.reveal?.last == true else { return "Раскрываем" }
        if game.isHero { return "Вопрос был про вас" }
        return game.gain?.found == true ? "Вы нашли правду" : "Правда открыта"
    }

    private func caption(_ item: BluffState.Item) -> String {
        let names = item.believers.map { $0.id == game.me?.id ? "вы" : $0.name }.joined(separator: ", ")
        if item.truth {
            return names.isEmpty ? "Правда · не нашёл никто" : "Правда · нашли: \(names)"
        }
        let isMine = item.authors.contains { $0.id == game.me?.id }
        let author = isMine ? "Ваша ложь" : "Ложь · " + item.authors.map { $0.name }.joined(separator: ", ")
        return names.isEmpty ? "\(author) · не поверил никто" : "\(author) · поверили: \(names)"
    }

    // MARK: - Итоги

    private var resultsPage: some View {
        page {
            title(game.rounds > 0 ? "Блеф · вопросов: \(game.rounds)" : "Блеф", "Итоги", closeLabel: "Закрыть", close: onClose)
            if let rows = game.results, !rows.isEmpty {
                resultsCard(rows)
            } else {
                HintBanner(text: "Игру закрыли до первого вопроса.")
            }
            if let best = game.bestLie {
                bestLieCard(best)
            }
            failureText
        } actions: {
            IdreButton(title: game.next == nil ? "Ещё раз" : "Войти в следующую игру", size: .large) {
                Task { await play.again(session) }
            }
            .disabled(play.isBusy)
            IdreButton(title: "Закончить", kind: .secondary, size: .large, action: onClose)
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
            Text(counted
                ? "Справа — очки в сегодняшний день кубка."
                : "Без очков в кубок: их даёт первая за день партия, где играют хотя бы двое из кубка.")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
        }
        .partyCard()
    }

    private func bestLieCard(_ best: BluffState.BestLie) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("Лучшая ложь вечера")
                .overlineStyle()
                .foregroundStyle(Palette.accentText)
            Text("«\(best.text)»")
                .font(Typo.title3)
                .foregroundStyle(Palette.textPrimary)
            Text("\(best.authors.joined(separator: ", ")), поверили: \(best.count)")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
        }
        .partyCard()
    }

    // MARK: - Общие части

    /// Экран игры: содержимое прокручивается, кнопки всегда под рукой.
    private func page<Content: View, Actions: View>(
        @ViewBuilder _ content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                content()
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.m)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Spacing.m) {
                actions()
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.s)
            .background(Palette.base)
        }
    }

    private func title(_ overline: String, _ name: String, closeLabel: String, close: @escaping () -> Void) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(overline)
                    .overlineStyle()
                    .foregroundStyle(Palette.textSecondary)
                Text(name)
                    .font(Typo.largeTitle)
                    .foregroundStyle(Palette.textPrimary)
            }
            Spacer(minLength: Spacing.s)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(Palette.raised, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(play.isBusy)
            .accessibilityLabel(closeLabel)
        }
    }

    private var roundHeader: some View {
        RoundHeader(step: "Блеф · вопрос \(game.round + 1) из \(game.rounds)", left: game.left, total: game.total, gain: game.gain?.points) {
            Menu {
                Button("Свернуть игру", systemImage: "chevron.down", action: onClose)
                if game.canManage == true {
                    if game.phase != .reveal {
                        Button("Пропустить вопрос", systemImage: "forward.end") { next() }
                    }
                    Button("Закончить игру", systemImage: "xmark", role: .destructive) { asksToFinish = true }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Меню игры")
        }
    }

    /// Чей вопрос и о чём он.
    private func questionBlock(_ overline: String) -> some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            avatar(game.question?.hero, game.question?.heroName, size: 56)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(overline)
                    .overlineStyle()
                    .foregroundStyle(Palette.textSecondary)
                Text(game.question?.text ?? "")
                    .font(Typo.title3)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func answerField(_ prompt: String, submit: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            FieldView(prompt: prompt, text: $text, isHighlighted: true)
                .submitLabel(.send)
                .onSubmit(submit)
            failureText
        }
    }

    /// Уже отправленный ответ, его можно переписать.
    private func ownAnswer(_ overline: String, _ value: String, edit: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(overline)
                    .overlineStyle()
                    .foregroundStyle(Palette.textSecondary)
                Text(value)
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: action) {
                Text(edit)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.accentText)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .partyCard()
    }

    private var answeredCard: some View {
        let list = game.answering
        return playersCard("Ответили \(list.filter { $0.ready }.count) из \(list.count)", list)
    }

    private func playersCard(_ overline: String, _ players: [BluffState.Player]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(overline)
                .overlineStyle()
                .foregroundStyle(Palette.textSecondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: Spacing.s)], spacing: Spacing.m) {
                ForEach(players) { player in
                    PlayerChip(person: person(player.id, player.name), isReady: player.ready)
                }
            }
        }
        .partyCard()
    }

    private func shareRow(_ symbol: String, _ title: String, _ detail: String, _ link: URL) -> some View {
        ShareLink(item: link) {
            HStack(spacing: Spacing.m) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.accentText)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Typo.subheadline)
                        .foregroundStyle(Palette.textPrimary)
                    Text(detail)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
            }
            .partyCard()
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var failureText: some View {
        if let failure = play.failure {
            Text(failure)
                .font(Typo.caption1)
                .foregroundStyle(Palette.error)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Typo.caption1)
            .foregroundStyle(Palette.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func avatar(_ id: String?, _ name: String?, size: CGFloat) -> some View {
        if let id, let name {
            AvatarView(person: person(id, name), size: size)
        }
    }

    /// Участник кубка — со своей картинкой и цветом; гость — только имя.
    private func person(_ id: String, _ name: String) -> Person {
        session.people.first { $0.id == id } ?? Person(id: id, name: name, isAdmin: false, avatar: nil)
    }

    private func address(_ path: String?) -> URL? {
        guard let path else { return nil }
        return session.tvLink(path)
    }

    // MARK: - Действия

    private var answer: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { !answer.isEmpty && !play.isBusy }

    private func run(_ step: String, _ body: [String: Any] = [:]) {
        Task { await play.act(session, step, body) }
    }

    /// Номер вопроса и шаг уходят с запросом: второе нажатие не пролистнёт следующий.
    private func next() {
        run("next", ["round": game.round, "phase": game.phase.rawValue])
    }

    private func askAnother() {
        Task {
            if await play.act(session, "truth", ["another": true]) {
                text = ""
                isEditing = false
            }
        }
    }

    private func sendTruth() {
        guard canSend else { return }
        Task {
            if await play.act(session, "truth", ["text": answer]) { isEditing = false }
        }
    }

    private func sendLie() {
        guard canSend else { return }
        Task {
            if await play.act(session, "lie", ["round": game.round, "text": answer]) { isEditing = false }
        }
    }
}
