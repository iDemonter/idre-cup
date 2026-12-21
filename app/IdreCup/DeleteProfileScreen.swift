import SwiftUI

/// Удаление профиля: что пропадёт, что останется, и подтверждение. Figma 155:6660.
/// Строки «Мои сезоны и рекорды» из макета здесь пока нет: «Мои сезоны» появятся на шаге 2.
struct DeleteProfileScreen: View {
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: "Профиль", onBack: { dismiss() }, onClose: onClose)

                Text("Удалить профиль?")
                    .font(Typo.title2)
                    .foregroundStyle(Palette.textPrimary)

                WarningBanner(text: "Удаление нельзя отменить. Восстановить данные не сможет никто, в том числе админ группы.")

                SectionTitle("БУДЕТ УДАЛЕНО")
                card {
                    fact(symbol: "trash", tint: Palette.error, title: "Треки, дни и спуски", caption: "За все сезоны, вместе с исходными треками")
                    fact(symbol: "trash", tint: Palette.error, title: "«Мои сезоны» и рекорды", caption: "Итоги, личные рекорды, история по трассам")
                    if !session.groups.isEmpty {
                        fact(symbol: "trash", tint: Palette.error, title: "Место в группах", caption: "\(groupNames): вы пропадёте из зачётов")
                    }
                }

                SectionTitle("ОСТАНЕТСЯ")
                card {
                    fact(symbol: "checkmark", tint: Palette.textSecondary, title: "Группы и кубки остальных", caption: "У других участников ничего не меняется")
                }

                if let problem = session.problem {
                    Text(problem)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.error)
                }

                IdreButton(title: "Удалить профиль и данные", symbol: "trash", kind: .destructive, size: .large) {
                    Task {
                        // После удаления ключа на телефоне нет: приложение само покажет экран входа.
                        if await session.deleteProfile() { onClose() }
                    }
                }
                .disabled(session.isBusy)
                .padding(.top, 6)

                IdreButton(title: "Отмена", kind: .secondary, size: .large) {
                    dismiss()
                }
                .disabled(session.isBusy)
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    /// «Снежная компания, Семья».
    private var groupNames: String {
        // На сервере с группами у группы своё название; на прежнем группа — это кубок.
        (session.groupList?.map(\.name) ?? session.groups.map(\.cup.name)).joined(separator: ", ")
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }

    private func fact(symbol: String, tint: Color, title: String, caption: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                Text(caption)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
