import SwiftUI

/// Вид кнопки `IdreButton` (Figma IdreButton 25:60): обычная, нажатая и неактивная.
/// Неактивное состояние рисует сам стиль, поэтому снаружи нужен только `.disabled`. Стиль `.plain`
/// при `.disabled` приглушает кнопку ещё раз, и вместе с `.opacity(0.4)` надпись почти пропадала.
struct IdreButtonStyle: ButtonStyle {
    var kind: IdreButton.Kind = .primary
    var size: IdreButton.Size = .large
    /// Свой вертикальный отступ там, где кнопка ниже обычной (игры вечера).
    var verticalPadding: CGFloat?

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind, size: size, verticalPadding: verticalPadding)
    }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let kind: IdreButton.Kind
        let size: IdreButton.Size
        let verticalPadding: CGFloat?
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(size == .large ? Typo.headline : Typo.subheadline)
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, minHeight: 20)
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, verticalPadding ?? (size == .large ? Spacing.l : Spacing.m))
                .background(fill, in: shape)
                .overlay {
                    // Большая вторичная кнопка — с тонкой обводкой, как в макете «Отмена».
                    if kind == .secondary, size == .large {
                        shape.stroke(Palette.border, lineWidth: 1.5)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                // Как в макете, прозрачна вся кнопка целиком, а не надпись и подложка по отдельности.
                .compositingGroup()
                .opacity(dimming)
        }

        private var shape: RoundedRectangle {
            RoundedRectangle(cornerRadius: size == .large ? Radius.card : Radius.control, style: .continuous)
        }

        private var fill: Color {
            switch kind {
            case .primary: return configuration.isPressed ? Palette.accentPressed : Palette.accent
            case .secondary: return Palette.raised
            case .destructive: return Palette.error
            }
        }

        private var ink: Color {
            switch kind {
            case .primary: return Palette.onAccent
            case .secondary: return Palette.textPrimary
            case .destructive: return Palette.personInk
            }
        }

        /// Неактивная — 0,4, как в макете. У основной нажатие меняет цвет подложки; остальные слегка гаснут.
        private var dimming: Double {
            if !isEnabled { return 0.4 }
            return configuration.isPressed && kind != .primary ? 0.7 : 1
        }
    }
}
