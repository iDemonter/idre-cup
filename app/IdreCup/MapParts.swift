import SwiftUI

// Общие части карты (MapScreen) и режима «Где вы живёте?» (HomePlacingScreen).

/// Круглая кнопка на карте: «Вид» 48 pt, «Где я» 56 pt — попасть можно и в перчатке. Figma MapControlButton 31:296.
/// Это только вид: нажатие — у Button или Menu снаружи.
struct MapControlButton: View {
    let symbol: String
    let size: CGFloat
    var font: Font = Typo.headline

    var body: some View {
        Image(systemName: symbol)
            .font(font)
            .foregroundStyle(Palette.accentText)
            .frame(width: size, height: size)
            .glassBackground(in: Circle())
            .overlay(Circle().stroke(Palette.glassStroke, lineWidth: 1))
            .contentShape(Circle())
    }
}

/// «Где я» справа над нижней панелью. Слева от кнопки на четыре секунды появляется, что пошло не так.
struct MapMeButton: View {
    @Binding var note: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: Spacing.s) {
            if let note {
                Text(note)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.horizontal, Spacing.m)
                    .frame(minHeight: 44)
                    .glassBackground(in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    .transition(.opacity)
            }
            Button(action: action) {
                MapControlButton(symbol: "location.fill", size: 56, font: Typo.title3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Показать, где я")
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, Spacing.l)
        .task(id: note) {
            guard note != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { withAnimation { note = nil } }
        }
    }
}

/// Кнопка в ряду нижней панели: зона, жильё, район посёлка. Figma MapChip 25:225.
struct MapChip: View {
    enum Kind {
        case regular
        case selected
        case home
    }

    let title: String
    var kind: Kind = .regular
    let action: () -> Void

    private var ink: Color {
        switch kind {
        case .regular: return Palette.textPrimary
        case .selected: return Palette.onAccent
        case .home: return Palette.accentText
        }
    }

    private var fill: Color {
        switch kind {
        case .regular: return Palette.raised
        case .selected: return Palette.accent
        case .home: return Palette.accentSoft
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if kind == .home {
                    Image(systemName: "house.fill")
                        .font(.system(size: 11, weight: .bold))
                }
                Text(title)
            }
            .font(Typo.subheadline)
            .foregroundStyle(ink)
            .padding(.horizontal, Spacing.l)
            .frame(minHeight: 44)
            .background(fill, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Крестик карточки: 44 pt. Figma IconButton 25:233.
struct CardCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(Typo.subheadline)
                .foregroundStyle(Palette.textPrimary)
                .frame(width: 44, height: 44)
                .background(Palette.raised, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Закрыть карточку")
    }
}

extension View {
    /// Плавающая стеклянная панель внизу карты. Figma MapBottomPanel 106:613.
    func mapPanel() -> some View {
        padding(.vertical, Spacing.m)
            .glassBackground(in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous).stroke(Palette.glassStroke, lineWidth: 1))
            .padding(.horizontal, Spacing.m)
            .padding(.bottom, Spacing.s)
    }

    /// Затемнение под шапкой карты: часы и название читаются на снегу.
    func mapHeaderShade() -> some View {
        background(
            LinearGradient(
                colors: [Palette.base.opacity(0.95), Palette.base.opacity(0.0)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .top)
        )
    }
}
