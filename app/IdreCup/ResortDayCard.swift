import SwiftUI

// «Сегодня на курорте» на «Главной» (Figma, раздел 21 — 332:11638): ResortDayCard 324:1291, ProgramRow 324:1230.
// Правила — docs/spec-additions-resort-day-2026-12.md.

/// Ближайшие события курорта, до трёх. Нажатие открывает весь день.
struct ResortDayCard: View {
    /// «Сегодня на курорте» или «Завтра на курорте».
    let title: String
    let events: [ResortEvent]
    /// Сколько событий не поместилось.
    let more: Int
    /// День этих событий и который час: по ним видно, что уже идёт.
    let day: String
    let now: ResortClock
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title)
                        .overlineStyle()
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(more > 0 ? "ещё \(more)" : "весь день")
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.textTertiary)
                }
                ForEach(events, id: \.key) { event in
                    ProgramRow(event: event, state: event.state(on: day, at: now))
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.top, Spacing.l)
            .padding(.bottom, 10)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Событие курорта строкой: когда, что, где и для кого, цена и бронь. Идущее — акцентом, прошедшее бледнее.
struct ProgramRow: View {
    let event: ResortEvent
    let state: ResortEvent.State

    private var isRunning: Bool { state == .running }

    /// «идёт» важнее брони: записываться уже поздно.
    private var tag: String? {
        if isRunning { return "идёт" }
        return event.booking == nil ? nil : "бронь"
    }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ResortClock.short(event.start))
                    .font(Typo.subheadline)
                    .foregroundStyle(isRunning ? Palette.accentText : Palette.textPrimary)
                if let end = event.end {
                    Text("до \(ResortClock.short(end))")
                        .font(Typo.caption1)
                        .foregroundStyle(isRunning ? Palette.accentText : Palette.textSecondary)
                }
            }
            .fixedSize()
            .frame(minWidth: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                Text(event.whereLine)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                if let price = event.price {
                    Text(price)
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.textPrimary)
                }
                if let tag {
                    Text(tag)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.accentText)
                }
            }
            .fixedSize()
            .padding(.top, 1)
        }
        .padding(.vertical, 6)
        .opacity(state == .past ? 0.45 : 1)
    }
}
