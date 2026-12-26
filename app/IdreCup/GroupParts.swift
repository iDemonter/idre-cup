import SwiftUI

// Части экранов группы и кубка (Figma, лист «Компоненты · профиль, группа, кубок», 151:977).

/// Карточка группы: название, состав, код приглашения и «Поделиться». Figma GroupCard 151:1095.
/// Карандаш (свойство «Карандаш») меняет название: он только у админа.
struct GroupCard: View {
    let name: String
    /// «5 участников · вы админ».
    let caption: String
    let code: String
    /// Переименовать группу. nil — карандаша нет.
    var onRename: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("ГРУППА")
                        .overlineStyle()
                        .foregroundStyle(Palette.textSecondary)
                    Text(name)
                        .font(Typo.title3)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(caption)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let onRename {
                    Button(action: onRename) {
                        Image(systemName: "pencil")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Palette.textSecondary)
                            .frame(width: 34, height: 34)
                            .background(Palette.raised, in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Переименовать группу")
                    // Зона нажатия 44 pt, а круг стоит по краю карточки, как в макете.
                    .padding(-5)
                }
            }
            HStack(spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("КОД ПРИГЛАШЕНИЯ")
                        .overlineStyle()
                        .foregroundStyle(Palette.textSecondary)
                    Text(code)
                        .font(Typo.title1.monospaced())
                        .foregroundStyle(Palette.accentText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
                ShareLink(item: "Заходите в группу «\(name)» в приложении Idre Cup. Код приглашения: \(code)") {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 12, weight: .bold))
                        Text("Поделиться")
                            .font(Typo.caption1)
                    }
                    .foregroundStyle(Palette.accentText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Palette.accentSoft, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Зона нажатия 44 pt, а высота блока кода остаётся как в макете.
                .padding(.vertical, -5)
            }
            .padding(14)
            .background(Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
    }
}

/// Кубок в группе: идущий и будущий — с меткой, прошедший — с победителем. Нажатие открывает кубок.
/// Figma CupHistoryRow 151:1082.
struct CupHistoryRow: View {
    let name: String
    /// «18–24 янв. 2027 · Idre Fjäll».
    let caption: String
    /// Метка идущего или будущего кубка: «ДЕНЬ 2 ИЗ 7».
    var badge: String?
    /// Победитель прошедшего кубка.
    var winner: String?

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "trophy.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.accentText)
                .frame(width: 40, height: 40)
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
            if let badge {
                Text(badge)
                    .font(Typo.caption2)
                    .foregroundStyle(Palette.accentText)
                    .padding(.horizontal, Spacing.s)
                    .padding(.vertical, 3)
                    .background(Palette.accentSoft, in: Capsule())
                    .fixedSize()
            } else if let winner {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: CupSymbol.crown)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Palette.accentText)
                    Text(winner)
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                }
                .fixedSize()
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.textSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, Spacing.m)
        .frame(minHeight: 44)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Участник в сетке выбора: аватар и имя, выбранный — на мягком акценте с обводкой. Figma OpponentCell 31:245.
/// В «Новом кубке» так отмечают, кто едет.
struct OpponentCell: View {
    let person: Person
    let isPicked: Bool

    var body: some View {
        VStack(spacing: 6) {
            AvatarView(person: person, size: 52)
            Text(person.name)
                .font(Typo.caption1)
                .foregroundStyle(isPicked ? Palette.accentText : Palette.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, Spacing.xs)
        }
        .frame(width: 78)
        .padding(.vertical, 10)
        .background(isPicked ? Palette.accentSoft : Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous)
                .stroke(Palette.accent.opacity(isPicked ? 1 : 0), lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// Плитка-награда: чей зачёт, кто лучший и с каким результатом. Figma StatTile 28:224 (награда вечера, майка кубка).
struct AwardTile: View {
    let title: String
    let name: String?
    let value: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
                .overlineStyle()
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(name ?? "—")
                .font(Typo.headline)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
            Text(value ?? " ")
                .font(Typo.title2)
                .foregroundStyle(Palette.accentText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Кубка сейчас нет: что идёт вместо него и что будет дальше. Собрана из EmptyState (28:297).
/// Стоит на вкладках «Рейтинг», «Дуэли» и «Вечер», пока в группе нет идущего кубка.
struct NoCupCard: View {
    /// О чём вкладка: «Дуэли идут только во время кубка».
    let text: String
    /// Ближайший кубок группы, если он уже назначен.
    var next: GroupCup?
    var button: String?
    var action: (() -> Void)?

    var body: some View {
        EmptyState(
            symbol: "trophy",
            title: title,
            text: text,
            button: button,
            action: action
        )
    }

    private var title: String {
        guard let next else { return "Кубка сейчас нет" }
        guard let range = GroupFormat.range(next.startsOn, next.endsOn) else { return "«\(next.name)» ещё не начался" }
        return "«\(next.name)»: \(range)"
    }
}
