import SwiftUI

/// Группа, выбранная на этом телефоне: код приглашения, кубки, зачёт сезона, участники. Figma 157:6935.
/// Группа живёт годами, кубок — событие в ней: идущий или ближайший стоит первым, ниже прошедшие.
/// Админ создаёт кубок, передаёт права, убирает участников, меняет название группы и удаляет её; выйти может каждый.
/// Единственному участнику показывается только «Удалить группу»: выйти для него — то же самое.
/// На сервере без групп вместо этого экрана открывается `LegacyGroupScreen`.
struct GroupScreen: View {
    let onClose: () -> Void
    /// Открыть экран внутри листа профиля: форму нового кубка.
    let open: (ProfileScreen.Route) -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    /// Группа не загрузилась: нет связи или сервер ответил ошибкой.
    @State private var failure: ApiFailure?
    @State private var renamed: Person?
    @State private var newName = ""
    @State private var removed: Person?
    @State private var promoted: Person?
    @State private var asksLeave = false
    @State private var explainsAdmin = false
    @State private var asksGroupName = false
    @State private var groupName = ""
    @State private var removal: Removal?
    @State private var isRemoved = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: "Профиль", onBack: { dismiss() }, onClose: onClose)
                Text("Группа")
                    .font(Typo.title2)
                    .foregroundStyle(Palette.textPrimary)

                if let group = session.group {
                    content(group)
                } else if let failure {
                    GroupFailureView(failure: failure) {
                        Task { await load() }
                    }
                } else {
                    SkeletonList(rows: 5)
                }
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { await load() }
        .task(id: session.group?.id) { await load() }
        .onAppear { session.problem = nil }
        .task {
            if await Removal.isAsked("group"), let group = session.group { removal = .group(group) }
        }
        .sheet(item: $removal, onDismiss: { if isRemoved { dismiss() } }) { removal in
            RemovalScreen(removal: removal) { isRemoved = true }
                .environmentObject(session)
                .preferredColorScheme(.dark)
        }
        .alert("Название группы", isPresented: $asksGroupName) {
            TextField("Название", text: $groupName)
            Button("Сохранить") {
                Task { await session.renameGroup(to: groupName.trimmingCharacters(in: .whitespaces)) }
            }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Имя в группе", isPresented: Binding(get: { renamed != nil }, set: { if !$0 { renamed = nil } })) {
            TextField("Имя", text: $newName)
            Button("Сохранить") {
                if let person = renamed {
                    Task { await session.renameMember(person, to: newName.trimmingCharacters(in: .whitespaces)) }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Так участника видят в этой группе. Имя в его профиле не меняется.")
        }
        .confirmationDialog(
            "Убрать из группы: \(removed?.name ?? "")?",
            isPresented: Binding(get: { removed != nil }, set: { if !$0 { removed = nil } }),
            titleVisibility: .visible
        ) {
            Button("Убрать", role: .destructive) {
                if let person = removed {
                    Task { await session.removeMember(person) }
                }
            }
        } message: {
            Text("Он пропадёт из зачёта сезона и из таблицы идущего кубка; в итогах прошедших кубков останется. Профиль и треки остаются у него: вернуться можно по коду приглашения. Вместе со взрослым из группы выйдут его дети.")
        }
        .confirmationDialog(
            "Передать права админа: \(promoted?.name ?? "")?",
            isPresented: Binding(get: { promoted != nil }, set: { if !$0 { promoted = nil } }),
            titleVisibility: .visible
        ) {
            Button("Передать") {
                if let person = promoted {
                    Task { await session.passAdmin(to: person) }
                }
            }
        } message: {
            Text("Админ в группе один: создавать кубки и убирать участников будет он.")
        }
        .confirmationDialog("Выйти из группы?", isPresented: $asksLeave, titleVisibility: .visible) {
            Button("Выйти", role: .destructive) {
                Task {
                    if await session.leaveGroup() { dismiss() }
                }
            }
        } message: {
            Text(leaveNote)
        }
        .alert("Сначала передайте права админа", isPresented: $explainsAdmin) {
            Button("Понятно", role: .cancel) {}
        } message: {
            Text("Админ не может выйти, пока в группе есть другие люди. Передайте права: кнопка «⋯» рядом с именем участника.")
        }
    }

    private func load() async {
        do {
            try await session.reloadGroup()
            failure = nil
        } catch {
            failure = Archive.failure(error)
        }
    }

    // MARK: - Содержимое

    @ViewBuilder
    private func content(_ group: GroupDetail) -> some View {
        if let problem = session.problem {
            Text(problem)
                .font(Typo.caption1)
                .foregroundStyle(Palette.error)
        }
        GroupCard(name: group.name, caption: caption(group), code: group.code, onRename: group.isAdmin ? { askGroupName(group.name) } : nil)
        if group.isFull {
            HintBanner(text: "Группа заполнена: \(group.members.count) из \(group.limit). Новый человек сможет войти, когда кто-то выйдет.")
        }

        SectionTitle("КУБКИ")
        cups(group)

        seasonSection(group)

        peopleCard(group)

        VStack(spacing: 0) {
            // Ребёнка из группы убирает взрослый.
            if !session.isKid, !group.isAdmin || !others(in: group).isEmpty {
                RemovalLink(title: "Выйти из группы") {
                    if canLeave {
                        asksLeave = true
                    } else {
                        explainsAdmin = true
                    }
                }
            }
            if group.isAdmin {
                RemovalLink(title: "Удалить группу") { removal = .group(group) }
            }
        }
        .disabled(session.isBusy)
    }

    /// «5 участников · вы админ».
    private func caption(_ group: GroupDetail) -> String {
        var parts = [GroupFormat.people(group.members.count)]
        if group.isAdmin { parts.append("вы админ") }
        return parts.joined(separator: " · ")
    }

    private func askGroupName(_ name: String) {
        groupName = name
        asksGroupName = true
    }

    // MARK: - Кубки

    @ViewBuilder
    private func cups(_ group: GroupDetail) -> some View {
        if group.cups.isEmpty {
            Text(group.isAdmin
                ? "Кубков нет. Создайте новый: даты, приз и кто едет."
                : "Кубков нет. Новый создаёт админ.")
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(group.cups) { cup in
            NavigationLink(value: cup.isOver ? ProfileScreen.Route.pastCup(cup.id) : ProfileScreen.Route.cup(cup.id)) {
                CupHistoryRow(
                    name: cup.name,
                    caption: GroupFormat.caption(cup),
                    badge: GroupFormat.badge(cup),
                    winner: cup.winner?.name
                )
            }
            .buttonStyle(.plain)
        }
        if group.isAdmin {
            // Пока есть незаконченный кубок, второй не создать: кнопка ждёт и объясняет почему.
            let isOpen = group.cup == nil && group.undatedCup == nil
            IdreButton(title: "Новый кубок", symbol: "plus", kind: .secondary, size: .large) {
                open(.newCup)
            }
            .disabled(!isOpen)
            if !isOpen {
                Text(waitNote(group))
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// Почему новый кубок пока не создать.
    private func waitNote(_ group: GroupDetail) -> String {
        if let cup = group.undatedCup { return "Сначала задайте даты «\(cup.name)» или удалите его." }
        return "Новый кубок можно создать, когда закончится текущий. Создаёт админ."
    }

    // MARK: - Зачёт сезона

    @ViewBuilder
    private func seasonSection(_ group: GroupDetail) -> some View {
        if let season = session.groupSeason {
            SectionTitle(GroupFormat.seasonTitle(season))
            VStack(spacing: Spacing.s) {
                ForEach(season.rows.prefix(3)) { row in
                    LeaderboardRow(
                        place: row.days > 0 ? row.place : nil,
                        person: session.person(row.id, row.name),
                        detail: Text(row.days > 0
                            ? GroupFormat.figures(days: row.days, vertical: row.vertical, runs: row.runs)
                            : "ещё не катался в этом сезоне"),
                        points: String(row.points),
                        isMe: session.isMe(row.id)
                    )
                }
            }
            NavigationLink(value: ProfileScreen.Route.groupSeason) {
                NavRow(symbol: CupSymbol.crown, title: "Весь зачёт и короны сезона")
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Участники

    private func peopleCard(_ group: GroupDetail) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("УЧАСТНИКИ · \(group.members.count) ИЗ \(group.limit)")
                .overlineStyle()
                .foregroundStyle(Palette.textSecondary)
                .padding(.bottom, Spacing.xs)
            ForEach(group.members) { person in
                HStack(spacing: Spacing.m) {
                    AvatarView(person: person, size: 38)
                    Text(person.name)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                    if person.isAdmin {
                        Text("админ")
                            .font(Typo.caption2)
                            .foregroundStyle(Palette.accentText)
                            .padding(.horizontal, Spacing.s)
                            .padding(.vertical, 3)
                            .background(Palette.accentSoft, in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if group.isAdmin, person.id != group.me.id {
                        memberMenu(person)
                    }
                }
                .frame(minHeight: 44)
                .padding(.vertical, 3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
    }

    private func memberMenu(_ person: Person) -> some View {
        Menu {
            Button {
                newName = person.name
                renamed = person
            } label: {
                Label("Имя в группе", systemImage: "pencil")
            }
            if !person.isKid {
                Button {
                    promoted = person
                } label: {
                    Label("Передать админа", systemImage: "crown")
                }
            }
            Button(role: .destructive) {
                removed = person
            } label: {
                Label("Убрать из группы", systemImage: "person.badge.minus")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Palette.textSecondary)
                .frame(width: 34, height: 34)
                .background(Palette.raised, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Действия: \(person.name)")
    }

    // MARK: - Выход

    /// Админ не может выйти, пока в группе есть другие: сначала передаёт права.
    private var canLeave: Bool {
        guard let group = session.group else { return false }
        return !group.isAdmin || others(in: group).isEmpty
    }

    /// Все, кроме меня и моих детей: дети выходят вместе со мной.
    private func others(in group: GroupDetail) -> [Person] {
        let mine = Set((session.kids ?? []).flatMap(\.groups).compactMap(\.member))
        return group.members.filter { $0.id != group.me.id && !mine.contains($0.id) }
    }

    private var leaveNote: String {
        guard let group = session.group else { return "" }
        let rest = others(in: group)
        if rest.isEmpty {
            return group.members.count < 2
                ? "Вы последний участник: группа удалится вместе с историей кубков. Ваши треки и статистика останутся в профиле."
                : "Кроме вас в группе только ваши дети: группа удалится вместе с историей кубков. Треки и статистика останутся в профилях."
        }
        if rest.count < group.members.count - 1 {
            return "Вы и ваши дети пропадёте из зачёта сезона и из таблицы идущего кубка. Треки и статистика останутся в профилях; вернуться можно по коду приглашения."
        }
        return "Вы пропадёте из зачёта сезона и из таблицы идущего кубка. Треки и статистика останутся в профиле; вернуться можно по коду приглашения."
    }
}

/// Группа или кубок не загрузились: нет связи или сервер ответил ошибкой. Собрана из EmptyState (28:297).
struct GroupFailureView: View {
    let failure: ApiFailure
    let retry: () -> Void

    private var isOffline: Bool { failure.code == "network" }

    var body: some View {
        EmptyState(
            symbol: isOffline ? "wifi.slash" : "exclamationmark.triangle",
            title: isOffline ? "Нет связи" : "Не удалось загрузить",
            text: isOffline
                ? "Группа и её кубки хранятся на сервере. Проверьте интернет и попробуйте ещё раз."
                : failure.message,
            button: "Попробовать ещё раз",
            action: retry
        )
    }
}

/// Зачёт сезона группы целиком: таблица, мои дни и короны сезона. Открывается с экрана группы.
struct GroupSeasonScreen: View {
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var season: SeasonReply?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: "Группа", onBack: { dismiss() }, onClose: onClose)
                Text("Зачёт сезона")
                    .font(Typo.title2)
                    .foregroundStyle(Palette.textPrimary)
                SeasonBoard(season: season ?? session.groupSeason)
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            if let fresh = await session.seasonOfGroup() { season = fresh }
        }
    }
}
