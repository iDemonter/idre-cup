import SwiftUI

/// Карточка для того, кто катается без группы: что даёт группа и две кнопки. Figma JoinGroupCard 151:1083.
struct JoinGroupCard: View {
    let onCreate: () -> Void
    let onJoin: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Image(systemName: "person.3.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.accentText)
                .frame(width: 48, height: 48)
                .background(Palette.accentSoft, in: Circle())
            Text("Катайтесь вместе")
                .font(Typo.title3)
                .foregroundStyle(Palette.textPrimary)
            Text("Соберите семью или друзей в группу: общий зачёт сезона, кубки и дуэли. Личные цифры и треки остаются вашими.")
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: Spacing.s) {
                IdreButton(title: "Создать группу", symbol: "plus", action: onCreate)
                IdreButton(title: "Войти по коду", kind: .secondary, action: onJoin)
            }
            .padding(.top, Spacing.xs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.screen)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
    }
}
