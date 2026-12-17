import SwiftUI

/// Большая основная кнопка (Figma IdreButton 25:60, «Основная · Большая»): обычная, нажатая и неактивная.
/// Неактивное состояние рисует сам стиль, поэтому снаружи нужен только `.disabled`. Стиль `.plain`
/// при `.disabled` приглушает кнопку ещё раз, и вместе с `.opacity(0.4)` надпись почти пропадала.
struct IdreButtonStyle: ButtonStyle {
    var verticalPadding: CGFloat = Spacing.l

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, verticalPadding: verticalPadding)
    }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let verticalPadding: CGFloat
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(Typo.headline)
                .foregroundStyle(Palette.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, verticalPadding)
                .background(
                    configuration.isPressed ? Palette.accentPressed : Palette.accent,
                    in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                )
                // Как в макете, прозрачна вся кнопка целиком, а не надпись и подложка по отдельности.
                .compositingGroup()
                .opacity(isEnabled ? 1 : 0.4)
        }
    }
}
