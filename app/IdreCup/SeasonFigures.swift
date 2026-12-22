import SwiftUI

/// Цифры сезона в профиле: дни, перепад, спуски и курорты. Заголовок ведёт в «Мои сезоны». Figma 146:4033.
struct SeasonFigures: View {
    /// «СЕЗОН 2026/27» или «ВСЁ ВРЕМЯ».
    let title: String
    let season: MySeasonReply
    let onOpen: () -> Void

    var body: some View {
        let totals = season.totals
        // Столбики идут от старых дней к новым: последний — самый свежий.
        let byDay = Array(season.days.reversed())
        let columns = [GridItem(.flexible(), spacing: Spacing.l), GridItem(.flexible(), spacing: Spacing.l)]
        VStack(alignment: .leading, spacing: 14) {
            LinkedSectionTitle(title, link: "Мои сезоны", action: onOpen)
            LazyVGrid(columns: columns, spacing: Spacing.l) {
                StatChartTile(title: "Дни на склоне", value: Format.count(totals.days), chart: .dots(totals.days))
                StatChartTile(title: "Перепад", value: "\(Format.meters(totals.vertical)) м", chart: .bars(byDay.map(\.vertical)))
                StatChartTile(title: "Спуски", value: Format.count(totals.runs), chart: .bars(byDay.map { Double($0.runs) }))
                StatChartTile(title: "Курорты", value: Format.count(totals.resorts.count), chart: .note(totals.resorts.map(\.name).joined(separator: ", ")))
            }
        }
    }
}
