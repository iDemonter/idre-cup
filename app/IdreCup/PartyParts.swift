import SwiftUI

// Части игр на вечер (Figma, лист «Компоненты · игры на вечер», 282:1183).

extension View {
    /// Карточка игры: поверхность, поля 16, радиус card.
    func partyCard() -> some View {
        padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// Игра на вкладке «Вечер»: что это, на сколько человек и кнопка. Figma PartyGameCard 282:1196.
/// Между текстом и кнопкой — итоги последней партии или пояснение.
struct PartyGameCard<Extra: View>: View {
    let symbol: String
    let title: String
    let rule: String
    let details: String
    /// nil — начинать нечего: кнопки нет.
    var button: String?
    var kind: IdreButton.Kind = .primary
    var isEnabled = true
    var action: () -> Void = {}
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: Spacing.m) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Palette.accentText)
                    .frame(width: 44, height: 44)
                    .background(Palette.accentSoft, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(title)
                        .font(Typo.headline)
                        .foregroundStyle(Palette.textPrimary)
                    Text(rule)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                    Text(details)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.accentText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            extra()
            if let button {
                IdreButton(title: button, kind: kind, size: .large, action: action)
                    .disabled(!isEnabled)
            }
        }
        .partyCard()
    }
}

/// Строка итогов игры: место, имя, счёт и очки в сегодняшний день кубка.
struct PartyResultRow: View {
    let place: Int
    let name: String
    let score: Int
    /// nil или 0 — прочерк. Колонки нет, если showsPoints выключен.
    var points: Int?
    var showsPoints = true
    var isMe = false

    var body: some View {
        HStack(spacing: Spacing.s) {
            Text("\(place). \(name)")
                .font(Typo.subheadline)
                .foregroundStyle(isMe ? Palette.accentText : Palette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: Spacing.s)
            Text("\(score)")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
                .monospacedDigit()
            if showsPoints {
                Text(pointsText)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.accentText)
                    .monospacedDigit()
                    .frame(width: 34, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var pointsText: String {
        guard let points, points > 0 else { return "—" }
        return "+\(points)"
    }
}

/// Шапка раунда: шаг игры, секунды до конца и полоса времени. Figma RoundHeader 282:1203.
/// В раскрытии вместо секунд — сколько очков принёс вопрос.
struct RoundHeader<Actions: View>: View {
    let step: String
    var left = 0
    /// 0 — таймера на этом шаге нет.
    var total = 0
    var gain: Int?
    /// Меню игры справа: свернуть, дальше, закончить.
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: Spacing.s) {
                Text(step)
                    .overlineStyle()
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: Spacing.s)
                if let gain {
                    Text("+\(gain)")
                        .font(Typo.numberM)
                        .foregroundStyle(Palette.accentText)
                } else if total > 0 {
                    Text(clock)
                        .font(Typo.numberM)
                        .foregroundStyle(left <= 5 ? Palette.error : Palette.accentText)
                        .accessibilityLabel("Осталось \(left) с")
                }
                actions()
            }
            if total > 0 {
                GeometryReader { space in
                    Capsule()
                        .fill(Palette.accent)
                        .frame(width: space.size.width * share)
                        .animation(.linear(duration: 1), value: left)
                }
                .frame(height: 4)
                .background(Palette.raised, in: Capsule())
                .accessibilityHidden(true)
            }
        }
    }

    private var clock: String {
        "\(left / 60):" + String(format: "%02d", left % 60)
    }

    private var share: CGFloat {
        min(1, CGFloat(left) / CGFloat(max(total, 1)))
    }
}

/// Ответ в «Блефе». Figma BluffOption 282:1230, состояния: обычный, выбран, свой, правда, ложь.
struct BluffOption: View {
    enum Kind {
        case plain
        case picked
        case own
        case truth
        case lie
    }

    let text: String
    var caption: String?
    var kind: Kind = .plain

    var body: some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(text)
                    .font(Typo.subheadline)
                    .foregroundStyle(kind == .own ? Palette.textTertiary : Palette.textPrimary)
                if let caption {
                    Text(caption)
                        .font(Typo.caption1)
                        .foregroundStyle(kind == .truth ? Palette.success : Palette.textSecondary)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(symbolColor)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, 14)
        .frame(minHeight: 52)
        .background(tint, in: shape)
        .background(Palette.surface, in: shape)
        .overlay(shape.stroke(border, lineWidth: 1.5))
        .contentShape(shape)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
    }

    private var symbol: String? {
        switch kind {
        case .plain, .own: return nil
        case .picked, .truth: return "checkmark.circle.fill"
        case .lie: return "theatermasks.fill"
        }
    }

    private var symbolColor: Color {
        switch kind {
        case .picked: return Palette.accentText
        case .truth: return Palette.success
        default: return Palette.textSecondary
        }
    }

    private var tint: Color {
        switch kind {
        case .picked: return Palette.accentSoft
        case .truth: return Palette.successSoft
        default: return .clear
        }
    }

    private var border: Color {
        switch kind {
        case .picked: return Palette.accent
        case .truth: return Palette.success
        default: return .clear
        }
    }
}

/// Игрок в сборе и во время вопроса: бледный, пока думает, с галочкой, когда ответил. Figma PlayerChip 282:1245.
struct PlayerChip: View {
    let person: Person
    let isReady: Bool

    var body: some View {
        VStack(spacing: 6) {
            AvatarView(person: person, size: 44)
                .opacity(isReady ? 1 : 0.45)
                .overlay(alignment: .bottomTrailing) {
                    if isReady {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Palette.success)
                            .padding(2)
                            .background(Palette.surface, in: Circle())
                            .offset(x: 4, y: 4)
                    }
                }
            Text(person.name)
                .font(Typo.caption1)
                .foregroundStyle(isReady ? Palette.textPrimary : Palette.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isReady ? "\(person.name), готово" : "\(person.name), ещё думает")
    }
}
