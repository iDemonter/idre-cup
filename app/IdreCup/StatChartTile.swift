import SwiftUI

/// Плитка с личной цифрой: подпись и число. Figma StatChartTile 143:1013, вид «Число».
/// Виды со столбиками и точками появятся вместе с архивом дней (шаг 2): рисовать их пока не из чего.
struct StatChartTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
            Text(value)
                .font(Typo.title1)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
