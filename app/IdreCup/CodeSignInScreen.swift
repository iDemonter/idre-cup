import SwiftUI

/// Вход по коду без Apple ID: код для ребёнка от взрослого или свой код возврата. Figma 296:11780.
/// Для снимков экрана: `-onboarding code`.
struct CodeSignInScreen: View {
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @State private var code = ""

    /// Код диктуют и пишут по-разному: «k7pm 4xrd», «K7PM-4XRD».
    private var clean: String {
        code.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: "Назад", onBack: onClose, onClose: onClose)
                Text("Вход по коду")
                    .font(Typo.title2)
                    .foregroundStyle(Palette.textPrimary)
                KidNote("Код для ребёнка выдаёт взрослый: «Профиль» → «Дети». Сюда же вводят свой код возврата.")
                FieldView(label: "Код из 8 знаков", prompt: "K7PM 4XRD", text: $code, isHighlighted: true)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .submitLabel(.go)
                    .onSubmit(enter)
                if let problem = session.problem {
                    Text(problem)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.error)
                }
                IdreButton(title: "Войти", size: .large, action: enter)
                    .disabled(clean.isEmpty || session.isBusy)
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .onAppear { session.problem = nil }
    }

    private func enter() {
        let entered = clean
        guard !entered.isEmpty, !session.isBusy else { return }
        // После входа ключ на телефоне есть: экран входа вместе с этим листом закрывается сам.
        Task { await session.restore(code: entered) }
    }
}
