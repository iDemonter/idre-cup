import SwiftUI

/// Новый профиль ребёнка: имя, по желанию аватар и согласие; потом код для его телефона. Figma 296:11516 и 296:11582.
/// Для снимков экрана: `-profileRoute newKid`, с `-kidCode YES` — сразу шаг с кодом.
struct NewKidScreen: View {
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var picked: UIImage?
    @State private var agrees = false
    @State private var issued: KidCode? = UserDefaults.standard.bool(forKey: "kidCode") ? KidsDemo.code : nil

    private static let avatarSize: CGFloat = 112

    private var trimmed: String {
        name.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: "Профиль", onBack: { dismiss() }, onClose: onClose)
                if let issued {
                    KidCodeStep(code: issued) { dismiss() }
                } else {
                    form
                }
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { session.problem = nil }
    }

    @ViewBuilder
    private var form: some View {
        Text("Профиль ребёнка")
            .font(Typo.title2)
            .foregroundStyle(Palette.textPrimary)
        KidNote(intro)
        KidCard(hasAvatar: picked != nil, name: $name, onPick: { picked = $0 }, onRemove: { picked = nil }) {
            avatar
        }
        ConsentRow(
            text: "Я родитель или опекун этого ребёнка и согласен, что Idre Cup хранит его имя, аватар и данные катания.",
            isOn: $agrees
        )
        if let problem = session.problem {
            Text(problem)
                .font(Typo.caption1)
                .foregroundStyle(Palette.error)
        }
        IdreButton(title: "Создать профиль", size: .large) {
            let entered = trimmed
            let image = picked
            Task { issued = await session.createKid(name: entered, avatar: image) }
        }
        .disabled(trimmed.isEmpty || !agrees || session.isBusy)
        KidNote("За скорость и время ребёнок очков не получает. Возраст приложение не спрашивает.")
    }

    private var intro: String {
        guard let group = session.group?.name ?? session.cup?.name else {
            return "Ребёнок войдёт на своём телефоне по коду, без Apple ID. В группу его можно добавить потом."
        }
        return "Ребёнок войдёт на своём телефоне по коду, без Apple ID, и сразу попадёт в группу «\(group)»."
    }

    private var avatar: some View {
        ZStack {
            if let picked {
                Image(uiImage: picked)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: Self.avatarSize * 0.42, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.raised)
            }
        }
        .frame(width: Self.avatarSize, height: Self.avatarSize)
        .clipShape(Circle())
        .overlay(Circle().stroke(Palette.border, lineWidth: 3))
        .accessibilityHidden(true)
    }
}
