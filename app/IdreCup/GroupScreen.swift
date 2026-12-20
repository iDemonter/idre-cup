import SwiftUI

/// Группа, выбранная на этом телефоне: код приглашения, участники, настройки админа.
/// Пока «группа» — это кубок: карточки переехали сюда из профиля без изменений (Figma, прежний «Профиль»).
/// Экран группы по новому макету появится вместе с кубком как событием (шаг 3).
struct GroupScreen: View {
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    @State private var renamed: Person?
    @State private var newName = ""
    @State private var removed: Person?
    @State private var asksNewCode = false
    @State private var firstDay = Date()
    @State private var restoreCode: RestoreCode?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: "Профиль", onBack: { dismiss() }, onClose: onClose)

                if let cup = session.cup {
                    Text(cup.name)
                        .font(Typo.title2)
                        .foregroundStyle(Palette.textPrimary)
                    if let problem = session.problem {
                        Text(problem)
                            .font(Typo.caption1)
                            .foregroundStyle(Palette.error)
                    }
                    cupCard(cup)
                    peopleCard
                    if session.isAdmin {
                        adminCard(cup)
                    }
                } else {
                    Text("Группа не выбрана")
                        .font(Typo.title2)
                        .foregroundStyle(Palette.textPrimary)
                    Text("Выберите группу в профиле, создайте свою или войдите по коду приглашения.")
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            if let start = session.cup?.startsOn, let date = Self.dayFormatter.date(from: start) {
                firstDay = date
            }
        }
        .alert("Новое имя", isPresented: Binding(get: { renamed != nil }, set: { if !$0 { renamed = nil } })) {
            TextField("Имя", text: $newName)
            Button("Сохранить") {
                if let person = renamed {
                    Task { await session.rename(person, to: newName) }
                }
            }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog(
            "Удалить из кубка: \(removed?.name ?? "")?",
            isPresented: Binding(get: { removed != nil }, set: { if !$0 { removed = nil } }),
            titleVisibility: .visible
        ) {
            Button("Удалить", role: .destructive) {
                if let person = removed {
                    Task { await session.remove(person) }
                }
            }
        } message: {
            Text("Его очки пропадут из зачёта группы. Профиль и треки остаются у него: вернуться он сможет по коду приглашения.")
        }
        .alert(item: $restoreCode) { issued in
            Alert(
                title: Text("Код возврата: \(issued.code)"),
                message: Text("Для участника «\(issued.name)». На новом телефоне: «Войти по коду возврата» на первом экране (в прежней версии приложения: «Рейтинг» → «Войти по коду»). Действует \(issued.hours) часа, один раз. Прежние телефоны участника после входа отключатся."),
                dismissButton: .default(Text("Понятно"))
            )
        }
        .confirmationDialog("Выдать новый код?", isPresented: $asksNewCode, titleVisibility: .visible) {
            Button("Выдать новый код") {
                Task { await session.newCode() }
            }
        } message: {
            Text("Старый код перестанет работать. Те, кто уже в кубке, останутся.")
        }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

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

    // MARK: - Кубок

    /// Название группы стоит в заголовке экрана, поэтому в карточке его нет.
    private func cupCard(_ cup: CupInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let prize = cup.prize {
                Text("Приз: \(prize)")
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
            HStack(spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("КОД ПРИГЛАШЕНИЯ")
                        .font(Typo.overline)
                        .foregroundStyle(Palette.textSecondary)
                    Text(cup.code)
                        .font(Typo.title1.monospaced())
                        .foregroundStyle(Palette.accentText)
                        .textSelection(.enabled)
                }
                Spacer()
                ShareLink(item: "Заходи в «\(cup.name)» в приложении Idre Cup. Код: \(cup.code)") {
                    chip("Поделиться", symbol: "square.and.arrow.up")
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .background(Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            if !cup.geofence {
                Text("Пробный кубок: спуски считаются где угодно.")
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
    }

    private var peopleCard: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("УЧАСТНИКИ · \(session.people.count) ИЗ 8")
                .font(Typo.overline)
                .foregroundStyle(Palette.textSecondary)
                .padding(.bottom, Spacing.xs)
            ForEach(session.people) { person in
                HStack(spacing: Spacing.m) {
                    AvatarView(person: person, size: 38)
                    Text(person.name)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textPrimary)
                    if person.isAdmin {
                        Text("админ")
                            .font(Typo.caption2)
                            .foregroundStyle(Palette.accentText)
                            .padding(.horizontal, Spacing.s)
                            .padding(.vertical, 3)
                            .background(Palette.accentSoft, in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if session.isAdmin, person.id != session.me?.id {
                        Menu {
                            Button {
                                newName = person.name
                                renamed = person
                            } label: {
                                Label("Переименовать", systemImage: "pencil")
                            }
                            Button {
                                Task { restoreCode = await session.restoreCode(for: person) }
                            } label: {
                                Label("Код возврата", systemImage: "arrow.uturn.backward.circle")
                            }
                            Button {
                                Task { await session.makeAdmin(person) }
                            } label: {
                                Label("Сделать админом", systemImage: "crown")
                            }
                            Button(role: .destructive) {
                                removed = person
                            } label: {
                                Label("Удалить из кубка", systemImage: "trash")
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

    // MARK: - Настройки админа

    private func adminCard(_ cup: CupInfo) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("НАСТРОЙКИ КУБКА")
                .font(Typo.overline)
                .foregroundStyle(Palette.textSecondary)

            DatePicker("Первый день", selection: $firstDay, displayedComponents: .date)
                .font(Typo.subheadline)
                .foregroundStyle(Palette.textPrimary)
                .tint(Palette.accent)
                .environment(\.locale, Format.russian)
            HStack(spacing: Spacing.s) {
                Button {
                    Task { await session.updateCup(["startsOn": Self.dayFormatter.string(from: firstDay)]) }
                } label: {
                    chip(cup.startsOn == nil ? "Задать даты" : "Сохранить дату", symbol: "calendar")
                }
                .buttonStyle(.plain)
                if cup.startsOn != nil {
                    Button {
                        Task { await session.updateCup(["startsOn": NSNull()]) }
                    } label: {
                        chip("Без дат", symbol: "calendar.badge.minus")
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, -5)
            Text(cup.startsOn == nil
                ? "Пока дат нет, в зачёт идут все дни с треками."
                : "Зачёт: \(cup.days) дней подряд, в последний очки удваиваются.")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)

            Toggle(isOn: Binding(
                get: { cup.geofence },
                set: { value in Task { await session.updateCup(["geofence": value]) } }
            )) {
                Text("Считать только в Idre Fjäll")
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
            }
            .tint(Palette.accent)

            Button {
                asksNewCode = true
            } label: {
                chip("Новый код приглашения", symbol: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.plain)
            .padding(.vertical, -5)

            // События сервер запускает сам, 2–3 в день. Здесь можно запустить ещё одно прямо сейчас.
            Menu {
                Button("Случайное") { Task { await session.startEvent(kind: nil) } }
                Button("Новая трасса") { Task { await session.startEvent(kind: "explore") } }
                Button("Побей себя") { Task { await session.startEvent(kind: "best") } }
                Button("Охота на лидера") { Task { await session.startEvent(kind: "hunt") } }
                Button("Двойной счёт") { Task { await session.startEvent(kind: "double") } }
            } label: {
                chip("Запустить событие сейчас", symbol: "bolt.fill")
            }
            .padding(.vertical, -5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
    }
}
