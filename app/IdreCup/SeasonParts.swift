import SwiftUI

// Части раздела «Мои сезоны» (Figma, лист «Компоненты · профиль, группа, кубок», 151:977).

/// Личный рекорд: что за рекорд, значение, где и когда. Нажатие открывает день или трассу. Figma RecordRow 151:1026.
struct RecordRow: View {
    let symbol: String
    let title: String
    let value: String
    let place: String
    let date: String

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.accentText)
                .frame(width: 36, height: 36)
                .background(Palette.accentSoft, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                Text(value)
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                Text(place)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                Text(date)
                    .font(Typo.caption2)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.textSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, Spacing.m)
        .frame(minHeight: 44)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Строка дня, трассы или прохода: название, подпись и справа время либо шеврон. Figma SeasonDayRow 50:720.
struct SeasonDayRow: View {
    let title: String
    let caption: String
    /// Время справа: «0:52,0».
    var value: String?
    var chevron = false

    var body: some View {
        HStack(spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(caption)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let value {
                Text(value)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.accentText)
                    .monospacedDigit()
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.accentText)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Показатель в ряду итогов: значок, число, подпись. Figma StatTile 28:224.
struct StatTile: View {
    let symbol: String
    let value: String
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.textSecondary)
                .frame(height: 18)
            Text(value)
                .font(Typo.title3)
                .foregroundStyle(Palette.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(caption)
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Подсказка на мягком акценте: значок и текст. Figma NoticeBanner 25:214, тип «Подсказка».
struct HintBanner: View {
    var symbol = "info.circle.fill"
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
            Text(text)
                .font(Typo.caption1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Palette.accentText)
        .padding(Spacing.m)
        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }
}

/// «Показать все 6 дней»: раскрывает список целиком.
struct ShowAllButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typo.body)
                .foregroundStyle(Palette.accentText)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Архив не загрузился: нет связи или сервер ответил ошибкой. Кнопка пробует ещё раз.
struct ArchiveFailureView: View {
    let failure: ApiFailure
    let retry: () -> Void

    private var isOffline: Bool { failure.code == "network" }
    /// Сервер ответил, но ответ не разобран: дело не в интернете, а в версии приложения или сервера.
    private var isUnreadable: Bool { failure.code == Archive.unreadable }

    private var title: String {
        if isOffline { return "Нет связи" }
        return isUnreadable ? "Не удалось прочитать ответ" : "Не удалось загрузить"
    }

    private var text: String {
        if isOffline {
            return "Дни и медали хранятся на сервере. Проверьте интернет и попробуйте ещё раз: записанные дни никуда не денутся."
        }
        if isUnreadable {
            return "Интернет работает, но приложение не поняло ответ сервера. Обновите приложение; записанные дни никуда не денутся."
        }
        return failure.message
    }

    var body: some View {
        EmptyState(
            symbol: isOffline ? "wifi.slash" : "exclamationmark.triangle",
            title: title,
            text: text,
            button: "Попробовать ещё раз",
            action: retry
        )
    }
}

extension Archive {
    /// Цвет трассы по сложности; без сложности — серо-синий, как на карте.
    static func color(difficulty: String?) -> Color {
        switch difficulty {
        case "green": return Palette.pisteGreen
        case "blue": return Palette.pisteBlue
        case "red": return Palette.pisteRed
        case "black": return Palette.pisteBlack
        default: return Palette.textTertiary
        }
    }

    /// «1 420 м · 17 спусков · 58,2 км/ч»; на телефоне ребёнка — без скорости.
    static func dayFigures(_ day: RideDay) -> String {
        let figures = "\(Format.meters(day.vertical)) м · \(day.runs) \(Format.plural(day.runs, "спуск", "спуска", "спусков"))"
        return KidMode.hidesSpeed ? figures : "\(figures) · \(Format.kmh(day.topSpeed)) км/ч"
    }

    /// «6 дней».
    static func daysCount(_ count: Int) -> String {
        "\(count) \(Format.plural(count, "день", "дня", "дней"))"
    }

    /// «7 проходов».
    static func passesCount(_ count: Int) -> String {
        "\(count) \(Format.plural(count, "проход", "прохода", "проходов"))"
    }
}
