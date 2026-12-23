import PhotosUI
import SwiftUI

// Части детского профиля (Figma, лист «Компоненты · детский профиль», 295:1247).

/// Приложение на телефоне ребёнка: скорость и время на трассах не показываем нигде. Ставит `Session` вместе с профилем.
enum KidMode {
    /// При смене `RootView` строит разделы заново, поэтому вьюхам следить за флагом не нужно.
    /// Помним между запусками: без связи профиль появляется не сразу, а скорость мелькнуть не должна.
    static var hidesSpeed = UserDefaults.standard.bool(forKey: storageKey) {
        didSet { UserDefaults.standard.set(hidesSpeed, forKey: storageKey) }
    }

    private static let storageKey = "kidMode"

    /// Ребёнок без группы: сам он в группу не входит.
    static let noGroup = "В группу вас добавит взрослый, который создал профиль. Дни и медали считаются и без группы."

    /// «58,2 км/ч · 1 420 м · 17 спусков»; у ребёнка — без скорости.
    static func figures(speed: Double, vertical: Double, runs: Int, hidesSpeed: Bool) -> String {
        let rest = "\(Format.meters(vertical)) м · \(runs) \(Format.plural(runs, "спуск", "спуска", "спусков"))"
        return hidesSpeed ? rest : "\(Format.kmh(speed)) км/ч · \(rest)"
    }
}

/// Ребёнок в профиле взрослого: аватар, имя, в группе ли он и сколько телефонов. Figma KidRow 295:1249.
struct KidRow: View {
    let kid: Kid

    var body: some View {
        HStack(spacing: Spacing.m) {
            AvatarView(person: kid.person, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(kid.name)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(caption)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.textSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// «в группе · 1 телефон».
    private var caption: String {
        let group: String
        switch kid.groups.count {
        case 0: group = "без группы"
        case 1: group = "в группе"
        default: group = "в \(kid.groups.count) группах"
        }
        let count = kid.devices.count
        let phones = count == 0 ? "ещё не вошёл" : "\(count) \(Format.plural(count, "телефон", "телефона", "телефонов"))"
        return "\(group) · \(phones)"
    }
}

/// Согласие родителя галочкой. Figma ConsentRow 295:1262.
struct ConsentRow: View {
    let text: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(alignment: .top, spacing: Spacing.m) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22))
                    .foregroundStyle(isOn ? Palette.accent : Palette.textSecondary)
                    .frame(width: 26, height: 26)
                Text(text)
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, Spacing.m)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Код для телефона ребёнка: крупно, со сроком и «Поделиться». Figma KidCodeCard 295:1263.
struct KidCodeCard: View {
    let code: KidCode

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("КОД ДЛЯ ТЕЛЕФОНА РЕБЁНКА")
                .overlineStyle()
                .foregroundStyle(Palette.textSecondary)
            Text(code.spaced)
                .font(Typo.numberL.monospaced())
                .foregroundStyle(Palette.accentText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .textSelection(.enabled)
                .accessibilityLabel(code.code.map(String.init).joined(separator: " "))
            Text("Действует \(code.hours) \(Format.plural(code.hours, "час", "часа", "часов")), один раз")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
            ShareLink(item: "Код для входа в Idre Cup: \(code.spaced). Откройте приложение, нажмите «Войти по коду» и введите его.") {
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
            // Зона нажатия 44 pt, а высота карточки остаётся как в макете.
            .padding(.vertical, -5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// Карточка «кто это» (Figma MeCard 31:120): аватар, «Фото» и «Убрать», поле имени.
struct KidCard<Avatar: View>: View {
    let hasAvatar: Bool
    @Binding var name: String
    /// «Сохранить» рядом с именем: видна, когда имя изменили.
    var onSave: (() -> Void)?
    let onPick: (UIImage) -> Void
    let onRemove: () -> Void
    @ViewBuilder let avatar: () -> Avatar

    @State private var pickedPhoto: PhotosPickerItem?

    var body: some View {
        VStack(spacing: 14) {
            avatar()
            HStack(spacing: Spacing.s) {
                PhotosPicker(selection: $pickedPhoto, matching: .images) {
                    chip("Фото", symbol: "photo")
                }
                .buttonStyle(.plain)
                if hasAvatar {
                    Button(action: onRemove) {
                        chip("Убрать", symbol: "trash")
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, -5)
            HStack(spacing: Spacing.s) {
                TextField("", text: $name, prompt: Text("Имя").foregroundStyle(Palette.textSecondary.opacity(0.7)))
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, Spacing.m)
                    .background(Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                if let onSave {
                    Button(action: onSave) {
                        Text("Сохранить")
                            .font(Typo.caption1)
                            .foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(Palette.accent, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    onPick(image)
                }
                pickedPhoto = nil
            }
        }
    }

    private func chip(_ title: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
            Text(title)
        }
        .font(Typo.caption1)
        .foregroundStyle(Palette.accentText)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Palette.accentSoft, in: Capsule())
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// Шаг «код выдан»: карточка, что с кодом делать, «Готово». Общий у нового профиля и «Получить код». Figma 296:11582.
struct KidCodeStep: View {
    let code: KidCode
    let onDone: () -> Void

    var body: some View {
        Text(code.name)
            .font(Typo.title2)
            .foregroundStyle(Palette.textPrimary)
            .lineLimit(1)
        KidCodeCard(code: code)
        KidNote("На телефоне ребёнка откройте Idre Cup, нажмите «Войти по коду» и введите этот код.")
        IdreButton(title: "Готово", size: .large, action: onDone)
    }
}

/// Пояснение под строками и формами.
struct KidNote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(Typo.footnote)
            .foregroundStyle(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
