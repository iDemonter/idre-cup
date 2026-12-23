import SwiftUI

/// Нижняя панель: три вкладки вне кубка, пять во время кубка. Первые три места не меняются. Figma HomeSectionBar 255:9233.
struct HomeSectionBar: View {
    let tabs: [RootView.Screen]
    @Binding var section: RootView.Screen
    /// Сколько вызовов на дуэль ждут ответа.
    let duelCalls: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.self) { item in
                tab(item)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        // Предложение 1: таб-бар — плавающая стеклянная капсула, контент уходит под неё.
        // iOS 26 — Liquid Glass, iOS 18 — ultraThinMaterial (glassBackground в Tokens.swift).
        .glassBackground(in: Capsule())
        .overlay(Capsule().stroke(Palette.glassStroke, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.25), radius: 12, y: 4)
        .padding(.horizontal, Spacing.l)
        .padding(.bottom, 4)
        .background(alignment: .bottom) {
            // Список уходит под панель в темноту, а не просвечивает сквозь подписи. На карте фон не нужен.
            if section != .map {
                LinearGradient(colors: [Palette.base.opacity(0), Palette.base], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
            }
        }
        // Кубок начался или закончился: вкладки справа появляются и уходят плавно.
        .animation(.snappy, value: tabs)
    }

    private func tab(_ item: RootView.Screen) -> some View {
        let isActive = item == section
        let isCalled = item == .duels && duelCalls > 0
        return Button {
            section = item
        } label: {
            VStack(spacing: 3) {
                Image(systemName: item.symbol)
                    .font(.system(size: 17, weight: .bold))
                    // Предложение 5: флажки покачиваются, пока ждёт вызов на дуэль.
                    .symbolEffect(.wiggle, options: .repeating, isActive: isCalled)
                    .frame(width: 56, height: 30)
                    .background(isActive ? Palette.accentSoft : Color.clear, in: Capsule())
                    .overlay(alignment: .topTrailing) {
                        // Кто-то вызвал на дуэль и ждёт ответа.
                        if isCalled {
                            Image(systemName: "circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(Palette.error)
                                .symbolEffect(.pulse, options: .repeating)
                                .offset(x: -8, y: 2)
                        }
                    }
                Text(item.title)
                    .font(Typo.caption2)
            }
            // На стекле — только textPrimary и accentText (контраст поверх карты).
            .foregroundStyle(isActive ? Palette.accentText : Palette.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
