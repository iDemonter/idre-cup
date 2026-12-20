import PhotosUI
import SwiftUI
#if canImport(ImagePlayground)
import ImagePlayground
#endif

/// Профиль: аватар и имя, мои группы и выбор активной, вход и устройства, удаление профиля. Figma 155:6511.
/// Карточки кубка и участников переехали на экран группы (`GroupScreen`).
/// На сервере, который ещё не знает о профилях (`session.profile == nil`), остаётся прежний набор: одна группа и выход из кубка.
struct ProfileScreen: View {
    /// Экраны внутри листа профиля.
    enum Route: Hashable {
        case group
        case newGroup
        case devices
        case delete
    }

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    @State private var path: [Route] = ProfileScreen.launchPath
    @State private var name = ""
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var asksSignOut = false
    @State private var restoreCode: RestoreCode?

    /// Для снимков экрана: `-profileRoute group|newGroup|devices|delete` сразу открывает этот экран.
    private static var launchPath: [Route] {
        switch UserDefaults.standard.string(forKey: "profileRoute") {
        case "group": return [.group]
        case "newGroup": return [.newGroup]
        case "devices": return [.devices]
        case "delete": return [.delete]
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
                    if session.profile != nil, session.hasAppleLogin == false {
                        appleRow
                    }

                    SectionTitle("МОИ ГРУППЫ")
                    groupRows
                    if session.cup != nil {
                        NavigationLink(value: Route.group) {
                            NavRow(symbol: "person.2.fill", title: "Открыть группу", caption: "Участники, код приглашения, настройки")
                        }
                        .buttonStyle(.plain)
                    }

                    if session.profile != nil {
                        NavigationLink(value: Route.newGroup) {
                            NavRow(symbol: "plus", title: "Новая группа или вход по коду")
                        }
                        .buttonStyle(.plain)

                        SectionTitle("ПРОФИЛЬ")
                        NavigationLink(value: Route.devices) {
                            NavRow(symbol: "key", title: "Вход и устройства", caption: devicesCaption)
                        }
                        .buttonStyle(.plain)

                        Text("Треки, дни и спуски принадлежат профилю. Выход из группы их не трогает.")
                            .font(Typo.caption1)
                            .foregroundStyle(Palette.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)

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
            GroupScreen(onClose: { dismiss() })
        case .newGroup:
            NewGroupScreen(way: .join, back: "Профиль", onClose: { dismiss() }, onDone: { path.removeAll() })
        case .devices:
            DevicesScreen(onClose: { dismiss() })
        case .delete:
            DeleteProfileScreen(onClose: { dismiss() })
        }
    }

    // MARK: - Я

    private func meCard(_ me: Person) -> some View {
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
    /// Отдельного макета у этого состояния нет: строка собрана из NavRow.
    private var appleRow: some View {
        Button {
            Task { await session.linkApple() }
        } label: {
            NavRow(
                symbol: "apple.logo",
                title: "Привязать Apple ID",
                caption: "Чтобы профиль и история не потерялись при смене телефона"
            )
        }
        .buttonStyle(.plain)
        .disabled(session.isBusy)
    }

    // MARK: - Группы

    @ViewBuilder
    private var groupRows: some View {
        if session.profile != nil {
            if session.groups.isEmpty {
                Text("Групп пока нет. Создайте свою или войдите по коду приглашения.")
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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

    /// Подпись группы. Число участников сервер отдаёт только для выбранной группы.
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

    // MARK: - Вход и устройства

    private var devicesCaption: String {
        guard let login = session.hasAppleLogin else { return "Способы входа и телефоны" }
        let way = login ? "Apple" : "Apple ID не привязан"
        guard let count = session.devices?.devices.count else { return way }
        return "\(way) · \(count) \(Format.plural(count, "телефон", "телефона", "телефонов"))"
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
