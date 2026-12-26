import SwiftUI

/// Новый кубок и правка идущего или будущего: название, даты, курорт, приз и кто едет. Figma 157:7139.
/// Создаёт и правит только админ группы; остальные видят то же самое без кнопок.
/// Состав можно дополнять и после начала, убрать человека — только пока кубок не начался.
/// Старый кубок без дат (Figma 252:14226) открывается без состава: он появляется вместе с датами.
/// Любой кубок отсюда можно удалить (`RemovalScreen`).
struct NewCupScreen: View {
    /// nil — новый кубок; иначе идентификатор кубка группы.
    let cupID: String?
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    @State private var draft = CupDraft()
    /// Форма заполнена из кубка (или значениями по умолчанию): делается один раз, когда группа известна.
    @State private var isFilled = false
    @State private var picksDates = false
    /// Старый кубок без дат, на который попали через «Новый кубок»: пока он есть, второй не создать, поэтому правится он.
    @State private var undatedID: String?
    @State private var removal: Removal?
    @State private var isRemoved = false

    private var editedID: String? { cupID ?? undatedID }
    private var cup: GroupCup? {
        editedID.flatMap { session.group?.findCup($0) }
    }

    private var canEdit: Bool { session.group?.isAdmin == true }
    private var hasStarted: Bool { cup?.state == .running }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: "Группа", onBack: { dismiss() }, onClose: onClose)
                Text(editedID == nil ? "Новый кубок" : "Кубок")
                    .font(Typo.title2)
                    .foregroundStyle(Palette.textPrimary)

                if let group = session.group, editedID == nil || cup != nil {
                    form(group)
                } else if session.group == nil {
                    SkeletonList(rows: 4)
                } else {
                    EmptyState(symbol: "trophy", title: "Кубка нет", text: "Этого кубка в группе больше нет. Вернитесь к списку кубков.")
                }
            }
            .padding(Spacing.screen)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.base.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            session.problem = nil
            fill()
        }
        .onChange(of: session.group?.id) { _, _ in fill() }
        .task {
            if await Removal.isAsked("cup"), let cup, let group = session.group { removal = .cup(cup, in: group) }
        }
        .sheet(item: $removal, onDismiss: { if isRemoved { dismiss() } }) { removal in
            RemovalScreen(removal: removal) { isRemoved = true }
                .environmentObject(session)
                .preferredColorScheme(.dark)
        }
    }

    /// Правка — из кубка; новый — неделя с сегодняшнего дня, первый курорт из списка и вся группа в составе.
    private func fill() {
        guard !isFilled, let group = session.group else { return }
        if cupID == nil { undatedID = group.undatedCup?.id }
        if let editedID = cupID ?? group.undatedCup?.id {
            guard let cup = group.findCup(editedID) else { return }
            draft.name = cup.name
            draft.prize = cup.prize ?? ""
            draft.resort = cup.resort?.id
            draft.members = Set(cup.members)
            if let start = cup.startsOn.flatMap(GroupFormat.picked) {
                draft.startsOn = start
                draft.endsOn = cup.endsOn.flatMap(GroupFormat.picked) ?? start
            } else {
                draft.hasDates = false
                draft.endsOn = draft.startsOn.addingTimeInterval(6 * 86_400)
            }
        } else {
            draft.resort = group.resorts.first?.id
            draft.members = Set(group.members.map(\.id))
            draft.endsOn = draft.startsOn.addingTimeInterval(6 * 86_400)
        }
        isFilled = true
    }

    // MARK: - Форма

    @ViewBuilder
    private func form(_ group: GroupDetail) -> some View {
        if !canEdit {
            HintBanner(text: "Кубок создаёт и правит админ группы. Он же отмечает, кто едет.")
        } else if hasStarted {
            HintBanner(text: "Кубок идёт. В состав можно добавить человека, убрать уже нельзя.")
        }

        Group {
            FieldView(label: "Название", prompt: "Например, «Idre Cup 2027»", text: $draft.name)
            Button {
                withAnimation(.snappy) {
                    picksDates.toggle()
                    draft.hasDates = true
                }
            } label: {
                NavRow(symbol: "calendar", title: "Даты", value: datesText)
            }
            .buttonStyle(.plain)
            if picksDates {
                datePickers
            }
            resortRow(group)
            FieldView(label: "Приз", prompt: "Например, ужин за счёт остальных", text: $draft.prize)
        }
        .disabled(!canEdit)

        // Без дат в кубке вся группа: кто едет, решают вместе с датами.
        if draft.hasDates {
            SectionTitle("КТО ЕДЕТ · \(pickedCount(group)) ИЗ \(group.members.count)")
            lineup(group)
            // Неразрывный пробел: «начала.» одно на строку не уходит. Без него на экране 402 pt слово стояло ровно
            // на границе ширины, и текст терял последнюю строку.
            Text("В таблицу, пары и события попадут только отмеченные. Добавить человека можно и после\u{00A0}начала.")
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let warning {
            Text(warning)
                .font(Typo.caption1)
                .foregroundStyle(Palette.error)
        }
        if canEdit {
            let isReady = warning == nil && !draft.cleanName.isEmpty && !session.isBusy
            IdreButton(title: editedID == nil ? "Создать кубок" : "Сохранить", size: .large) {
                Task {
                    if await session.saveCup(draft, editing: cup) { dismiss() }
                }
            }
            .disabled(!isReady)
            if hasStarted {
                eventMenu
            }
            if let cup {
                RemovalLink(title: "Удалить кубок") { removal = .cup(cup, in: group) }
                    .disabled(session.isBusy)
            }
        }
    }

    /// Что мешает сохранить: ошибка сервера или то, что видно по самой форме.
    private var warning: String? {
        if let problem = session.problem { return problem }
        guard canEdit, draft.hasDates else { return nil }
        guard let length = GroupFormat.length(GroupFormat.iso(draft.startsOn), GroupFormat.iso(draft.endsOn)) else {
            return "Последний день кубка раньше первого."
        }
        if length > 14 { return "Кубок длится не больше 14 дней, а здесь \(length)." }
        if draft.members.isEmpty { return "Отметьте хотя бы одного участника." }
        return nil
    }

    // MARK: - Даты и курорт

    /// «18–24 янв. 2027».
    private var datesText: String {
        guard draft.hasDates else { return "не заданы" }
        return GroupFormat.range(GroupFormat.iso(draft.startsOn), GroupFormat.iso(draft.endsOn)) ?? ""
    }

    private var datePickers: some View {
        VStack(spacing: Spacing.s) {
            DatePicker("Первый день", selection: firstDay, displayedComponents: .date)
            DatePicker("Последний день", selection: $draft.endsOn, in: draft.startsOn..., displayedComponents: .date)
        }
        .font(Typo.subheadline)
        .foregroundStyle(Palette.textPrimary)
        .tint(Palette.accent)
        .environment(\.locale, Format.russian)
        .padding(.horizontal, 14)
        .padding(.vertical, Spacing.s)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }

    /// Первый день сдвинули: длина кубка остаётся прежней, последний день едет следом.
    private var firstDay: Binding<Date> {
        Binding(
            get: { draft.startsOn },
            set: { fresh in
                let shift = fresh.timeIntervalSince(draft.startsOn)
                draft.startsOn = fresh
                draft.endsOn = draft.endsOn.addingTimeInterval(shift)
            }
        )
    }

    /// Курорт — из тех, где кубок сейчас считается. Пока такой один, выбирать не из чего.
    @ViewBuilder
    private func resortRow(_ group: GroupDetail) -> some View {
        let known = group.resorts.first { $0.id == draft.resort }?.name ?? cup?.resort?.name
        if group.resorts.count > 1 {
            Menu {
                ForEach(group.resorts) { resort in
                    Button {
                        draft.resort = resort.id
                    } label: {
                        if resort.id == draft.resort {
                            Label(resort.name, systemImage: "checkmark")
                        } else {
                            Text(resort.name)
                        }
                    }
                }
            } label: {
                NavRow(symbol: "mountain.2.fill", title: "Курорт", value: known)
            }
            .buttonStyle(.plain)
        } else if let known {
            NavRow(symbol: "mountain.2.fill", title: "Курорт", value: known, chevron: false)
        }
    }

    // MARK: - Состав

    private func pickedCount(_ group: GroupDetail) -> Int {
        group.members.filter { draft.members.contains($0.id) }.count
    }

    private func lineup(_ group: GroupDetail) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 78, maximum: 78), spacing: Spacing.l, alignment: .leading)],
            alignment: .leading,
            spacing: Spacing.m
        ) {
            ForEach(group.members) { person in
                let isPicked = draft.members.contains(person.id)
                // В идущем кубке тех, кто уже в составе, не убрать.
                let isLocked = hasStarted && cup?.members.contains(person.id) == true
                if canEdit, !isLocked {
                    Button {
                        if isPicked {
                            draft.members.remove(person.id)
                        } else {
                            draft.members.insert(person.id)
                        }
                    } label: {
                        OpponentCell(person: person, isPicked: isPicked)
                    }
                    .buttonStyle(.plain)
                } else {
                    OpponentCell(person: person, isPicked: isPicked)
                }
            }
        }
    }

    // MARK: - Событие

    /// События сервер запускает сам, 2–3 в день. Админ может запустить ещё одно прямо сейчас.
    private var eventMenu: some View {
        Menu {
            Button("Случайное") { Task { await session.startEvent(kind: nil) } }
            Button("Новая трасса") { Task { await session.startEvent(kind: "explore") } }
            Button("Быстрее себя") { Task { await session.startEvent(kind: "best") } }
            Button("Охота на лидера") { Task { await session.startEvent(kind: "hunt") } }
            Button("Двойной счёт") { Task { await session.startEvent(kind: "double") } }
        } label: {
            NavRow(symbol: "bolt.fill", title: "Запустить событие сейчас", caption: "Сервер запускает 2–3 в день сам", chevron: false)
        }
        .buttonStyle(.plain)
    }
}
