import SwiftUI

/// Тайное задание на «Главной», сразу под записью. Figma MissionCard 282:1279: запечатано, открыто, выполнено.
/// Текст виден только после нажатия: его не должны прочесть через плечо.
struct MissionCard: View {
    @EnvironmentObject private var session: Session
    @ObservedObject var day: MissionDay
    let mission: Mission

    @Environment(\.scenePhase) private var scenePhase
    @State private var isOpen = MissionDemo.mode == .open
    @State private var asksDone = false
    @State private var asksToReplace = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: Spacing.m) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(mission.done ? Palette.success : Palette.accentText)
                    .frame(width: 44, height: 44)
                    .background(mission.done ? Palette.successSoft : Palette.accentSoft, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Тайное задание")
                        .overlineStyle()
                        .foregroundStyle(Palette.textSecondary)
                    Text(title)
                        .font(Typo.headline)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(caption)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            if let failure = day.failure {
                Text(failure)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.error)
            }
            if !mission.done {
                buttons
            }
        }
        .partyCard()
        .animation(.snappy, value: isOpen)
        // Свернули приложение или открыли переключатель программ — текста уже нет.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, MissionDemo.mode == nil { isOpen = false }
        }
        .alert("Задание выполнено?", isPresented: $asksDone) {
            Button("Выполнено") { act(.done) }
            Button("Ещё нет", role: .cancel) {}
        } message: {
            Text("Вернуть отметку нельзя. Вечером об этом спросят при всех.")
        }
        .alert("Заменить задание?", isPresented: $asksToReplace) {
            Button("Заменить") { act(.replace) }
            Button("Оставить это", role: .cancel) {}
        } message: {
            Text("Заменить можно один раз за день.")
        }
    }

    @ViewBuilder
    private var buttons: some View {
        if isOpen {
            HStack(spacing: Spacing.s) {
                if mission.canReplace {
                    IdreButton(title: "Заменить", kind: .secondary) { asksToReplace = true }
                }
                IdreButton(title: "Выполнено") { asksDone = true }
            }
            .disabled(day.isBusy)
        } else {
            IdreButton(title: "Открыть", kind: .secondary) { isOpen = true }
        }
    }

    private var symbol: String {
        if mission.done { return "checkmark.circle.fill" }
        return isOpen ? "envelope.open.fill" : "envelope.fill"
    }

    private var title: String {
        if mission.done { return "Выполнено" }
        return isOpen ? mission.text : "Задание на сегодня пришло"
    }

    private var caption: String {
        if mission.done { return "Не выдайте себя до вечера." }
        return isOpen ? "Вечером все будут угадывать, чьё оно." : "Откройте, когда никто не смотрит."
    }

    private func act(_ step: MissionDay.Step) {
        Task { await day.act(session, step) }
    }
}
