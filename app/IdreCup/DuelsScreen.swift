import SwiftUI

/// Вид дуэли. Названия совпадают с сервером (server/API.md, раздел «Дуэли»).
enum DuelKind: String, CaseIterable, Identifiable {
    case race
    case speed
    case endurance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .race: return "Гонка"
        case .speed: return "Скорость"
        case .endurance: return "Выносливость"
        }
    }

    var hint: String {
        switch self {
        case .race: return "Кто быстрее пройдёт выбранную трассу сверху донизу. Ехать вместе не обязательно: считается лучшее время каждого."
        case .speed: return "У кого выше максимальная скорость на спусках (держать 3 секунды)."
        case .endurance: return "Кто наберёт больше метров перепада на спусках."
        }
    }

    /// Сколько может длиться, минуты. Сервер присылает свой список; это запасной.
    var spans: [Int] {
        self == .speed ? [30, 60] : [60, 120]
    }
}

extension Duel {
    var isRunning: Bool { status == "active" || status == "counting" }
    var isPending: Bool { status == "pending" }
    var isOver: Bool { !isRunning && !isPending }

    func involves(_ id: String?) -> Bool {
        challenger.id == id || opponent.id == id
    }

    var title: String {
        switch kind {
        case "race": return trail.map { "Гонка · \(Format.trail($0.number)) \($0.name)" } ?? "Гонка"
        case "speed": return "Скорость"
        default: return "Выносливость"
        }
    }

    var rule: String {
        switch kind {
        case "race": return "Лучшее время на трассе за \(Duel.span(minutes))"
        case "speed": return "Максимальная скорость за \(Duel.span(minutes))"
        default: return "Больше метров спуска за \(Duel.span(minutes))"
        }
    }

    /// Результат словами: время, скорость или метры. Без результата прочерк.
    func text(_ value: Double?) -> String {
        guard let value else { return "—" }
        switch kind {
        case "race": return Format.lap(value)
        case "speed": return "\(Format.kmh(value)) км/ч"
        default: return "\(Format.meters(value)) м"
        }
    }

    /// Кто впереди сейчас или победил. nil при равенстве и когда результатов нет.
    var leader: String? {
        if let winner { return winner }
        guard isRunning || status == "finished" else { return nil }
        guard let mine = challenger.value else {
            return opponent.value == nil ? nil : opponent.id
        }
        guard let theirs = opponent.value else { return challenger.id }
        if mine == theirs { return nil }
        let challengerAhead = kind == "race" ? mine < theirs : mine > theirs
        return challengerAhead ? challenger.id : opponent.id
    }

    /// «30 минут», «1 час», «2 часа».
    static func span(_ minutes: Int) -> String {
        if minutes % 60 == 0 {
            let hours = minutes / 60
            return "\(hours) \(Format.plural(hours, "час", "часа", "часов"))"
        }
        return "\(minutes) \(Format.plural(minutes, "минуту", "минуты", "минут"))"
    }
}

/// «Дуэли»: вызовы один на один. Итог считает сервер по трекам обоих за время дуэли.
struct DuelsScreen: View {
    @EnvironmentObject private var session: Session
    @State private var reply: DuelsReply?
    @State private var didLoad = false
    /// Насколько часы сервера впереди часов телефона, секунды: по нему идёт отсчёт.
    @State private var clockOffset: Double = 0
    @State private var showsNew: Bool
    @State private var failure: String?

