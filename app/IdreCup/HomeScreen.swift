import SwiftUI
import UIKit

/// «Главная»: на курорте — запись и день на склоне (бывший «Мой день»), дома — свой сезон, кубок и группа.
/// Место одно, содержание зависит от того, где человек. Правила — docs/spec-additions-home-2026-12.md,
/// макеты — Figma, раздел 18 (255:9547) и экран 04.
struct HomeScreen: View {
    @EnvironmentObject private var tracker: Tracker
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var guide: ResortGuide
    @ObservedObject private var link = PhoneLink.shared
    @ObservedObject var feed: HomeFeed
    @Environment(\.scenePhase) private var scenePhase
    /// Показать демо-день (трек строит RootView: ему известны трассы и рельеф).
    let startDemo: () -> Void
    /// Открыть карту на этом месте: сбор лыжной школы, место события. Без имени — где человек сейчас.
    let showOnMap: (String?) -> Void
    /// Строка кубка или зачёта: открыть «Рейтинг».
    let showRating: () -> Void

    /// Лист профиля и экраны, открытые в нём сразу: «Мои сезоны», день, кубок.
    private struct ProfileStart: Identifiable {
        let id = UUID()
        let path: [ProfileScreen.Route]
    }

    /// Тайное задание на сегодня.
    @StateObject private var mission = MissionDay()
    @State private var profile: ProfileStart?
    /// Лист «Новая группа»: войти по коду или создать.
    @State private var newGroupWay: NewGroupScreen.Way?
    /// Лист «День на курорте» и куда уйти, когда он закроется.
    @State private var resortDay: ResortDayStart?
    @State private var afterResortDay: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if isAtResort {
                    resort
                } else {
                    home
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.s)
            .padding(.bottom, Spacing.xl)
        }
        .background(Palette.base.ignoresSafeArea())
        .sheet(item: $profile) { start in
            ProfileScreen(start: start.path)
                .environmentObject(session)
                .preferredColorScheme(.dark)
        }
        .sheet(item: $newGroupWay) { way in
            NewGroupScreen(way: way, back: nil, onClose: { newGroupWay = nil }, onDone: { newGroupWay = nil })
                .environmentObject(session)
                .preferredColorScheme(.dark)
        }
        .sheet(item: $resortDay, onDismiss: leaveResortDay) { start in
            ResortDaySheet(start: start) { name in
                afterResortDay = { showOnMap(name) }
                resortDay = nil
            }
            .environmentObject(session)
            .environmentObject(guide)
            .environmentObject(tracker)
            .preferredColorScheme(.dark)
        }
        .onAppear(perform: showAskedResortDay)
        .task(id: session.phase == .signedIn) {
            while !Task.isCancelled && session.phase == .signedIn {
                await feed.loadTrails(session)
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .task(id: conditionsKey) {
            // Условия на курорте нужны и без группы: хватает профиля.
            // Меняются они медленно: раз в 5 минут хватает (сервер сам ходит на сайты не чаще раза в 10 минут).
            while !Task.isCancelled && session.hasProfile {
                await feed.loadConditions(session, tracker: tracker)
                try? await Task.sleep(for: .seconds(300))
            }
        }
        .task(id: personalKey) {
            while !Task.isCancelled && session.hasProfile {
                await feed.loadPersonal(session)
                try? await Task.sleep(for: .seconds(300))
            }
        }
        .task(id: groupKey) {
            // Начался ли кубок и что нового в группе. В фоне (запись идёт в кармане) это не нужно.
            while !Task.isCancelled && session.hasProfile && scenePhase == .active {
                await feed.refresh(session)
                await feed.loadStandings(session)
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .task(id: missionKey) {
            // Задания приходят в 8:00. В фоне карточка всё равно запечатана.
            while !Task.isCancelled && scenePhase == .active {
                await mission.load(session)
                try? await Task.sleep(for: .seconds(120))
            }
        }
        .onChange(of: tracker.isRecording) { _, _ in
            feed.updateClosing(tracker)
        }
    }

    // MARK: - Когда перечитывать

    /// Условия перечитываются сразу, как только стало известно место или телефон переехал: клетка — несколько километров.
    private var conditionsKey: String {
        let spot = tracker.here.map { "\(Int(($0.latitude * 20).rounded())):\(Int(($0.longitude * 20).rounded()))" } ?? "—"
        return "\(session.hasProfile)|\(spot)"
    }

    private var personalKey: String {
        "\(session.hasProfile)|\(session.profile?.id ?? session.me?.id ?? "—")"
    }

    /// Вместе с группой меняется и таблица кубка.
    private var groupKey: String {
        "\(session.hasProfile)|\(scenePhase == .active)|\(session.group?.id ?? "—")"
    }

    private var missionKey: String {
        "\(session.phase == .signedIn && session.cupIsOn)|\(scenePhase == .active)|\(session.me?.id ?? "—")"
    }

    /// Тайное задание — сразу под записью. Вечером, когда игра началась, карточки уже нет.
    @ViewBuilder
    private var missionCard: some View {
        if let today = mission.mission, !today.closed {
            MissionCard(day: mission, mission: today)
        }
    }

    // MARK: - Где человек

    /// На курорте: идёт запись, сегодня уже катались или телефон рядом с курортом. Иначе — дома.
    private var isAtResort: Bool {
        isActive || hasDay || tracker.isDemo || feed.isNearResort(tracker)
    }

    /// Новичок — ни группы, ни одного дня за все сезоны. Пока сервер этого не подтвердил, так не считаем.
    private var isNewcomer: Bool {
        session.phase == .profileOnly && !hasDay && feed.personal.value?.isEmpty == true
    }

    // MARK: - На курорте

    @ViewBuilder
    private var resort: some View {
        if tracker.isDenied {
            // Без геопозиции записи не будет: об этом первым делом.
            deniedNote
        }
        if tracker.isDemo {
            demoBanner
        }
        if tracker.isDemo, !isActive {
            bigButton("Вернуться к своему дню", symbol: "arrow.uturn.backward", filled: false) { tracker.leaveDemo() }
            DayHero(state: .off, stats: tracker.stats)
        } else if isActive {
            // На склоне: запись, что сейчас и последний спуск, потом итоги. Погода — полосой ниже.
            RecordBar(tracker: tracker)
            missionCard
            alwaysNote
            // Лыжная школа детей: когда забрать — важнее последнего спуска.
            schoolCard
            RideCard(tracker: tracker)
            if hasDay {
                DayHero(state: tracker.isRecording ? .recording : .paused, stats: tracker.stats)
            }
            soonRow
            groupLine
            if let conditions = feed.conditions {
                ConditionsStrip(conditions: conditions)
            }
        } else if hasDay {
            // День накатан: весь итог на одном экране.
            DayHero(state: .off, stats: tracker.stats)
            IdreButton(title: "Продолжить запись", symbol: "record.circle", kind: .secondary) { tracker.start() }
            missionCard
            alwaysNote
            schoolCard
            groupLine
            resortDayCard
        } else {
            // Кнопка записи всегда первая: утром её не надо искать под погодой.
            bigButton("Начать запись", symbol: "record.circle", filled: true) { tracker.start() }
            missionCard
            if isNewcomer {
                hint(session.isKid
                    ? "Спуски и перепад посчитаются сами. Телефон можно убрать в карман."
                    : "Спуски, скорость и время на трассах посчитаются сами. Телефон можно убрать в карман.")
            }
            alwaysNote
            schoolCard
            groupLine
            resortDayCard
            if let conditions = feed.conditions {
                DayBrief(conditions: conditions)
            }
            if isNewcomer, !session.isKid {
                Button {
                    newGroupWay = .join
                } label: {
                    NavRow(symbol: "person.3.fill", title: "Есть код от друзей?", caption: "Общий зачёт, кубок и карта")
                }
                .buttonStyle(.plain)
            }
        }
        stopNote
        if tracker.stats.pointCount > 0 {
            DayFacts(tracker: tracker)
        }
        segmentList
        if hasDay, !isActive, !tracker.isDemo, let conditions = feed.conditions {
            ConditionsStrip(conditions: conditions)
        }
        // Во время записи демо-день не предлагаем: случайное нажатие остановило бы трек.
        if !tracker.isDemo, !isActive, !hasDay {
            demoButton
        }
    }

    // MARK: - Дома

    @ViewBuilder
    private var home: some View {
        missionCard
        schoolCard
        if isNewcomer {
            if session.isKid {
                HintBanner(text: KidMode.noGroup)
            } else {
                WelcomeCard(onJoin: { newGroupWay = .join }, onCreate: { newGroupWay = .create })
            }
            onTheMountain
            homeRecord
            demoButton
        } else {
            seasonCard
            if hasNoDays, session.phase == .signedIn {
                // Без своих дней место в зачёте ничего не говорит: показываем саму группу.
                groupRow
            }
            if case .none(let next?) = session.cupMoment, session.phase == .signedIn {
                SectionTitle("БЛИЖАЙШИЙ КУБОК")
                nextCup(next)
                tripRow(next)
            } else if session.cupIsOn || !hasNoDays {
                groupLine
            }
            lastDay
            groupNews
            pastSeason
            if hasNoDays || !session.hasProfile {
                onTheMountain
            }
            homeRecord
            if session.phase == .profileOnly, feed.personal.isSettled {
                if session.isKid {
                    HintBanner(text: KidMode.noGroup)
                } else {
                    JoinGroupCard(onCreate: { newGroupWay = .create }, onJoin: { newGroupWay = .join })
                }
            }
        }
    }

    /// В этом сезоне уже катались.
    private var hasSeason: Bool { (feed.personal.value?.season?.totals.days ?? 0) > 0 }

    /// В этом сезоне ещё не катались, и это известно от сервера: вместо карточки с нулями — группа и что делать на горе.
    private var hasNoDays: Bool { feed.personal.value != nil && !hasSeason }

    @ViewBuilder
    private var seasonCard: some View {
        if session.hasProfile {
            switch feed.personal {
            case .loading:
                SkeletonCard()
            case .failed:
                HomeSeasonCard(totals: nil) { openProfile(.seasons) }
            case .loaded(let personal):
                if hasSeason {
                    HomeSeasonCard(totals: personal.season?.totals) { openProfile(.seasons) }
                }
            }
        } else if session.phase == .loading {
            SkeletonCard()
        }
    }

    @ViewBuilder
    private var lastDay: some View {
        if let day = feed.personal.value?.season?.days.first {
            SectionTitle("ПОСЛЕДНИЙ ДЕНЬ")
            Button {
                openProfile(.seasons, .day(day.id))
            } label: {
                SeasonDayRow(title: "\(Format.date(day.date)) · \(day.place)", caption: Archive.dayFigures(day), chevron: true)
            }
            .buttonStyle(.plain)
        }
    }

    /// Катались раньше, но не в этом сезоне: прошлые цифры не пропадают.
    @ViewBuilder
    private var pastSeason: some View {
        if hasNoDays, let past = feed.personal.value?.past {
            SectionTitle("ПРОШЛЫЙ СЕЗОН")
            Button {
                openProfile(.seasons)
            } label: {
                NavRow(
                    symbol: "chart.bar.fill", title: "Сезон \(past.name)",
                    caption: GroupFormat.figures(days: past.days, vertical: past.vertical, runs: past.runs)
                )
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var groupNews: some View {
        let today = GroupFormat.iso(Date())
        let news = session.phase == .signedIn ? HomeFacts.news(latestDays, today: today) : []
        if !news.isEmpty {
            SectionTitle("НОВОЕ В ГРУППЕ")
            VStack(spacing: Spacing.s) {
                ForEach(news) { item in
                    GroupNewsRow(
                        person: session.person(item.id, item.name),
                        caption: HomeFacts.caption(item),
                        when: HomeFacts.when(item.date, today: today)
                    )
                }
            }
        }
    }

    private var latestDays: [HomeNews] {
        if GroupsDemo.mode != nil { return HomeDemo.news }
        return HomeFacts.latest(session.groupSeason?.rows ?? []) { session.isMe($0) }
    }

    /// Что делать на горе: тем, у кого в этом сезоне ещё нет дней.
    @ViewBuilder
    private var onTheMountain: some View {
        SectionTitle("НА ГОРЕ")
        hint("Откройте приложение у подъёмника и начните запись. Спуски, скорость и время на трассах посчитаются сами"
            + (session.group == nil ? ", группа для этого не нужна." : "."))
    }

    /// Дома запись — не главная кнопка, но она есть всегда: место может быть неизвестно, а курорт — не из каталога.
    @ViewBuilder
    private var homeRecord: some View {
        if tracker.isDenied {
            deniedNote
        }
        stopNote
        alwaysNote
        IdreButton(title: "Начать запись", symbol: "record.circle", kind: .secondary) { tracker.start() }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(Typo.footnote)
            .foregroundStyle(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Кубок и группа одной строкой

    /// Идущий кубок, назначенный кубок или зачёт сезона. Без группы строки нет.
    @ViewBuilder
    private var groupLine: some View {
        if session.phase == .signedIn {
            switch session.cupMoment {
            case .playing:
                cupRow(isPlaying: true)
            case .watching:
                cupRow(isPlaying: false)
            case .none(let next?):
                nextCup(next)
            case .none(nil):
                seasonRow
            }
        }
    }

    private func cupRow(isPlaying: Bool) -> some View {
        let cup = session.group?.cup
        let line = HomeFacts.cup(
            name: cup?.name ?? session.cup?.name ?? "Кубок",
            day: cup?.day,
            // Старый кубок без дат идёт, пока ему их не задали: дней у него нет.
            total: cup.flatMap { $0.days ?? GroupFormat.length($0.startsOn, $0.endsOn) }
                ?? session.cup.flatMap { $0.startsOn == nil ? nil : $0.days },
            isPlaying: isPlaying,
            standings: feed.standings
        ) { session.isMe($0) }
        return Button(action: showRating) {
            NavRow(symbol: "trophy.fill", title: line.title, caption: line.caption)
        }
        .buttonStyle(.plain)
    }

    private func nextCup(_ cup: GroupCup) -> some View {
        Button {
            openProfile(.group, .cup(cup.id))
        } label: {
            CupHistoryRow(name: cup.name, caption: HomeFacts.dates(cup), badge: GroupFormat.badge(cup))
        }
        .buttonStyle(.plain)
    }

    /// Зачёт сезона, а пока в группе никого больше нет — сама группа.
    @ViewBuilder
    private var seasonRow: some View {
        if let group = session.group {
            if group.members.count == 1 {
                groupRow
            } else {
                let line = HomeFacts.season(group: group.name, rows: session.groupSeason?.rows ?? []) { session.isMe($0) }
                Button(action: showRating) {
                    NavRow(symbol: "trophy.fill", title: line.title, caption: line.caption)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Группа и сколько в ней человек. Нажатие открывает её в профиле.
    @ViewBuilder
    private var groupRow: some View {
        if let group = session.group {
            Button {
                openProfile(.group)
            } label: {
                NavRow(
                    symbol: "person.3.fill", title: group.name,
                    caption: group.members.count == 1
                        ? "Пока вы здесь одни. Пригласите друзей" : GroupFormat.people(group.members.count)
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func openProfile(_ path: ProfileScreen.Route...) {
        profile = ProfileStart(path: path)
    }

    /// Идёт запись или пауза: тогда наверху запись и последний спуск, а не сводка дня.
    private var isActive: Bool { tracker.isRecording || (tracker.isPaused && !tracker.isDemo) }

    /// Трасса, пройденная на этом спуске: её отрезок лежит внутри спуска (с запасом на сглаживание).
    private func trail(for segment: TrackSegment) -> MyTrail? {
        guard segment.kind == .run, !tracker.isDemo else { return nil }
        let from = segment.start.timeIntervalSince1970 - 40
        let to = segment.end.timeIntervalSince1970 + 40
        return feed.trails.first { $0.start >= from && $0.end <= to }
    }

    // MARK: - Лыжная школа

    /// Карточка лыжной школы в дни занятий из личного плана. Плана нет — карточки нет.
    /// Время на ней обновляется раз в минуту: «Сбор в …» сменяется на «Забрать в …».
    @ViewBuilder
    private var schoolCard: some View {
        if let plan = session.plan, !tracker.isDemo {
            TimelineView(.everyMinute) { context in
                let lessons = plan.lessons(on: context.date)
                if !lessons.isEmpty {
                    SkiSchoolCard(lessons: lessons, now: context.date, showOnMap: { showOnMap($0.name) })
                }
            }
        }
    }

    // MARK: - День курорта

    /// Только на самом Idre Fjäll: на другом курорте его программа ни к чему. Демо-день выдуман, в нём её тоже нет.
    private var isOnIdre: Bool { feed.isOnIdre(tracker) && (!tracker.isDemo || HomeDemo.isNear) }

    /// Что сегодня на курорте, вечером — что завтра. Событий нет — строка с часами и меню, данных нет — с телефонами.
    @ViewBuilder
    private var resortDayCard: some View {
        if isOnIdre {
            let today = guide.now.day
            switch guide.book?.card(at: guide.now) {
            case .today(let events, let more):
                ResortDayCard(title: "Сегодня на курорте", events: events, more: more, day: today, now: guide.now) {
                    resortDay = ResortDayStart(from: today)
                }
            case .tomorrow(let events, let more):
                let tomorrow = ResortClock.shift(today, by: 1)
                ResortDayCard(title: "Завтра на курорте", events: events, more: more, day: tomorrow, now: guide.now) {
                    resortDay = ResortDayStart(from: today, day: tomorrow)
                }
            case .quiet:
                resortDayRow("calendar", "День на курорте", "Часы работы, меню и телефоны", ResortDayStart(from: today, tab: .hours))
            case nil:
                if guide.isSettled {
                    resortDayRow("cross.case.fill", "Помощь на курорте", "112, врач, домик и ресепшен", ResortDayStart(from: today, tab: .help))
                }
            }
        }
    }

    /// Во время записи — только событие, до которого меньше часа: на склоне остальное мешает.
    @ViewBuilder
    private var soonRow: some View {
        if isOnIdre, let soon = guide.book?.soon(at: guide.now) {
            let wait = "через \(soon.minutes) \(Format.plural(soon.minutes, "минуту", "минуты", "минут"))"
            resortDayRow(
                "calendar", "\(ResortClock.short(soon.event.start)) · \(soon.event.title)",
                [wait, soon.event.place, soon.event.price].compactMap { $0 }.joined(separator: " · "),
                ResortDayStart(from: guide.now.day, event: soon.event.key)
            )
        }
    }

    /// Дома, перед поездкой: что будет на курорте в дни кубка, если программа на них уже известна.
    @ViewBuilder
    private func tripRow(_ cup: GroupCup) -> some View {
        if cup.resort?.id == ResortGuide.resort, let from = cup.startsOn, let to = cup.endsOn,
           let first = guide.book?.week(from: from).first, first <= to {
            resortDayRow(
                "calendar", "Что будет на Idre Fjäll", "Программа \(Format.dates(from, to)), часы, телефоны",
                ResortDayStart(from: from)
            )
        }
    }

    private func resortDayRow(_ symbol: String, _ title: String, _ caption: String, _ start: ResortDayStart) -> some View {
        Button {
            resortDay = start
        } label: {
            NavRow(symbol: symbol, title: title, caption: caption)
        }
        .buttonStyle(.plain)
    }

    /// На карту уходим, когда лист уже закрыт: вместе с ним с экрана ушла бы и сама «Главная».
    private func leaveResortDay() {
        let next = afterResortDay
        afterResortDay = nil
        next?()
    }

    /// Снимки экрана: лист дня открыт сразу (ResortDayDemo.swift).
    private func showAskedResortDay() {
        guard let tab = ResortDayDemo.sheet.flatMap(ResortDayTab.init(rawValue:)) else { return }
        let today = guide.now.day
        let event = guide.book?.program(on: today).first { $0.id == ResortDayDemo.event }
        resortDay = ResortDayStart(from: today, tab: tab, event: event?.key)
    }

    // MARK: - Шапка

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Format.day(Date()).uppercased())
                    .font(Typo.overline)
                    .foregroundStyle(Palette.textSecondary)
                Text(title)
                    .font(Typo.largeTitle)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer()
            if let me = session.myself {
                Button {
                    openProfile()
                } label: {
                    AvatarView(person: me, size: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Профиль")
            }
        }
    }

    private var title: String {
        if isAtResort { return feed.resortName(tracker) ?? "Мой день" }
        return isNewcomer ? "С чего начать" : "Сезон \(Session.seasonName())"
    }

    private var demoBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "play.circle.fill")
            Text("Демо-день: цифры выдуманы, трек проложен по трассам Nord")
                .font(Typo.caption1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Palette.accentText)
        .padding(12)
        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }

    // MARK: - Запись

    /// Сегодня уже катались: есть хоть один спуск или подъём.
    private var hasDay: Bool { !tracker.stats.segments.isEmpty }

    /// Почему запись остановилась сама.
    @ViewBuilder
    private var stopNote: some View {
        if let note = tracker.autoStopNote, !tracker.isRecording {
            Text(note)
                .font(Typo.caption1)
                .foregroundStyle(Palette.accentText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
    }

    @ViewBuilder
    private var alwaysNote: some View {
        if link.hasWatchApp && !tracker.isAlways && !tracker.isDemo {
            Button {
                tracker.requestAlways()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "applewatch")
                    Text("Чтобы включать запись с часов, когда телефон в кармане, разрешите геопозицию «Всегда». Нажмите здесь.")
                        .multilineTextAlignment(.leading)
                }
                .font(Typo.footnote)
                .foregroundStyle(Palette.accentText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func bigButton(_ title: String, symbol: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                Text(title)
            }
            .font(Typo.headline)
            .foregroundStyle(filled ? Palette.onAccent : Palette.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(filled ? Palette.accent : Palette.raised, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .stroke(Palette.border, lineWidth: filled ? 0 : 1.5)
            )
        }
        .buttonStyle(.plain)
    }

    private var deniedNote: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "location.slash.fill")
                Text("Нет доступа к геопозиции. Открыть настройки")
                    .font(Typo.subheadline)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
            }
            .foregroundStyle(Palette.textPrimary)
            .padding(14)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Спуски и подъёмы

    @ViewBuilder
    private var segmentList: some View {
        if !tracker.stats.segments.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("СПУСКИ И ПОДЪЁМЫ")
                    .font(Typo.overline)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.bottom, 6)
                ForEach(Array(tracker.stats.segments.reversed())) { segment in
                    segmentRow(segment)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
    }

    private func segmentRow(_ segment: TrackSegment) -> some View {
        let passed = trail(for: segment)
        let name = tracker.name(of: segment)?.title ?? passed.map { "\(Format.trail($0.number)) \($0.name)" }
        return SegmentRow(segment: segment, name: name, lap: passed?.seconds)
    }

    // MARK: - Демо

    private var demoButton: some View {
        Button {
            startDemo()
        } label: {
            Text("Показать демо-день")
                .font(Typo.subheadline)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .stroke(Palette.border, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                )
        }
        .buttonStyle(.plain)
    }
}
