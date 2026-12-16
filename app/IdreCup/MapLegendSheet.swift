import SwiftUI

/// «Что на карте»: цвета и формы трасс, значки подъёмников, источники и версия (Figma: MapLegendSheet 97:619).
/// Раньше всё это постоянно занимало низ карты. Открывается из меню вида.
struct MapLegendSheet: View {
    /// «41 трасса · Himmelfjäll 25».
    let summary: String
    let source: String

    private static let difficulties: [(id: String, color: Color, title: String)] = [
        ("green", Palette.pisteGreen, "очень лёгкая"),
        ("blue", Palette.pisteBlue, "лёгкая"),
        ("red", Palette.pisteRed, "средняя"),
        ("black", Palette.pisteBlack, "сложная"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                Text("Что на карте")
                    .font(Typo.title1)
                    .foregroundStyle(Palette.textPrimary)
                Text(summary)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textSecondary)
                VStack(alignment: .leading, spacing: Spacing.m) {
                    ForEach(Self.difficulties, id: \.id) { item in
                        row(item.title) {
                            ShapedPisteBadge(text: "", difficulty: item.id, color: item.color, size: 28)
                        }
                    }
                    row("сегодня закрыта") {
                        ShapedPisteBadge(text: "", difficulty: "blue", color: Palette.pisteBlue, size: 28)
                            .modifier(ClosedMark(isClosed: true))
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.m) {
                    ForEach(LiftKind.allCases, id: \.self) { kind in
                        row(kind.title) {
                            Image(uiImage: LiftIcon.badge(kind))
                                .resizable()
                                .frame(width: 28, height: 28)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Блёклая линия — сегодня закрыто: так пишет сайт курорта. Если он молчит, трасса нарисована как обычно.")
                    Text("Узкая или пунктирная линия — примерная.")
                    Text(source)
                    Text(Self.build)
                }
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
    }

    private func row<Badge: View>(_ title: String, @ViewBuilder badge: () -> Badge) -> some View {
        HStack(spacing: Spacing.m) {
            badge()
            Text(title)
                .font(Typo.body)
                .foregroundStyle(Palette.textPrimary)
        }
    }

    private static var build: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Версия \(version) (\(build))"
    }
}

/// Закрытая сегодня трасса или лифт: бледнее и перечёркнута, чтобы отличать не только по цвету.
struct ClosedMark: ViewModifier {
    let isClosed: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                if isClosed {
                    Rectangle()
                        .fill(Color.white)
                        .frame(height: 2.5)
                        .rotationEffect(.degrees(-45))
                }
            }
            .opacity(isClosed ? 0.6 : 1)
    }
}
