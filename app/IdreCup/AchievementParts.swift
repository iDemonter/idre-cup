import SwiftUI

// Части ачивок (Figma, лист «Компоненты · ачивки и плитки с цифрами», 139:4135).

/// Медаль. Закрытая — без цвета и с замком. Рисунки — векторы из Figma (141:1415) в Assets.xcassets/Medals. Figma AchievementBadge 143:878.
struct AchievementBadge: View {
    let medal: String
    var isLocked = false
    let size: CGFloat

    /// Доли от стороны медали, как в компоненте 120×120.
    private static let lockSide: CGFloat = 0.3
    private static let lockGlyph: CGFloat = 0.125

    var body: some View {
        picture
            .frame(width: size, height: size)
            .saturation(isLocked ? 0 : 1)
            .opacity(isLocked ? 0.55 : 1)
            .overlay(alignment: .bottomTrailing) {
                if isLocked { lock }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var picture: some View {
        if UIImage(named: medal) != nil {
            Image(medal)
                .resizable()
                .scaledToFit()
        } else {
            // Сервер знает ачивку, рисунка которой в этой сборке ещё нет.
            Image(systemName: "medal.fill")
                .font(.system(size: size * 0.5))
                .foregroundStyle(Palette.accentText)
        }
    }

    private var lock: some View {
        Image(systemName: "lock.fill")
            .font(.system(size: size * Self.lockGlyph, weight: .semibold))
            .foregroundStyle(Palette.textSecondary)
            .frame(width: size * Self.lockSide, height: size * Self.lockSide)
            .background(Palette.surface, in: Circle())
            .overlay(Circle().stroke(Palette.border, lineWidth: 1))
    }
}

/// Полоса прогресса ачивки.
struct AchievementProgress: View {
    let share: Double

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.raised)
                Capsule().fill(Palette.accent)
                    .frame(width: max(box.size.width * CGFloat(share), 6))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// Ачивка в сетке: медаль, название, дата или прогресс. Figma AchievementCell 143:879.
struct AchievementCell: View {
    let item: Achievement

    var body: some View {
        VStack(spacing: 6) {
            AchievementBadge(medal: item.medal(level: item.level), isLocked: !item.isEarned, size: 72)
            Text(item.name)
                .font(Typo.footnote)
                .foregroundStyle(Palette.textPrimary)
            Text(item.caption)
                .font(Typo.caption2)
                .foregroundStyle(Palette.textTertiary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Ачивка строкой: ближайшая медаль с условием и прогрессом, а пока его нет — с порогом. Figma AchievementRow 143:968.
struct AchievementRow: View {
    let item: Achievement

    var body: some View {
        HStack(spacing: 14) {
            AchievementBadge(medal: item.medal(level: item.level + 1), isLocked: !item.isEarned, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                Text(item.condition)
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let goal = item.goalText {
                    if let share = item.share {
                        HStack(spacing: 10) {
                            AchievementProgress(share: share)
                            Text(goal)
                                .font(Typo.caption1)
                                .foregroundStyle(Palette.textSecondary)
                                .fixedSize()
                        }
                        .padding(.top, 5)
                    } else {
                        Text(goal)
                            .font(Typo.caption1)
                            .foregroundStyle(Palette.textTertiary)
                            .padding(.top, 3)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Витрина в профиле: четыре медали и счётчик. Figma AchievementShelf 255:10589.
struct AchievementShelf: View {
    let reply: AchievementsReply

    private static let places = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text("Ачивки")
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                Spacer()
                Text("\(reply.earned) из \(reply.total)")
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.accentText)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
            }
            HStack(spacing: 0) {
                let items = reply.shelf(Self.places)
                ForEach(items) { item in
                    AchievementBadge(medal: item.medal(level: item.level), isLocked: !item.isEarned, size: 70)
                    if item.id != items.last?.id { Spacer(minLength: 0) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ачивки: \(reply.earned) из \(reply.total)")
    }
}
