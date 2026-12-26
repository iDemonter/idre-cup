import SwiftUI

/// Главный блок дня на «Главной» (предложение 3, Figma DayHero 42:451): скорость крупно, под ней перепад, спуски и километры.
/// Цифры меняются плавно (numericText).
struct DayHero: View {
    enum Mode {
        case recording, paused, off
    }

    let state: Mode
    let stats: DayStats

    private var hasRuns: Bool { stats.runs > 0 }

    private var status: String {
        // Идёт ли запись, крупно пишет RecordBar: здесь только о чём цифры.
        state == .off ? "Итог дня" : "Сегодня"
    }

    var body: some View {
        Group {
            if state == .off { full } else { compact }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.l + 2)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        .animation(.snappy, value: stats.topSpeed)
        .animation(.snappy, value: stats.vertical)
        .animation(.snappy, value: stats.runs)
        .animation(.snappy, value: state)
    }

    /// На склоне крупная скорость — у последнего спуска (RideCard). Здесь весь день одной строкой,
    /// чтобы цифры были видны над панелью вкладок без прокрутки.
    private var compact: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(status)
                .font(Typo.subheadline)
                .foregroundStyle(Palette.textSecondary)
            HStack(alignment: .top, spacing: Spacing.m) {
                if !KidMode.hidesSpeed {
                    figure(hasRuns ? Format.kmh(stats.topSpeed) : "—", "макс. км/ч", value: stats.topSpeed)
                    Spacer(minLength: 0)
                }
                figure(Format.meters(stats.vertical), "м перепада", value: stats.vertical)
                Spacer(minLength: 0)
                figure(String(stats.runs), Format.plural(stats.runs, "спуск", "спуска", "спусков"), value: Double(stats.runs))
                Spacer(minLength: 0)
                figure(Format.km(stats.runDistance), "км", value: stats.runDistance)
            }
        }
    }

    private var full: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(status)
                .font(Typo.subheadline)
                .foregroundStyle(Palette.textSecondary)
            if KidMode.hidesSpeed {
                lead(Format.meters(stats.vertical), "м перепада", value: stats.vertical)
            } else {
                lead(Format.kmh(hasRuns ? stats.topSpeed : 0), "км/ч", value: stats.topSpeed)
                Text(hasRuns ? "максимум за день, держали 3 секунды" : "скорость появится после первого спуска")
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }
            HStack(alignment: .top, spacing: Spacing.xl) {
                if !KidMode.hidesSpeed {
                    figure(Format.meters(stats.vertical), "м перепада", value: stats.vertical)
                }
                figure(String(stats.runs), Format.plural(stats.runs, "спуск", "спуска", "спусков"), value: Double(stats.runs))
                figure(Format.km(stats.runDistance), "км", value: stats.runDistance)
            }
            .padding(.top, Spacing.s)
        }
    }

    /// Главная цифра дня: скорость, а на телефоне ребёнка — перепад. Figma 42:451 и 295:1385.
    private func lead(_ text: String, _ unit: String, value: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Text(text)
                .font(.system(size: 96, weight: Typo.weightNumber, design: Typo.design).monospacedDigit())
                .foregroundStyle(Palette.accentText)
                .opacity(hasRuns ? 1 : 0.35)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .contentTransition(.numericText(value: value))
            Text(unit)
                .font(Typo.title3)
                .foregroundStyle(Palette.textSecondary)
        }
    }

    private func figure(_ text: String, _ unit: String, value: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text)
                .font(Typo.numberL)
                .foregroundStyle(Palette.textPrimary)
                .contentTransition(.numericText(value: value))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(unit)
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}
