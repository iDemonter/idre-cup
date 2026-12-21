import SwiftUI

/// Плитка с личной цифрой: подпись, число и мини-график по дням. Figma StatChartTile 143:1013.
/// Виды: «Столбики» (перепад или спуски по дням, последний день выделен), «Точки» (дни на склоне), «Число» (с подписью внизу).
struct StatChartTile: View {
    enum Chart: Equatable {
        /// Только число.
        case none
        /// Значения по дням от старых к новым: последний столбик — самый свежий день.
        case bars([Double])
        /// По яркой точке на день на склоне; до восьми в ряд, остальные места бледные.
        case dots(Int)
        /// Подпись под числом: «в движении 9 ч 40 мин».
        case note(String)
    }

    let title: String
    let value: String
    var chart: Chart = .none

    /// Больше столбиков и точек в плитку не входит.
    static let capacity = 8
    private static let chartHeight: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                Text(value)
                    .font(Typo.title1)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
            graph
        }
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .padding(14)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)")
    }

    @ViewBuilder
    private var graph: some View {
        switch chart {
        case .none:
            EmptyView()
        case .bars(let values):
            bars(Array(values.suffix(Self.capacity)))
        case .dots(let count):
            // Ряд всегда полный: дни на склоне яркие, остальные места бледные.
            HStack(spacing: 6) {
                ForEach(0..<Self.capacity, id: \.self) { index in
                    Circle()
                        .fill(Palette.accent.opacity(index < count ? 1 : 0.28))
                        .frame(width: 11, height: 11)
                }
            }
            .frame(height: 11)
        case .note(let text):
            Text(text)
                .font(Typo.caption1)
                .foregroundStyle(Palette.textTertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func bars(_ values: [Double]) -> some View {
        let top = max(values.max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Palette.accent.opacity(index == values.count - 1 ? 1 : 0.28))
                    .frame(width: 12, height: max(4, Self.chartHeight * value / top))
            }
        }
        .frame(height: Self.chartHeight, alignment: .bottom)
    }
}
