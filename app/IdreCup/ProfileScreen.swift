import PhotosUI
import SwiftUI
#if canImport(ImagePlayground)
import ImagePlayground
#endif

/// Профиль: сверху человек, медали и цифры сезона, ниже группы, внизу вход, устройства и удаление. Figma 146:3661.
/// Кто ещё не катался, вместо нулей видит ближайшие медали: Figma 255:11065.
/// Группа открывается своим экраном (`GroupScreen`), из неё — кубки: новый, идущий и прошедшие.
/// На сервере, который ещё не знает о профилях (`session.profile == nil`), остаётся прежний набор: одна группа и выход из кубка.
struct ProfileScreen: View {
    /// Экраны внутри листа профиля.
    enum Route: Hashable {
        case group
        case newGroup
        case devices
        case delete
        /// «Мои сезоны», прошлый день (идентификатор дня) и история по трассе (трасса и сезон; без сезона — за всё время).
        case seasons
        /// «Ачивки»: все медали по группам.
        case achievements
        case day(String)
        case trail(String, String?)
        /// Из группы: новый кубок, идущий или будущий (идентификатор), прошедший и зачёт сезона целиком.
        case newCup
        case cup(String)
        case pastCup(String)
        case groupSeason
        /// Дети взрослого: новый профиль и управление созданным.
        case newKid
        case kid(String)
    }

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    @State private var path: [Route]
    @State private var name = ""
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var asksSignOut = false
    @State private var restoreCode: RestoreCode?
    /// Медали и цифры профиля; nil — ещё загружаются.
    @State private var summary: Summary?

    /// Личное с сервера. Чего сервер не отдал (прежняя версия, нет связи), того на экране нет.
    private struct Summary {
        var achievements: AchievementsReply?
        /// «СЕЗОН 2026/27» или «ВСЁ ВРЕМЯ», если в текущем сезоне ещё не катались.
        var title = ""
        var season: MySeasonReply?
        /// Дней в архиве нет совсем.
        var isNewcomer = false
    }

    /// `start` — экраны, открытые сразу: вкладка рейтинга без группы ведёт прямо в «Мои сезоны».
    init(start: [Route]? = nil) {
        _path = State(initialValue: start ?? ProfileScreen.launchPath)
    }

    /// Для снимков экрана: `-profileRoute group|newGroup|devices|delete|achievements|seasons|day|trail|newCup|cup|pastCup|groupSeason`
    /// сразу открывает этот экран. День и трассу задают `-archiveDay` и `-archiveTrail`, кубок — `-cupID`;
    /// без них — день, трасса и кубки из демо-данных.
    private static var launchPath: [Route] {
        let defaults = UserDefaults.standard
        switch defaults.string(forKey: "profileRoute") {
        case "seasons": return [.seasons]
        case "achievements": return [.achievements]
        case "day": return [.seasons, .day(defaults.string(forKey: "archiveDay") ?? ArchiveDemo.bestDayID)]
        case "trail": return [.seasons, .trail(defaults.string(forKey: "archiveTrail") ?? "idre:28", nil)]
        case "group": return [.group]
        case "newCup": return [.group, .newCup]
        case "cup": return [.group, .cup(defaults.string(forKey: "cupID") ?? GroupsDemo.mode?.detail.cup?.id ?? "")]
        case "pastCup": return [.group, .pastCup(defaults.string(forKey: "cupID") ?? GroupsDemo.areCupID)]
        case "groupSeason": return [.group, .groupSeason]
        case "newGroup": return [.newGroup]
        case "devices": return [.devices]
        case "delete": return [.delete]
        case "newKid": return [.newKid]
        case "kid": return [.kid(defaults.string(forKey: "kidID") ?? KidsDemo.anna.id)]
        default: return []
        }
    }

