import SwiftUI

// Части «Главной» (Figma, лист «Компоненты · короны и главный экран», 254:987).

/// Перепад за сезон крупно, под ним дни, спуски и максимальная скорость. Нажатие открывает «Мои сезоны».
/// Без цифр (`totals == nil`, сервер не ответил) — прочерки. Figma HomeSeasonCard 255:9161.
struct HomeSeasonCard: View {
    let totals: MySeasonReply.Totals?
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                HStack(spacing: Spacing.s) {
                    Text("Перепад за сезон")
                        .font(Typo.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Palette.textSecondary)
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Text(totals.map { Format.meters($0.vertical) } ?? "—")
                        .font(Typo.numberL)
                        .foregroundStyle(Palette.accentText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("м")
                        .font(Typo.headline)
                        .foregroundStyle(Palette.textSecondary)
                }
                HStack(alignment: .top, spacing: Spacing.xl) {
                    figure(totals.map { Format.count($0.days) }, Format.plural(totals?.days ?? 0, "день", "дня", "дней"))
                    figure(totals.map { Format.count($0.runs) }, Format.plural(totals?.runs ?? 0, "спуск", "спуска", "спусков"))
                    if !KidMode.hidesSpeed {
                        figure(totals.map { Format.kmh($0.topSpeed) }, "макс. км/ч")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.l + 2)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Открыть «Мои сезоны»")
    }

    private func figure(_ value: String?, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value ?? "—")
                .font(Typo.numberM)
                .foregroundStyle(Palette.textPrimary)
            Text(unit)
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

/// Последний день другого участника: кто, где, сколько и когда. Не нажимается. Figma GroupNewsRow 255:9169.
struct GroupNewsRow: View {
    let person: Person
    /// «Idre Fjäll · 2 140 м · 14 спусков».
    let caption: String
    /// «вчера».
    let when: String

    var body: some View {
        HStack(spacing: Spacing.m) {
            AvatarView(person: person, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                Text(caption)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(when)
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Первый экран новичка дома: войти по коду друзей или создать свою группу. Figma WelcomeCard 255:9180.
struct WelcomeCard: View {
    let onJoin: () -> Void
    let onCreate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Image(systemName: "person.3.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.accentText)
                .frame(width: 48, height: 48)
                .background(Palette.accentSoft, in: Circle())
                .accessibilityHidden(true)
            Text("Есть код от друзей?")
                .font(Typo.title3)
                .foregroundStyle(Palette.textPrimary)
            Text("Введите его, и вы в группе: общий зачёт сезона, кубок и все на одной карте.")
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            IdreButton(title: "Войти по коду", size: .large, action: onJoin)
            Button(action: onCreate) {
                Text("Создать свою группу")
                    .font(Typo.body)
                    .foregroundStyle(Palette.accentText)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding([.horizontal, .top], Spacing.screen)
        .padding(.bottom, Spacing.m)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
    }
}
