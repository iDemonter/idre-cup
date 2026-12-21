import Charts
import SwiftUI

/// История по трассе: время каждого прохода от первого к последнему, лучшее выделено. Figma PisteTimeChart 151:1034.
/// Чем ниже точка, тем быстрее проход.
struct PisteTimeChart: View {
    /// Времена проходов от старых к новым, с.
    let times: [Double]
    /// Подписи под графиком: дата первого и последнего прохода («15 нояб.»).
    var from: String?
    var to: String?

    private struct Dot: Identifiable {
        let id: Int
        let seconds: Double
        let isBest: Bool
    }

    /// Больше этого числа точек в строку не входит: остаётся линия и лучший проход.
    private static let dotLimit = 24
    private static let height: CGFloat = 96

    private var best: Double? { times.min() }

    private var marks: [Dot] {
        // Лучший — один: при равном времени более ранний.
        let bestIndex = best.flatMap { times.firstIndex(of: $0) }
        return times.enumerated().map { Dot(id: $0.offset, seconds: $0.element, isBest: $0.offset == bestIndex) }
    }

    /// Запас сверху и снизу, чтобы точки не упирались в края.
    private var range: ClosedRange<Double> {
        let low = times.min() ?? 0
        let high = times.max() ?? 1
        let pad = max((high - low) * 0.25, 1)
        return (low - pad)...(high + pad)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("ВРЕМЯ ПО СПУСКАМ")
                    .overlineStyle()
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: Spacing.s)
                if let best {
                    Text("лучшее \(Format.lap(best))")
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.accentText)
                        .monospacedDigit()
                }
            }
            chart
            HStack {
                Text(from ?? "")
                Spacer(minLength: Spacing.s)
                Text(Archive.passesCount(times.count))
                Spacer(minLength: Spacing.s)
                Text(to ?? "")
            }
            .font(Typo.caption2)
            .foregroundStyle(Palette.textTertiary)
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Время по спускам: \(Archive.passesCount(times.count))\(best.map { ", лучшее \(Format.lap($0))" } ?? "")")
    }

    private var chart: some View {
        let items = marks
        let showsDots = items.count <= Self.dotLimit
        return Chart {
            ForEach(items) { item in
                LineMark(
                    x: .value("Проход", Double(item.id)),
                    y: .value("Время", item.seconds)
                )
                .foregroundStyle(Palette.accent)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            ForEach(items.filter { showsDots || $0.isBest }) { item in
                PointMark(
                    x: .value("Проход", Double(item.id)),
                    y: .value("Время", item.seconds)
                )
                .symbol {
                    dot(isBest: item.isBest)
                }
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Palette.border)
            }
        }
        .chartXScale(domain: -0.4...(Double(max(items.count, 1)) - 0.6))
        .chartYScale(domain: range)
        .chartLegend(.hidden)
        .frame(height: Self.height)
    }

    /// Проход — кольцо, лучший — закрашенная точка покрупнее.
    @ViewBuilder
    private func dot(isBest: Bool) -> some View {
        if isBest {
            Circle()
                .fill(Palette.accent)
                .frame(width: 12, height: 12)
        } else {
            Circle()
                .fill(Palette.surface)
                .frame(width: 8, height: 8)
                .overlay(Circle().stroke(Palette.accent, lineWidth: 2))
        }
    }
}