    init() {
        // Для снимков экрана: -newDuel YES.
        _showsNew = State(initialValue: UserDefaults.standard.bool(forKey: "newDuel"))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                content
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Palette.base.ignoresSafeArea())
        .refreshable {
            await load()
        }
        // Предложение 5: вызов приняли или дуэль выиграна — «успех».
        .sensoryFeedback(trigger: goodNews) { old, new in
            new.count == 2 && old.count == 2 && (new[0] > old[0] || new[1] > old[1]) ? .success : nil
        }
        // Экран может открыться раньше, чем сессия войдёт: со сменой состояния загрузка начинается заново, а не через 10 секунд.
        .task(id: session.phase) {
            // Пока экран открыт, дуэли обновляются сами.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .sheet(isPresented: $showsNew, onDismiss: reload) {
            NewDuelSheet(options: reply)
                .environmentObject(session)
                .preferredColorScheme(.dark)
        }
    }

    private func reload() {
        Task { await load() }
    }

    private func load() async {
        guard session.phase == .signedIn, session.cupIsOn else { return }
        let fresh = await session.duels()
        if let fresh {
            reply = fresh
            clockOffset = fresh.now - Date().timeIntervalSince1970
        }
        didLoad = true
    }

    private func bet(_ duel: Duel, on pick: String) async {
        let done = await session.bet(duel, on: pick)
        failure = done ? nil : session.problem
        session.problem = nil
        await load()
    }

    private func act(_ duel: Duel, _ action: String) async {
        let done = await session.answer(duel, action)
        failure = done ? nil : session.problem
        session.problem = nil
        await load()
    }

    // MARK: - Шапка и состояния

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("ОДИН НА ОДИН · СТАВКА \(reply?.stake ?? 5) ОЧКОВ")
                .font(Typo.overline)
                .foregroundStyle(Palette.textSecondary)
            Text("Дуэли")
                .font(Typo.largeTitle)
                .foregroundStyle(Palette.textPrimary)
        }
    }

    /// Сколько моих дуэлей идёт и сколько выиграно: рост любого числа — хорошая новость.
    private var goodNews: [Int] {
        let myID = session.me?.id
        let mine = (reply?.duels ?? []).filter { $0.involves(myID) }
        return [mine.filter(\.isRunning).count, mine.filter { $0.isOver && $0.winner == myID }.count]
    }

    @ViewBuilder
    private var content: some View {
        if session.phase != .signedIn {
            note("Дуэли идут внутри группы. Создайте группу или войдите по коду в разделе «Рейтинг».")
        } else if case .none(let next) = session.cupMoment {
            NoCupCard(text: "Дуэли идут только во время кубка. Между кубками копится зачёт сезона: он на вкладке «Рейтинг».", next: next)
        } else if let reply {
            if session.cupMoment == .watching {
                HintBanner(symbol: "eye.fill", text: "Вы не в составе этого кубка: дуэли видны, но вызывать и принимать вызовы могут только те, кто едет. Состав отмечает админ.")
            }
            board(reply)
        } else if didLoad {
            note("Не удалось загрузить дуэли: нет связи или сервер ещё не обновлён. Потяните экран вниз, чтобы попробовать снова.")
        } else {
            SkeletonList(rows: 3)
        }
    }

    @ViewBuilder
    private func board(_ reply: DuelsReply) -> some View {
        let myID = session.me?.id
        let incoming = reply.duels.filter { $0.isPending && $0.opponent.id == myID }
        let outgoing = reply.duels.filter { $0.isPending && $0.challenger.id == myID }
        let running = reply.duels.filter { $0.isRunning }
        let others = reply.duels.filter { $0.isPending && !$0.involves(myID) }
        let past = reply.duels.filter { $0.isOver }
        let isBusy = reply.duels.contains { !$0.isOver && $0.involves(myID) }

        if let failure {
            warning(failure)
        }
        ForEach(incoming) { duel in
            incomingCard(duel)
        }
        ForEach(running) { duel in
            runningCard(duel)
        }
        ForEach(outgoing) { duel in
            outgoingCard(duel)
        }
        if session.cupMoment == .watching {
            // Не в составе: вызвать на дуэль нельзя, кнопки нет.
            if reply.duels.isEmpty {
                note("Дуэлей в этом кубке пока нет.")
            }
        } else if reply.duels.isEmpty, reply.left > 0 {
            EmptyState(
                symbol: "flag.2.crossed.fill",
                title: "Дуэлей пока нет",
                text: session.isKid
                    ? "Вызовите кого-нибудь: кто наберёт больше метров перепада. Победитель забирает \(reply.stake) очков."
                    : "Бросьте вызов другу: гонка по трассе, скорость или выносливость. Победитель забирает \(reply.stake) очков.",
                button: "Вызвать на дуэль"
            ) { showsNew = true }
        } else {
            challengeButton(isBusy: isBusy, left: reply.left)
        }
        if !others.isEmpty {
            sectionTitle("ЖДУТ ОТВЕТА")
            ForEach(others) { duel in
                pastRow(duel)
            }
        }
        if !past.isEmpty {
            sectionTitle("ИСТОРИЯ")
            ForEach(past) { duel in
                pastRow(duel)
            }
        }
        Text("Победитель забирает \(reply.stake) очков у проигравшего. Отказаться может любой, это ничего не стоит. В день не больше трёх дуэлей и не больше одной с тем же соперником.")
            .font(Typo.caption2)
            .foregroundStyle(Palette.textSecondary.opacity(0.8))
            .padding(.top, 4)
    }

    // MARK: - Карточки

    private func incomingCard(_ duel: Duel) -> some View {
        card(highlight: true) {
            tag("ВЫЗОВ ВАМ")
            HStack(spacing: 12) {
                AvatarView(person: person(duel.challenger), size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(duel.challenger.name) вызывает вас")
                        .font(Typo.headline)
                        .foregroundStyle(Palette.textPrimary)
                    Text(duel.title)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.accentText)
                }
            }
            Text("\(duel.rule). Время пойдёт, как только примете. Проигравший отдаёт \(duel.stake) очков.\(deadline(duel))")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
            HStack(spacing: 10) {
                Button {
                    Task { await act(duel, "accept") }
                } label: {
                    actionLabel("Принять", filled: true)
                }
                .buttonStyle(.plain)
                Button {
                    Task { await act(duel, "decline") }
                } label: {
                    actionLabel("Отказаться", filled: false)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func outgoingCard(_ duel: Duel) -> some View {
        card(highlight: true) {
            tag("ВАШ ВЫЗОВ")
            HStack(spacing: 12) {
                AvatarView(person: person(duel.opponent), size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ждём ответа: \(duel.opponent.name)")
                        .font(Typo.headline)
                        .foregroundStyle(Palette.textPrimary)
                    Text(duel.title)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.accentText)
                }
            }
            Text("\(duel.rule).\(deadline(duel))")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
            Button {
                Task { await act(duel, "cancel") }
            } label: {
                actionLabel("Отозвать вызов", filled: false)
            }
            .buttonStyle(.plain)
        }
    }

    private func runningCard(_ duel: Duel) -> some View {
        card(highlight: duel.involves(session.me?.id)) {
            HStack {
                tag(duel.status == "counting" ? "СЧИТАЕМ ИТОГ" : "ИДЁТ")
                Spacer()
                if duel.status == "active", let end = duel.endsAt {
                    countdown(to: end)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(duel.title)
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                Text(duel.rule)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
            versus(duel)
            if duel.status == "counting" {
                Text("Время вышло. Ждём остаток треков с телефонов, обычно это пара минут.")
                    .font(Typo.caption2)
                    .foregroundStyle(Palette.textSecondary)
            }
            betsBlock(duel)
        }
    }

    /// Ставки зрителей внизу карточки дуэли.
    private func betsBlock(_ duel: Duel) -> some View {
        DuelBets(duel: duel, myID: session.me?.id, clockOffset: clockOffset, isWatching: session.cupMoment == .watching) { pick in
            Task { await bet(duel, on: pick) }
        }
    }

    private func versus(_ duel: Duel) -> some View {
        HStack(alignment: .top, spacing: 8) {
            side(duel, duel.challenger)
            Text("VS")
                .font(Typo.overline)
                .foregroundStyle(Palette.textSecondary)
                .padding(.top, 16)
            side(duel, duel.opponent)
        }
    }

    private func side(_ duel: Duel, _ who: Duel.Side) -> some View {
        let isAhead = duel.leader == who.id
        return VStack(spacing: 4) {
            AvatarView(person: person(who), size: 46)
            Text(who.name)
                .font(Typo.caption1)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
            Text(duel.text(who.value))
                .font(Typo.headline)
                .foregroundStyle(isAhead ? Palette.accentText : Palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private func countdown(to end: Double) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text("осталось \(Format.duration(max(end - context.date.timeIntervalSince1970 - clockOffset, 0)))")
                .font(Typo.caption1)
                .monospacedDigit()
                .foregroundStyle(Palette.accentText)
        }
    }

    private func pastRow(_ duel: Duel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(duel.challenger.name) — \(duel.opponent.name)")
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(outcome(duel))
                    .font(Typo.caption1)
                    .foregroundStyle(duel.winner == nil ? Palette.textSecondary : Palette.accentText)
                    .lineLimit(1)
            }
            Text(pastDetail(duel))
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            betsBlock(duel)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private func outcome(_ duel: Duel) -> String {
        switch duel.status {
        case "finished":
            guard let winner = duel.winner else { return "ничья" }
            let name = winner == duel.challenger.id ? duel.challenger.name : duel.opponent.name
            return "\(name) +\(duel.stake)"
        case "declined": return "отказ"
        case "cancelled": return "вызов отозван"
        case "expired": return "без ответа"
        default: return "ждёт ответа"
        }
    }

    private func pastDetail(_ duel: Duel) -> String {
        var parts = [duel.title]
        if duel.status == "finished" {
            parts.append("\(duel.text(duel.challenger.value)) : \(duel.text(duel.opponent.value))")
        } else {
            parts.append(Duel.span(duel.minutes))
        }
        parts.append(Format.clock(Date(timeIntervalSince1970: (duel.startsAt ?? duel.createdAt) - clockOffset)))
        return parts.joined(separator: " · ")
    }

    private func challengeButton(isBusy: Bool, left: Int) -> some View {
        let isOpen = !isBusy && left > 0
        return VStack(spacing: 6) {
            Button {
                failure = nil
                showsNew = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "flag.checkered.2.crossed")
                    Text("Вызвать на дуэль")
                }
            }
            .buttonStyle(IdreButtonStyle())
            .disabled(!isOpen)
            Text(buttonHint(isBusy: isBusy, left: left))
                .font(Typo.caption2)
                .foregroundStyle(Palette.textSecondary)
        }
    }

    private func buttonHint(isBusy: Bool, left: Int) -> String {
        if isBusy { return "Новый вызов можно бросить, когда закончится текущая дуэль" }
        if left <= 0 { return "На сегодня дуэли закончились" }
        return "Сегодня осталось: \(left) \(Format.plural(left, "дуэль", "дуэли", "дуэлей"))"
    }

    // MARK: - Мелочи

    private func person(_ who: Duel.Side) -> Person {
        session.people.first { $0.id == who.id } ?? Person(id: who.id, name: who.name, isAdmin: false, avatar: nil)
    }

    /// « Ответить до 14:35.» для вызова, который ещё ждёт ответа.
    private func deadline(_ duel: Duel) -> String {
        guard let answerBy = duel.answerBy else { return "" }
        return " Ответить до \(Format.clock(Date(timeIntervalSince1970: answerBy - clockOffset)))."
    }

    private func card<Content: View>(highlight: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .stroke(Palette.accent.opacity(highlight ? 0.7 : 0), lineWidth: 1.5)
        )
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(Typo.overline)
            .foregroundStyle(Palette.onAccent)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Palette.accent, in: Capsule())
    }

    private func actionLabel(_ text: String, filled: Bool) -> some View {
        Text(text)
            .font(Typo.subheadline)
            .foregroundStyle(filled ? Palette.onAccent : Palette.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(filled ? Palette.accent : Palette.raised, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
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

    private func warning(_ text: String) -> some View {
        Text(text)
            .font(Typo.caption1)
            .foregroundStyle(Palette.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Palette.errorSoft, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }
}

/// Ставки зрителей на дуэль (Figma DuelBets 91:571): остальные участники ставят очко на одного из двоих.
/// Открыто — две кнопки с числом ставок; участникам дуэли и после закрытия — только счёт; после итога — кто сколько выиграл.
struct DuelBets: View {
    let duel: Duel
    let myID: String?
    /// Насколько часы сервера впереди часов телефона, секунды.
    let clockOffset: Double
    /// Участнику группы вне состава кубка сервер ставку не принимает: ему виден только счёт.
    var isWatching = false
    let bet: (String) -> Void

    var body: some View {
        if let bets = duel.bets, canBet(bets) || !bets.list.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Rectangle()
                    .fill(Palette.border)
                    .frame(height: 1)
                HStack(alignment: .firstTextBaseline) {
                    Text(duel.status == "finished" ? "Ставки зрителей" : "Ставки зрителей · \(bets.stake) очко")
                        .overlineStyle()
                        .foregroundStyle(Palette.textSecondary)
                    Spacer(minLength: Spacing.s)
                    if let status = status(bets) {
                        Text(status)
                            .font(Typo.caption1)
                            .foregroundStyle(bets.open ? Palette.accentText : Palette.textTertiary)
                    }
                }
                if canBet(bets) {
                    HStack(spacing: Spacing.s) {
                        pickButton(duel.challenger, count: bets.challenger, mine: bets.mine)
                        pickButton(duel.opponent, count: bets.opponent, mine: bets.mine)
                    }
                    if let mine = bets.mine {
                        Text("Ваша ставка: \(name(mine)). Поменять можно, пока идёт приём.")
                            .font(Typo.caption1)
                            .foregroundStyle(Palette.textSecondary)
                    }
                } else if duel.status == "finished" {
                    Text(results(bets))
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.textPrimary)
                } else {
                    Text(score(bets))
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.textPrimary)
                }
            }
            .padding(.top, Spacing.xs)
        }
    }

    /// Ставить может только зритель и только пока приём открыт.
    private func canBet(_ bets: Duel.Bets) -> Bool {
        bets.open && !isWatching && !duel.involves(myID)
    }

    private func name(_ id: String) -> String {
        id == duel.challenger.id ? duel.challenger.name : duel.opponent.name
    }

    private func status(_ bets: Duel.Bets) -> String? {
        if bets.open, let closes = bets.closesAt {
            return "приём до \(Format.clock(Date(timeIntervalSince1970: closes - clockOffset)))"
        }
        return duel.status == "finished" ? nil : "приём закрыт"
    }

    /// «Анна 1 · Макс 0 · ваша ставка: Анна».
    private func score(_ bets: Duel.Bets) -> String {
        var parts = ["\(duel.challenger.name) \(bets.challenger)", "\(duel.opponent.name) \(bets.opponent)"]
        if let mine = bets.mine { parts.append("ваша ставка: \(name(mine))") }
        return parts.joined(separator: " · ")
    }

    /// «Анна +1 · Юля −1»; при ничьей ставки вернулись.
    private func results(_ bets: Duel.Bets) -> String {
        if duel.winner == nil { return "Ничья: ставки вернулись" }
        return bets.list.map { entry in
            let points = entry.points ?? 0
            return "\(entry.name) \(points < 0 ? "−\(-points)" : "+\(points)")"
        }.joined(separator: " · ")
    }

    private func pickButton(_ side: Duel.Side, count: Int, mine: String?) -> some View {
        let isMine = mine == side.id
        return Button {
            bet(side.id)
        } label: {
            HStack(spacing: Spacing.xs) {
                if isMine {
                    Image(systemName: "checkmark.circle.fill")
                }
                Text(side.name)
                    .lineLimit(1)
                Text("· \(count)")
                    .foregroundStyle(Palette.textSecondary)
            }
            .font(Typo.subheadline)
            .foregroundStyle(isMine ? Palette.accentText : Palette.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isMine ? Palette.accentSoft : Palette.raised, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .stroke(Palette.accent.opacity(isMine ? 1 : 0), lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Поставить на \(side.name), ставок \(count)")
    }
}

/// Новый вызов: соперник, вид дуэли, трасса для гонки и время.
private struct NewDuelSheet: View {
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    let options: DuelsReply?

    @State private var opponent: Person?
    @State private var kind = DuelKind.race
    @State private var trail = 0
    @State private var minutes = 60
    @State private var trails: [CrownRow] = []
    @State private var failure: String?
    @State private var isSending = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Новая дуэль")
                    .font(Typo.title1)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.top, 8)
                group("СОПЕРНИК") {
                    opponents
                }
                group("ВИД") {
                    if kinds.count > 1 {
                        Picker("", selection: $kind) {
                            ForEach(kinds) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                    } else {
                        Text(kind.title)
                            .font(Typo.headline)
                            .foregroundStyle(Palette.textPrimary)
                    }
                    Text(kind.hint)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                }
                if kind == .race {
                    group("ТРАССА") {
                        trailPicker
                    }
                }
                group("ВРЕМЯ") {
                    Picker("", selection: $minutes) {
                        ForEach(spans(kind), id: \.self) { value in
                            Text(Duel.span(value)).tag(value)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Время пойдёт, когда соперник примет вызов. На ответ у него \(options?.answerMinutes ?? 30) минут.")
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                }
                if let failure {
                    Text(failure)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Palette.errorSoft, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                }
                sendButton
                Text("Победитель забирает \(options?.stake ?? 5) очков у проигравшего. Отказ ничего не стоит.")
                    .font(Typo.caption2)
                    .foregroundStyle(Palette.textSecondary.opacity(0.8))
            }
            .padding(20)
        }
        .background(Palette.base.ignoresSafeArea())
        .onChange(of: opponent?.id) { _, _ in
            if !kinds.contains(kind) { kind = .endurance }
        }
        .task {
            if !kinds.contains(kind) { kind = .endurance }
            minutes = spans(kind).first ?? 60
            // Список трасс приходит с сервера; при плохой связи пробуем снова, пока лист открыт.
            while trails.isEmpty && !Task.isCancelled {
                if let reply = await session.crowns() {
                    trails = reply.trails
                    if trail == 0 {
                        trail = reply.trails.first?.number ?? 0
                    }
                } else {
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
        .onChange(of: kind) { _, fresh in
            minutes = spans(fresh).first ?? 60
        }
    }

    /// С ребёнком — только «Выносливость»: гонка и скорость подталкивали бы его ехать быстрее.
    private var kinds: [DuelKind] {
        session.isKid || opponent?.isKid == true ? [.endurance] : DuelKind.allCases
    }

    private func spans(_ kind: DuelKind) -> [Int] {
        options?.minutes[kind.rawValue] ?? kind.spans
    }

    private var canSend: Bool {
        opponent != nil && !isSending && (kind != .race || trail > 0)
    }

    private func send() async {
        guard let opponent else { return }
        isSending = true
        let done = await session.challenge(opponent, kind: kind.rawValue, trail: kind == .race ? trail : nil, minutes: minutes)
        isSending = false
        if done {
            dismiss()
        } else {
            failure = session.problem ?? "Не получилось отправить вызов"
            session.problem = nil
        }
    }

    @ViewBuilder
    private var opponents: some View {
        // На сервере с группами `people` — вся группа, а вызвать можно только того, кто в составе кубка.
        let lineup = session.group?.cup?.members
        let others = session.people.filter { $0.id != session.me?.id && (lineup?.contains($0.id) ?? true) }
        if others.isEmpty {
            Text("В кубке пока никого, кроме вас. Позовите друзей кодом из профиля.")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(others) { person in
                        opponentButton(person)
                    }
                }
            }
        }
    }

    private func opponentButton(_ person: Person) -> some View {
        let isPicked = person.id == opponent?.id
        return Button {
            opponent = person
        } label: {
            VStack(spacing: 6) {
                AvatarView(person: person, size: 52)
                Text(person.name)
                    .font(Typo.caption1)
                    .foregroundStyle(isPicked ? Palette.accentText : Palette.textPrimary)
                    .lineLimit(1)
            }
            .frame(width: 78)
            .padding(.vertical, 10)
            .background(isPicked ? Palette.accentSoft : Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .stroke(Palette.accent.opacity(isPicked ? 1 : 0), lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var trailPicker: some View {
        if trails.isEmpty {
            Text("Список трасс загружается…")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
        } else {
            Picker("Трасса", selection: $trail) {
                ForEach(trails) { row in
                    Text("\(Format.trail(row.number)) · \(row.name)").tag(row.number)
                }
            }
            .pickerStyle(.menu)
            .tint(Palette.accent)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
    }

    private var sendButton: some View {
        Button {
            Task { await send() }
        } label: {
            Text(opponent.map { "Вызвать: \($0.name)" } ?? "Выберите соперника")
        }
        .buttonStyle(IdreButtonStyle())
        .disabled(!canSend)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Typo.overline)
                .foregroundStyle(Palette.textSecondary)
            content()
        }
    }
}
