import SwiftUI

// Общие части экранов профиля и группы (Figma, лист «Компоненты · профиль, группа, кубок», 151:977).

/// Шапка листа: слева название корневого экрана или кнопка «назад», справа «закрыть» (IconButton 25:233).
struct SheetNavBar: View {
    /// Название корневого экрана листа. Если задано `back`, вместо него слева кнопка «назад».
    var title: String?
    /// Куда вернёмся: «Профиль».
    var back: String?
    var onBack: (() -> Void)?
    let onClose: () -> Void

    var body: some View {
        HStack {
            if let back, let onBack {
                Button(action: onBack) {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                        Text(back)
                            .font(Typo.body)
                    }
                    .foregroundStyle(Palette.accentText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if let title {
                Text(title)
                    .font(Typo.title2)
                    .foregroundStyle(Palette.textPrimary)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(Palette.raised, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Закрыть")
        }
        .frame(minHeight: 34)
    }
}

/// Надстрочный заголовок раздела: «МОИ ГРУППЫ».
struct SectionTitle: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .overlineStyle()
            .foregroundStyle(Palette.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
    }
}

/// Строка-переход в профиле и формах: значок, название, подпись, значение справа, шеврон. Figma NavRow 151:986.
struct NavRow: View {
    let symbol: String
    let title: String
    var caption: String?
    var value: String?
    var chevron = true

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.accentText)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                if let caption {
                    Text(caption)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let value {
                Text(value)
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, Spacing.m)
        .frame(minHeight: 44)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// Группа в профиле: выбранная отмечена галочкой, нажатие переключает группу. Figma GroupRow 151:1008.
struct GroupRow: View {
    let name: String
    let caption: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "person.3.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.accentText)
                .frame(width: 38, height: 38)
                .background(Palette.accentSoft, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(caption)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Palette.accent)
            } else {
                Circle()
                    .stroke(Palette.border, lineWidth: 1.5)
                    .frame(width: 22, height: 22)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Телефон профиля. Чужой телефон можно отключить. Figma DeviceRow 151:1025.
struct DeviceRow: View {
    let name: String
    let caption: String
    let isCurrent: Bool
    /// «Отключить»: только у другого телефона.
    var onDisconnect: (() -> Void)?

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "iphone")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Palette.textSecondary)
                .frame(width: 28, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(caption)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isCurrent {
                Text("этот")
                    .font(Typo.caption2)
                    .foregroundStyle(Palette.accentText)
                    .padding(.horizontal, Spacing.s)
                    .padding(.vertical, 3)
                    .background(Palette.accentSoft, in: Capsule())
            } else if let onDisconnect {
                Button(action: onDisconnect) {
                    Text("Отключить")
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.error)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Palette.raised, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, isCurrent ? 10 : 5)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }
}

/// Кнопка. Большая: Headline, отступ 16, радиус card. Обычная: Subheadline, отступ 12, радиус control. Figma IdreButton 25:60.
struct IdreButton: View {
    enum Kind {
        case primary
        case secondary
        case destructive
    }

    enum Size {
        case large
        case regular
    }

    let title: String
    var symbol: String?
    var kind: Kind = .primary
    var size: Size = .regular
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: size == .large ? 17 : 15, weight: .semibold))
                }
                Text(title)
                    .font(size == .large ? Typo.headline : Typo.subheadline)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: 20)
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, size == .large ? Spacing.l : Spacing.m)
            .background(fill, in: shape)
            .overlay {
                // Большая вторичная кнопка — с тонкой обводкой, как в макете «Отмена».
                if kind == .secondary, size == .large {
                    shape.stroke(Palette.border, lineWidth: 1.5)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: size == .large ? Radius.card : Radius.control, style: .continuous)
    }

    private var fill: Color {
        switch kind {
        case .primary: return Palette.accent
        case .secondary: return Palette.raised
        case .destructive: return Palette.error
        }
    }

    private var ink: Color {
        switch kind {
        case .primary: return Palette.onAccent
        case .secondary: return Palette.textPrimary
        case .destructive: return Palette.personInk
        }
    }
}

/// Поле ввода с подписью сверху: имя, код приглашения. В фокусе — обводка акцентом. Figma FieldView 25:241.
struct FieldView: View {
    var label: String?
    let prompt: String
    @Binding var text: String
    /// Обводка акцентом: поле, которое нужно заполнить сейчас.
    var isHighlighted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let label {
                Text(label)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Palette.textSecondary.opacity(0.7)))
                .font(Typo.headline)
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, 14)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .stroke(Palette.accent.opacity(isHighlighted ? 1 : 0), lineWidth: 1.5)
                )
        }
    }
}

/// Предупреждение жёлтой плашкой: значок и текст. Figma NoticeBanner 25:214, тип «Предупреждение».
struct WarningBanner: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .bold))
            Text(text)
                .font(Typo.caption1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Palette.onWarning)
        .padding(Spacing.m)
        .background(Palette.warning, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }
}
