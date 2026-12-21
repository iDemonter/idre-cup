import SwiftUI

/// «Мои цифры» на вкладке рейтинга без группы: личные цифры текущего сезона из архива дней и ссылка в «Мои сезоны».
/// Figma 154:6480. Пока ответа нет или сервер недоступен, в плитках прочерки.
struct SoloSeasonFigures: View {
    /// Открыть «Мои сезоны».
    let onOpen: () -> Void

    @EnvironmentObject private var session: Session
    @State private var season: MySeasonReply?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: Spacing.s) {
                SectionTitle("МОИ ЦИФРЫ")
                Button(action: onOpen) {
                    HStack(spacing: 2) {
                        Text("Мои сезоны")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.accentText)
                    .padding(.top, 6)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Зона нажатия 44 pt, а строка заголовка остаётся высотой в текст.
                .padding(.vertical, -14)
            }
            HStack(spacing: Spacing.l) {
                StatChartTile(title: "Дни на склоне", value: days, chart: season.map { StatChartTile.Chart.dots($0.totals.days) } ?? StatChartTile.Chart.none)
                StatChartTile(title: "Перепад", value: vertical, chart: bars)
            }
        }
        .task(id: session.profile?.id) {
            await load()
        }
    }

    private var days: String {
        season.map { Format.count($0.totals.days) } ?? "—"
    }

    private var vertical: String {
        season.map { "\(Format.meters($0.totals.vertical)) м" } ?? "—"
    }

    /// Перепад по дням от старых к новым.
    private var bars: StatChartTile.Chart {
        guard let season, !season.days.isEmpty else { return StatChartTile.Chart.none }
        return StatChartTile.Chart.bars(season.days.reversed().map(\.vertical))
    }

    private func load() async {
        guard let list = try? await session.mySeasons(),
              let fresh = try? await session.mySeason(list.current) else { return }
        season = fresh
    }
}
