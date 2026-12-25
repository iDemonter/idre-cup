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

/// Экран игры: содержимое прокручивается, кнопки всегда под рукой.
struct PartyPage<Content: View, Actions: View>: View {
    /// Растянуть содержимое на весь экран: Spacer внутри ставит раскрытие по центру.
    var fills = false
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        Group {
            if fills {
                GeometryReader { space in
                    scroll(minHeight: space.size.height)
                }
            } else {
                scroll(minHeight: nil)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Spacing.m) {
                actions()
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.s)
            .background(Palette.base)
        }
    }

    private func scroll(minHeight: CGFloat?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                content()
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.m)
            .frame(minHeight: minHeight, alignment: .top)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

/// Заголовок экрана игры с крестиком справа.
struct PartyTitle: View {
    let overline: String
    let name: String
    let closeLabel: String
    var isBusy = false
    let close: () -> Void

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(overline)
                    .overlineStyle()
                    .foregroundStyle(Palette.textSecondary)
                Text(name)
                    .font(Typo.largeTitle)
                    .foregroundStyle(Palette.textPrimary)
            }
            Spacer(minLength: Spacing.s)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(Palette.raised, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
            .accessibilityLabel(closeLabel)
        }
    }
}

/// Три точки в шапке раунда.
struct PartyMenuLabel: View {
    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Palette.textSecondary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

/// Ссылка на телевизор или для гостей: нажатие открывает «Поделиться».
struct PartyShareRow: View {
    let symbol: String
    let title: String
    let detail: String
    let link: URL

    var body: some View {
        ShareLink(item: link) {
            HStack(spacing: Spacing.m) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.accentText)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Typo.subheadline)
                        .foregroundStyle(Palette.textPrimary)
                    Text(detail)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
            }
            .partyCard()
        }
        .buttonStyle(.plain)
    }
}

/// Сетка фишек игроков.
struct PartyPeopleGrid<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: Spacing.s)], spacing: Spacing.m) {
            content()
        }
    }
}

extension Session {
    /// Участник кубка — со своей картинкой и цветом; гость — только имя.
    func player(_ id: String, _ name: String) -> Person {
        people.first { $0.id == id } ?? Person(id: id, name: name, isAdmin: false, avatar: nil)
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
    enum Status {
        case thinking
        case ready
        /// Отвечать не на что: человек просто вошёл в игру.
        case inGame
    }

    let person: Person
    let status: Status

    var body: some View {
        VStack(spacing: 6) {
            AvatarView(person: person, size: 44)
                .opacity(status == .thinking ? 0.45 : 1)
                .overlay(alignment: .bottomTrailing) {
                    if status == .ready {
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
                .foregroundStyle(status == .thinking ? Palette.textSecondary : Palette.textPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        switch status {
        case .thinking: return "\(person.name), ещё думает"
        case .ready: return "\(person.name), готово"
        case .inGame: return person.name
        }
    }
}
