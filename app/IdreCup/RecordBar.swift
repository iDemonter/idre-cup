import SwiftUI

/// Запись на «Главной» (Figma: RecordBar 97:568): состояние крупно, кнопки 60 pt — попасть в перчатке.
/// Честно говорит, если телефон потерял GPS: иначе запись «идёт», а спусков нет.
struct RecordBar: View {
    @ObservedObject var tracker: Tracker

    private struct Look {
        let title: String
        let note: String
        let dot: Color
    }

    private func look(at now: Date) -> Look {
        if tracker.isPaused {
            return Look(title: "Пауза", note: "спуски не считаются", dot: Palette.textSecondary)
        }
        if tracker.isDozing {
            return Look(title: "Запись дремлет", note: "до движения", dot: Palette.warning)
        }
        if tracker.lacksPrecision {
            return Look(title: "Место неточное", note: "трека не будет", dot: Palette.warning)
        }
        // Точки прошлого куска записи не в счёт: ждём новых с момента включения.
        let since = tracker.recordingSince ?? now
        let last = max(tracker.lastPoint ?? since, since)
        if now.timeIntervalSince(last) > 60 {
            return Look(title: "Нет сигнала GPS", note: "с \(Format.clock(last))", dot: Palette.warning)
        }
        if (tracker.lastPoint ?? .distantPast) < since {
            return Look(title: "Запись идёт", note: "ищу GPS", dot: Palette.warning)
        }
        return Look(title: "Запись идёт", note: tracker.firstPoint.map { "с \(Format.clock($0))" } ?? "", dot: Palette.error)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let state = look(at: context.date)
            VStack(alignment: .leading, spacing: Spacing.m) {
                HStack(spacing: Spacing.s) {
                    Circle()
                        .fill(state.dot)
                        .frame(width: 14, height: 14)
                    Text(state.title)
                        .font(Typo.title2)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(state.note)
                        .font(Typo.subheadline)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: Spacing.s) {
                    if tracker.isPaused {
                        button("Продолжить", symbol: "record.circle", filled: true) { tracker.start() }
                    } else {
                        button("Пауза", symbol: "pause.fill", filled: false) { tracker.pause() }
                    }
                    button("Стоп", symbol: "stop.fill", filled: false) { tracker.stop() }
                }
            }
            .padding(Spacing.l)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous)
                    .stroke(tracker.isRecording ? Palette.accent : Palette.border, lineWidth: tracker.isRecording ? 2 : 1)
            )
        }
    }

    private func button(_ title: String, symbol: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(Typo.headline)
                .foregroundStyle(filled ? Palette.onAccent : Palette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(filled ? Palette.accent : Palette.raised, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
