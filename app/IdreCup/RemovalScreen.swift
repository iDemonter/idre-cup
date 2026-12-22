import SwiftUI

/// Что удаляет админ: кубок или группу. Держит их такими, какими они были при открытии листа:
/// после удаления в `Session` уже другая группа, а лист ещё закрывается.
enum Removal: Identifiable {
    case cup(GroupCup, in: GroupDetail)
    case group(GroupDetail)

    var id: String {
        switch self {
        case .cup(let cup, _): return cup.id
        case .group(let group): return group.id
        }
    }

    var name: String {
        switch self {
        case .cup(let cup, _): return cup.name
        case .group(let group): return group.name
        }
    }

    /// Пропадут чужие результаты: нужно ввести название. То же правило проверяет сервер (`confirm_name`).
    var needsName: Bool {
        switch self {
        case .cup(let cup, let group):
            let isAhead = cup.state == .upcoming && !cup.isUndated
            return !isAhead && cup.members.contains { $0 != group.me.id }
        case .group(let group):
            return group.members.count > 1
        }
    }

    /// Регистр и лишние пробелы не важны.
    func matches(_ typed: String) -> Bool {
        func plain(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        }
        return plain(typed) == plain(name)
    }

    /// Для снимков экрана: `-removal cup|group` открывает подтверждение поверх экрана кубка или группы.
    static func isAsked(_ kind: String) async -> Bool {
        guard UserDefaults.standard.string(forKey: "removal") == kind else { return false }
        try? await Task.sleep(for: .seconds(1))
        return !Task.isCancelled
    }
}

/// Подтверждение удаления кубка или группы: что пропадёт, что останется. Лист поверх экрана кубка или группы.
/// Figma: с названием 252:14284 и 252:14354, без ввода 252:14418. Правила: docs/spec-additions-removal-2026-12.md.
struct RemovalScreen: View {
    let removal: Removal
    /// Удалено: экран под листом закроется следом.
    let onRemoved: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    // Для снимка с введённым названием: -removalName "Idre Cup".
    @State private var typed = UserDefaults.standard.string(forKey: "removalName") ?? ""
    /// Пока лист был открыт, в группу или кубок кто-то вошёл: сервер попросил название.
    @State private var isAskedByServer = false

    private var needsName: Bool { removal.needsName || isAskedByServer }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(title: title, onClose: { dismiss() })
                WarningBanner(text: warning)

                SectionTitle("БУДЕТ УДАЛЕНО")
                card {
                    ForEach(lost, id: \.title) { fact($0, symbol: "trash", tint: Palette.error) }
                }

                SectionTitle("ОСТАНЕТСЯ")
                card {
                    ForEach(kept, id: \.title) { fact($0, symbol: "checkmark", tint: Palette.textSecondary) }
                }

                if needsName {
                    FieldView(label: "Чтобы удалить, введите название: \(removal.name)", prompt: "Название", text: $typed)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                if let problem = session.problem {
                    Text(problem)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.error)
                }

                IdreButton(title: button, symbol: "trash", kind: .destructive, size: .large) {
                    Task { await remove() }
                }
                .disabled(session.isBusy || (needsName && !removal.matches(typed)))
                .padding(.top, 6)

                IdreButton(title: "Отмена", kind: .secondary, size: .large) {
                    dismiss()
                }
                .disabled(session.isBusy)
            }
            .padding(Spacing.screen)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.base.ignoresSafeArea())
        .interactiveDismissDisabled(session.isBusy)
        .onAppear { session.problem = nil }
    }

    private func remove() async {
        let name = needsName ? typed : nil
        let outcome: RemovalOutcome
        switch removal {
        case .cup(let cup, let group): outcome = await session.deleteCup(cup, of: group, confirm: name)
        case .group(let group): outcome = await session.deleteGroup(group, confirm: name)
        }
        switch outcome {
        case .done:
            onRemoved()
            dismiss()
        case .needsName:
            isAskedByServer = true
        case .failed:
            break
        }
    }

    // MARK: - Тексты

    private var title: String {
        switch removal {
        case .cup: return "Удалить кубок?"
        case .group: return "Удалить группу?"
        }
    }

    private var button: String {
        switch removal {
        case .cup: return "Удалить кубок"
        case .group: return "Удалить группу"
        }
    }

    private var warning: String {
        switch removal {
        case .cup(let cup, _): return "Вернуть кубок «\(cup.name)» будет нельзя."
        case .group(let group): return "Вернуть группу «\(group.name)» будет нельзя."
        }
    }

    private struct Fact {
        let title: String
        let caption: String
    }

    private var lost: [Fact] {
        switch removal {
        case .cup:
            return [
                Fact(title: "Таблица и итоги", caption: "Места, очки, майки, короны кубка"),
                Fact(title: "Дуэли, события и игры", caption: "Вместе со ставками"),
            ]
        case .group(let group):
            return [
                Fact(title: "Все кубки группы", caption: "Таблицы, итоги, дуэли, события"),
                Fact(
                    title: "Участники и код",
                    caption: group.members.count > 1
                        ? "Из группы выйдут все: \(GroupFormat.people(group.members.count))"
                        : "Войти по коду будет нельзя"
                ),
                Fact(title: "Зачёт и короны сезона", caption: "Таблица этой группы"),
            ]
        }
    }

    private var kept: [Fact] {
        let rides = Fact(title: "Треки, дни и «Мои сезоны»", caption: "У каждого участника")
        switch removal {
        case .cup: return [rides, Fact(title: "Группа", caption: "Участники, код, зачёт сезона")]
        case .group: return [rides]
        }
    }

    // MARK: - Части (как в `DeleteProfileScreen`)

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }

    private func fact(_ fact: Fact, symbol: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(fact.title)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                Text(fact.caption)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Красная текстовая кнопка внизу экрана: «Удалить кубок», «Удалить группу», «Выйти из группы».
struct RemovalLink: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typo.body)
                .foregroundStyle(Palette.error)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
