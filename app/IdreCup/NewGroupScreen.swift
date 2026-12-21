import SwiftUI

/// Новая группа: создать свою или войти по коду приглашения. Тем же профилем, без нового ключа.
/// Создаётся именно группа: кубок в ней позже заводит админ (`NewCupScreen`).
/// Макеты: Figma 157:6842 «Новая группа» и 157:6881 «Вход по коду · имя занято».
struct NewGroupScreen: View {
    enum Way: String, CaseIterable, Identifiable {
        case create = "Создать"
        case join = "Войти по коду"

        var id: String { rawValue }
    }

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    /// Куда ведёт «назад», когда экран открыт из профиля. nil — экран сам корень листа.
    private let back: String?
    private let onClose: () -> Void
    private let onDone: () -> Void

    @State private var way: Way
    @State private var code: String
    @State private var groupTitle = ""
    @State private var anywhere = false
    /// Имя, которое в группе уже занято. Пока оно есть, показано поле «Имя в этой группе».
    @State private var takenName: String?
    /// Название группы, в которой имя занято: сервер отдаёт его вместе с отказом.
    @State private var takenGroup: String?
    @State private var groupName = ""
    /// Для снимка экрана (-joinCode): запрос на вход уходит сам, один раз.
    @State private var sendsAtOnce: Bool

    init(way: Way, back: String?, onClose: @escaping () -> Void, onDone: @escaping () -> Void) {
        self.back = back
        self.onClose = onClose
        self.onDone = onDone
        // Для снимка экрана: -joinCode XXXXXX открывает «Войти по коду» с этим кодом и сразу отправляет его.
        let asked = UserDefaults.standard.string(forKey: "joinCode")?.trimmingCharacters(in: .whitespaces) ?? ""
        // Тоже для снимка: -groupWay create открывает вкладку «Создать».
        let first: Way = UserDefaults.standard.string(forKey: "groupWay") == "create" ? .create : way
        _way = State(initialValue: asked.isEmpty ? first : .join)
        _code = State(initialValue: asked)
        _sendsAtOnce = State(initialValue: !asked.isEmpty)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let back {
                    SheetNavBar(back: back, onBack: { dismiss() }, onClose: onClose)
                } else {
                    SheetNavBar(onClose: onClose)
                }
                Text("Новая группа")
                    .font(Typo.title2)
                    .foregroundStyle(Palette.textPrimary)
                Picker("", selection: $way) {
                    ForEach(Way.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                switch way {
                case .join: joinForm
                case .create: createForm
                }
            }
            .padding(Spacing.screen)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.base.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { session.problem = nil }
        .onChange(of: way) { _, _ in
            session.problem = nil
        }
        .onChange(of: code) { _, _ in
            // Другой код — другая группа: занятое имя к ней не относится.
            takenName = nil
            takenGroup = nil
        }
        .task(id: session.hasProfile) {
            // Сразу после запуска профиль ещё загружается: ждём его, иначе запросу не с чем идти.
            guard sendsAtOnce, session.hasProfile else { return }
            sendsAtOnce = false
            join()
        }
    }

    // MARK: - Войти по коду

    @ViewBuilder
    private var joinForm: some View {
        FieldView(label: "Код приглашения", prompt: "6 знаков", text: $code)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
        if let takenName {
            WarningBanner(text: takenNote(takenName))
            FieldView(label: "Имя в этой группе", prompt: "Имя", text: $groupName, isHighlighted: true)
                .autocorrectionDisabled()
        }
        problemText
        IdreButton(title: "Войти в группу", size: .large) {
            join()
        }
        .disabled(!isJoinReady || session.isBusy)
        .opacity(isJoinReady && !session.isBusy ? 1 : 0.4)
    }

    /// «В группе «Снежная компания» уже есть Иван». Прежний сервер название группы не отдаёт: тогда без него.
    private func takenNote(_ name: String) -> String {
        let place = takenGroup.map { "В группе «\($0)»" } ?? "В этой группе"
        let start = name.isEmpty ? "\(place) такое имя уже есть." : "\(place) уже есть \(name)."
        return start + " Уточните имя для этой группы: в профиле оно останется прежним."
    }

    private var cleanCode: String {
        code.trimmingCharacters(in: .whitespaces)
    }

    private var cleanGroupName: String {
        groupName.trimmingCharacters(in: .whitespaces)
    }

    private var isJoinReady: Bool {
        guard cleanCode.count >= 6 else { return false }
        guard let takenName else { return true }
        // То же имя сервер отклонит снова: кнопка ждёт, пока его уточнят.
        return !cleanGroupName.isEmpty && cleanGroupName.caseInsensitiveCompare(takenName) != .orderedSame
    }

    /// Первый запрос идёт с именем профиля. Если оно в группе занято — следующий с именем для этой группы.
    private func join() {
        let askedCode = cleanCode
        let askedName = takenName == nil ? nil : cleanGroupName
        Task {
            switch await session.enterGroup(code: askedCode, name: askedName) {
            case .joined:
                onDone()
            case .nameTaken(let group, let name):
                let taken = name ?? askedName ?? session.profile?.name ?? ""
                takenGroup = group
                takenName = taken
                if cleanGroupName.isEmpty { groupName = taken }
            case .failed:
                break
            }
        }
    }

    // MARK: - Создать

    @ViewBuilder
    private var createForm: some View {
        FieldView(label: "Название группы", prompt: "Например, «Снежная компания»", text: $groupTitle)
        if !session.usesGroups {
            // Прежний сервер: группа — это кубок, и пробный режим задаётся при создании.
            Toggle(isOn: $anywhere) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Пробная группа")
                        .font(Typo.subheadline)
                        .foregroundStyle(Palette.textPrimary)
                    Text("Считать спуски где угодно, а не только в Idre Fjäll. Для проверки дома.")
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .tint(Palette.accent)
            .padding(14)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        Text("Вы станете админом. Остальные войдут по коду приглашения. Треки и статистика каждого остаются в его профиле.")
            .font(Typo.footnote)
            .foregroundStyle(Palette.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        problemText
        IdreButton(title: "Создать группу", size: .large) {
            let title = cleanGroupTitle
            Task {
                let done = session.usesGroups
                    ? await session.startGroup(name: title)
                    : await session.createGroup(name: title, anywhere: anywhere)
                if done { onDone() }
            }
        }
        .disabled(cleanGroupTitle.isEmpty || session.isBusy)
        .opacity(!cleanGroupTitle.isEmpty && !session.isBusy ? 1 : 0.4)
    }

    private var cleanGroupTitle: String {
        groupTitle.trimmingCharacters(in: .whitespaces)
    }

    @ViewBuilder
    private var problemText: some View {
        if let problem = session.problem {
            Text(problem)
                .font(Typo.caption1)
                .foregroundStyle(Palette.error)
        }
    }
}