    /// Имя в поле: имя профиля, а на прежнем сервере — имя участника кубка.
    private var currentName: String {
        session.profile?.name ?? session.me?.name ?? ""
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SheetNavBar(title: "Профиль", onClose: { dismiss() })

                    if let me = session.myself {
                        meCard(me)
                    }
                    if let problem = session.problem {
                        Text(problem)
                            .font(Typo.caption1)
                            .foregroundStyle(Palette.error)
                    }
                    if hasArchive {
                        personal
                    }

                    SectionTitle("МОИ ГРУППЫ")
                    groupRows
                    if session.cup != nil || session.group != nil {
                        NavigationLink(value: Route.group) {
                            NavRow(symbol: "person.2.fill", title: "Открыть группу")
                        }
                        .buttonStyle(.plain)
                    }

                    if session.isKid {
                        KidNote("Имя, аватар и вход меняет взрослый, который создал профиль.")
                    } else if session.profile != nil {
                        NavigationLink(value: Route.newGroup) {
                            NavRow(symbol: "plus", title: "Новая группа или вход по коду")
                        }
                        .buttonStyle(.plain)

                        kidRows

                        SectionTitle("НАСТРОЙКИ")
                        if session.hasAppleLogin == false {
                            appleRow
                        }
                        NavigationLink(value: Route.devices) {
                            NavRow(symbol: "key", title: "Вход и устройства", value: devicesValue)
                        }
                        .buttonStyle(.plain)

                        NavigationLink(value: Route.delete) {
                            Text("Удалить профиль")
                                .font(Typo.body)
                                .foregroundStyle(Palette.error)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        legacyActions
                    }
                }
                .padding(Spacing.screen)
            }
            .background(Palette.base.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                destination(route)
            }
        }
        .onAppear {
            name = currentName
        }
        .onChange(of: session.profile?.name) { _, fresh in
            if let fresh { name = fresh }
        }
        // Профиль мог прийти с сервера уже после открытия листа: тогда спрашиваем устройства ещё раз.
        .task(id: session.profile?.id) {
            await session.loadDevices()
        }
        .task(id: session.profile?.id) {
            await session.loadKids()
        }
        .task(id: session.profile?.id) {
            guard hasArchive else { return }
            await loadSummary()
        }
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    await session.setAvatar(image)
                }
                pickedPhoto = nil
            }
        }
        .alert(item: $restoreCode) { issued in
            Alert(
                title: Text("Код возврата: \(issued.code)"),
                message: Text("Для участника «\(issued.name)». На новом телефоне: «Рейтинг» → «Войти по коду» → этот код. Действует \(issued.hours) часа, один раз. Старый телефон после входа отключится."),
                dismissButton: .default(Text("Понятно"))
            )
        }
        .confirmationDialog("Выйти из кубка?", isPresented: $asksSignOut, titleVisibility: .visible) {
            Button("Выйти", role: .destructive) {
                session.signOut()
                dismiss()
            }
        } message: {
            Text("Телефон забудет кубок. Вернуться с очками можно по коду возврата: его выдаёт админ.")
        }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .group:
            if session.usesGroups {
                GroupScreen(onClose: { dismiss() }, open: { path.append($0) })
            } else {
                LegacyGroupScreen(onClose: { dismiss() })
            }
        case .newCup:
            NewCupScreen(cupID: nil, onClose: { dismiss() })
        case .cup(let id):
            NewCupScreen(cupID: id, onClose: { dismiss() })
        case .pastCup(let id):
            PastCupScreen(id: id, onClose: { dismiss() })
        case .groupSeason:
            GroupSeasonScreen(onClose: { dismiss() })
        case .newGroup:
            NewGroupScreen(way: .join, back: "Профиль", onClose: { dismiss() }, onDone: { path.removeAll() })
        case .devices:
            DevicesScreen(onClose: { dismiss() })
        case .delete:
            DeleteProfileScreen(onClose: { dismiss() })
        case .newKid:
            NewKidScreen(onClose: { dismiss() })
        case .kid(let id):
            KidScreen(id: id, onClose: { dismiss() })
        case .achievements:
            AchievementsScreen(known: summary?.achievements, onClose: { dismiss() })
        case .seasons:
            SeasonsScreen(onClose: { dismiss() })
        case .day(let id):
            PastDayScreen(id: id, back: cameFromTrail ? "Трасса" : "Мои сезоны", onClose: { dismiss() })
        case .trail(let trail, let season):
            TrailHistoryScreen(trail: trail, season: season, onClose: { dismiss() })
        }
    }

    /// День открыт из истории по трассе: «назад» ведёт к ней, а не к списку сезона.
    private var cameFromTrail: Bool {
        guard path.count >= 2, case .trail = path[path.count - 2] else { return false }
        return true
    }

    // MARK: - Медали и цифры

    /// Архив дней и ачивки есть только у профиля; для снимков — на выдуманных данных.
    private var hasArchive: Bool {
        session.profile != nil || ArchiveDemo.mode != nil
    }

    @ViewBuilder
    private var personal: some View {
        if let summary {
            if let achievements = summary.achievements {
                if achievements.earned > 0 {
                    NavigationLink(value: Route.achievements) {
                        AchievementShelf(reply: achievements)
                    }
                    .buttonStyle(.plain)
                } else {
                    nearest(achievements, isNewcomer: summary.isNewcomer)
                }
            }
            if let season = summary.season {
                SeasonFigures(title: summary.title, season: season) {
                    path.append(.seasons)
                }
            } else if !summary.isNewcomer {
                // Цифры не пришли: в «Мои сезоны» всё равно можно зайти и попробовать ещё раз.
                NavigationLink(value: Route.seasons) {
                    NavRow(symbol: "chart.bar.fill", title: "Мои сезоны")
                }
                .buttonStyle(.plain)
            }
        } else {
            SkeletonList(rows: 1)
        }
    }

    /// Ни одной медали: до каких ближе всего. Нажатие открывает все.
    @ViewBuilder
    private func nearest(_ achievements: AchievementsReply, isNewcomer: Bool) -> some View {
        LinkedSectionTitle("БЛИЖАЙШИЕ МЕДАЛИ", link: "Все \(achievements.total)") {
            path.append(.achievements)
        }
        VStack(spacing: Spacing.s) {
            ForEach(achievements.nearestItems) { item in
                NavigationLink(value: Route.achievements) {
                    AchievementRow(item: item)
                }
                .buttonStyle(.plain)
            }
        }
        if isNewcomer {
            Text("Первые откроются после записи на «Главной».")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func loadSummary() async {
        async let medals = try? await session.achievements()
        let list = try? await session.mySeasons()
        var fresh = Summary()
        if let list {
            let current = list.seasons.first { $0.id == list.current }
            if let current, current.days > 0 {
                fresh.title = "СЕЗОН \(current.name)"
                fresh.season = try? await session.mySeason(current.id)
            } else if list.all.days > 0 {
                fresh.title = "ВСЁ ВРЕМЯ"
                fresh.season = try? await session.mySeason("all")
            } else {
                fresh.isNewcomer = true
            }
        }
        fresh.achievements = await medals
        guard !Task.isCancelled else { return }
        summary = fresh
    }

    // MARK: - Я

    @ViewBuilder
    private func meCard(_ me: Person) -> some View {
        if session.isKid {
            // На телефоне ребёнка имя и аватар только видны. Figma 296:11842.
            VStack(spacing: 14) {
                AvatarView(person: me, size: 112)
                Text(currentName)
                    .font(Typo.title3)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(18)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
        } else {
            editableCard(me)
        }
    }

    private func editableCard(_ me: Person) -> some View {
        VStack(spacing: 14) {
            AvatarView(person: me, size: 112)

            HStack(spacing: Spacing.s) {
                PhotosPicker(selection: $pickedPhoto, matching: .images) {
                    chip("Фото", symbol: "photo")
                }
                .buttonStyle(.plain)
                PlaygroundButton { image in
                    Task { await session.setAvatar(image) }
                }
                if me.avatar != nil {
                    Button {
                        Task { await session.removeAvatar() }
                    } label: {
                        chip("Убрать", symbol: "trash")
                    }
                    .buttonStyle(.plain)
                }
            }
            // Зона нажатия чипа — 44 pt, сам чип ниже: лишнее по высоте убираем, чтобы карточка осталась как в макете.
            .padding(.vertical, -5)

            HStack(spacing: Spacing.s) {
                TextField("", text: $name, prompt: Text("Имя").foregroundStyle(Palette.textSecondary.opacity(0.7)))
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, Spacing.m)
                    .background(Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                if trimmedName != currentName, !trimmedName.isEmpty {
                    Button {
                        saveName(me)
                    } label: {
                        Text("Сохранить")
                            .font(Typo.caption1)
                            .foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(Palette.accent, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespaces)
    }

    /// Имя профиля одно во всех группах. На прежнем сервере имя есть только у участника кубка.
    private func saveName(_ me: Person) {
        let fresh = trimmedName
        Task {
            if session.profile != nil {
                await session.renameProfile(to: fresh)
            } else {
                await session.rename(me, to: fresh)
            }
        }
    }

    private func chip(_ title: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
            Text(title)
        }
        .font(Typo.caption1)
        .foregroundStyle(Palette.accentText)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Palette.accentSoft, in: Capsule())
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    // MARK: - Apple ID

    /// Тем, кто вошёл прежней сборкой (по коду кубка), предлагаем привязать Apple ID.
    /// Отдельного макета у этого состояния нет: строка собрана из NavRow. Подпись здесь одна на весь экран: без Apple ID профиль можно потерять.
    private var appleRow: some View {
        Button {
            Task { await session.linkApple() }
        } label: {
            NavRow(
                symbol: "apple.logo",
                title: "Привязать Apple ID",
                caption: "Профиль сохранится при смене телефона"
            )
        }
        .buttonStyle(.plain)
        .disabled(session.isBusy)
    }

    // MARK: - Группы

    @ViewBuilder
    private var groupRows: some View {
        if let list = session.groupList {
            // Сервер с группами: в строке — число участников и кубок группы.
            ForEach(list) { item in
                let isSelected = session.group.map { $0.id == item.id } ?? item.active
                Button {
                    Task { await session.pick(item) }
                } label: {
                    GroupRow(name: item.name, caption: caption(for: item), isSelected: isSelected)
                }
                .buttonStyle(.plain)
                .disabled(session.isBusy)
            }
        } else if session.profile != nil {
            ForEach(session.groups) { entry in
                let isSelected = entry.cup.id == session.cup?.id
                Button {
                    Task { await session.switchGroup(to: entry) }
                } label: {
                    GroupRow(name: entry.cup.name, caption: caption(for: entry.cup, isSelected: isSelected), isSelected: isSelected)
                }
                .buttonStyle(.plain)
                .disabled(session.isBusy)
            }
        } else if let cup = session.cup {
            // Прежний сервер: группа одна — кубок, в который вошли по коду.
            GroupRow(name: cup.name, caption: caption(for: cup, isSelected: true), isSelected: true)
        }
    }

    /// «5 участников · идёт Idre Cup 2027».
    private func caption(for item: GroupSummary) -> String {
        var parts = [GroupFormat.people(item.members)]
        if let cup = item.cup {
            switch cup.state {
            case .running:
                parts.append("идёт \(cup.name)")
            case .upcoming:
                parts.append(GroupFormat.range(cup.startsOn, cup.endsOn).map { "кубок \($0)" } ?? cup.name)
            case .finished:
                break
            }
        }
        return parts.joined(separator: " · ")
    }

    /// Подпись группы на прежнем сервере. Число участников он отдаёт только для выбранной группы.
    private func caption(for cup: CupInfo, isSelected: Bool) -> String {
        var parts: [String] = []
        if isSelected, !session.people.isEmpty {
            let count = session.people.count
            parts.append("\(count) \(Format.plural(count, "участник", "участника", "участников"))")
        }
        if let start = cup.startsOn {
            parts.append("кубок с \(Format.date(start))")
        } else {
            parts.append("без дат")
        }
        if !cup.geofence {
            parts.append("пробная")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Дети

    /// «Дети»: профили, которые создал этот взрослый. На сервере без детских профилей раздела нет.
    @ViewBuilder
    private var kidRows: some View {
        if let kids = session.kids {
            SectionTitle("ДЕТИ")
            ForEach(kids) { kid in
                NavigationLink(value: Route.kid(kid.id)) {
                    KidRow(kid: kid)
                }
                .buttonStyle(.plain)
            }
            if kids.count < session.maxKids {
                NavigationLink(value: Route.newKid) {
                    NavRow(symbol: "plus", title: "Добавить ребёнка")
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Вход и устройства

    /// «2 телефона».
    private var devicesValue: String? {
        session.devices.map { "\($0.devices.count) \(Format.plural($0.devices.count, "телефон", "телефона", "телефонов"))" }
    }

    // MARK: - Прежний сервер

    /// Сервер без профилей: код возврата выдаёт кубок, а «выйти» значит забыть кубок на этом телефоне.
    @ViewBuilder
    private var legacyActions: some View {
        if let me = session.me {
            Button {
                Task { restoreCode = await session.restoreCode(for: me) }
            } label: {
                Text("Переезжаю на новый телефон: получить код возврата")
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.accentText)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }

        Button {
            asksSignOut = true
        } label: {
            Text("Выйти из кубка на этом телефоне")
                .font(Typo.caption1)
                .foregroundStyle(Palette.error)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#if canImport(ImagePlayground)
/// Кнопка «Сгенерировать»: открывает Image Playground от Apple и возвращает готовую картинку.
/// Видна только там, где Apple Intelligence работает: подходящий iPhone и язык системы из списка Apple.
private struct PlaygroundButton: View {
    let onImage: (UIImage) -> Void

    @Environment(\.supportsImagePlayground) private var isSupported
    @State private var isShown = false

    var body: some View {
        if isSupported {
            Button {
                isShown = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .bold))
                    Text("Сгенерировать")
                }
                .font(Typo.caption1)
                .foregroundStyle(Palette.accentText)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Palette.accentSoft, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .imagePlaygroundSheet(isPresented: $isShown, concept: "Portrait of a cheerful skier in ski goggles, snowy mountain") { url in
                if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                    onImage(image)
                }
            }
        }
    }
}
#else
private struct PlaygroundButton: View {
    let onImage: (UIImage) -> Void

    var body: some View {
        EmptyView()
    }
}
#endif
