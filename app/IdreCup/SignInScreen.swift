import AuthenticationServices
import PhotosUI
import SwiftUI

/// Вход при первом запуске: «Войти через Apple», затем имя и аватар. После этого приложение работает без группы.
/// Figma: «Вход · первый запуск» 154:6410 и «Имя и аватар» 154:6449.
///
/// Для снимков экрана: `-onboarding welcome` и `-onboarding name` (экран показывает `RootView`),
/// `-onboardingName Иван` подставляет имя на втором шаге.
struct SignInScreen: View {
    @EnvironmentObject private var session: Session

    /// Предпросмотр шага «имя и аватар» без настоящего входа.
    private let previewsName = UserDefaults.standard.string(forKey: "onboarding") == "name"

    var body: some View {
        Group {
            if session.awaitsName || previewsName {
                SignInNameStep()
            } else {
                SignInWelcomeStep()
            }
        }
        .background(Palette.base.ignoresSafeArea())
    }
}

// MARK: - Приветствие

/// Шаг 1: что это за приложение и кнопка «Войти через Apple». Figma 154:6410.
private struct SignInWelcomeStep: View {
    @EnvironmentObject private var session: Session

    @State private var asksCode = false
    @State private var code = ""

    private static let privacyURL = URL(string: "https://github.com/iDemonter/idre-cup/blob/main/docs/privacy.md")

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    intro
                    Spacer(minLength: Spacing.xl)
                    entry
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.bottom, Spacing.screen)
                .frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .alert("Код возврата", isPresented: $asksCode) {
            TextField("Код из 8 знаков", text: $code)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            Button("Войти") {
                let entered = code.trimmingCharacters(in: .whitespaces).uppercased()
                code = ""
                guard !entered.isEmpty else { return }
                Task { await session.restore(code: entered) }
            }
            Button("Отмена", role: .cancel) {
                code = ""
            }
        } message: {
            Text("Код выдаётся в профиле на прежнем телефоне («Вход и устройства») или админом группы.")
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Трекер катания")
                .overlineStyle()
                .foregroundStyle(Palette.textSecondary)
            Text("Idre Cup")
                .font(Typo.largeTitle)
                .foregroundStyle(Palette.textPrimary)
            Text("Ваши дни на склоне, спуски и рекорды — сезон за сезоном, на любом курорте.")
                .font(Typo.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: Spacing.l) {
                feature("figure.skiing.downhill", title: "Запись и карта", caption: "Трек, трассы и подъёмники курорта")
                feature("chart.bar.fill", title: "Мои сезоны", caption: "Статистика и личные рекорды за годы")
                feature("person.3.fill", title: "Группа и кубок", caption: "Зачёт с семьёй и друзьями — когда захотите")
            }
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 56)
    }

    private func feature(_ symbol: String, title: String, caption: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.accentText)
                .frame(width: 44, height: 44)
                .background(Palette.accentSoft, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                Text(caption)
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var entry: some View {
        VStack(spacing: Spacing.m) {
            if let problem = session.problem {
                Text(problem)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.error)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }

            AppleSignInButton {
                Task { await session.signInWithApple() }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .allowsHitTesting(!session.isBusy)
            .opacity(session.isBusy ? 0.6 : 1)

            Text("Вход нужен, чтобы профиль и история не терялись при смене телефона. Группа и код приглашения не требуются.")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)

            VStack(spacing: 0) {
                if let url = Self.privacyURL {
                    Link(destination: url) {
                        Text("Политика конфиденциальности")
                            .font(Typo.caption1)
                            .foregroundStyle(Palette.accentText)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }

                // Этого элемента нет в макете 154:6410: в заметке к разделу код возврата помечен как нерешённый.
                // Он оставлен, потому что по спецификации код возврата остаётся запасным путём: без него человек,
                // который не привязал Apple ID, не перейдёт на новый телефон.
                Button {
                    asksCode = true
                } label: {
                    Text("Войти по коду возврата")
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(session.isBusy)
            }
        }
    }
}

/// Системная кнопка «Войти через Apple» (Figma SignInWithAppleButton 151:985). Приложение всегда тёмное,
/// поэтому кнопка белая. Подпись на ней ставит система, на языке телефона.
private struct AppleSignInButton: UIViewRepresentable {
    let action: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(action: action)
    }

    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(type: .signIn, style: .white)
        button.cornerRadius = Radius.control
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentHuggingPriority(.defaultLow, for: .vertical)
        button.addTarget(context.coordinator, action: #selector(Coordinator.tapped), for: .touchUpInside)
        return button
    }

    func updateUIView(_ uiView: ASAuthorizationAppleIDButton, context: Context) {
        context.coordinator.action = action
    }

    /// Кнопка занимает всё предложенное место: ширину экрана и высоту 54 из макета.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ASAuthorizationAppleIDButton, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height, width.isFinite, height.isFinite else { return nil }
        return CGSize(width: width, height: height)
    }

    final class Coordinator: NSObject {
        var action: () -> Void

        init(action: @escaping () -> Void) {
            self.action = action
        }

        @objc func tapped() {
            action()
        }
    }
}

// MARK: - Имя и аватар

/// Шаг 2: имя и, по желанию, аватар. Профиль создаётся по «Продолжить». Figma 154:6449.
private struct SignInNameStep: View {
    @EnvironmentObject private var session: Session

    @State private var name = UserDefaults.standard.string(forKey: "onboardingName") ?? ""
    @State private var picked: UIImage?
    @State private var pickedPhoto: PhotosPickerItem?

    private static let avatarSize: CGFloat = 112

    private var trimmed: String {
        name.trimmingCharacters(in: .whitespaces)
    }

    private var canContinue: Bool {
        !trimmed.isEmpty && !session.isBusy
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    intro
                    Spacer(minLength: Spacing.xl)
                    entry
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.bottom, Spacing.screen)
                .frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    picked = image
                }
                pickedPhoto = nil
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Шаг 2 из 2")
                .overlineStyle()
                .foregroundStyle(Palette.textSecondary)
            Text("Как вас зовут?")
                .font(Typo.title1)
                .foregroundStyle(Palette.textPrimary)
            Text("Имя и аватар увидят только участники ваших групп. Поменять их можно в профиле.")
                .font(Typo.subheadline)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            card
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Spacing.xl)
    }

    /// Карточка «я» (Figma MeCard 31:120): аватар, чипы и поле имени.
    private var card: some View {
        VStack(spacing: 14) {
            avatar

            HStack(spacing: Spacing.s) {
                PhotosPicker(selection: $pickedPhoto, matching: .images) {
                    chip("Фото", symbol: "photo")
                }
                .buttonStyle(.plain)
                if picked != nil {
                    Button {
                        picked = nil
                    } label: {
                        chip("Убрать", symbol: "trash")
                    }
                    .buttonStyle(.plain)
                }
            }

            TextField("", text: $name, prompt: Text("Имя").foregroundStyle(Palette.textSecondary.opacity(0.7)))
                .font(Typo.headline)
                .foregroundStyle(Palette.textPrimary)
                .textContentType(.givenName)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
    }

    /// Аватар 112 с обводкой акцентом. Пока фото нет — первая буква имени.
    private var avatar: some View {
        ZStack {
            if let picked {
                Image(uiImage: picked)
                    .resizable()
                    .scaledToFill()
            } else {
                Palette.raised
                Text(trimmed.first.map { String($0).uppercased() } ?? "?")
                    .font(.system(size: Self.avatarSize * 0.42, weight: Typo.weightStrong, design: Typo.design))
                    .foregroundStyle(Palette.textPrimary)
            }
        }
        .frame(width: Self.avatarSize, height: Self.avatarSize)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Palette.accent, lineWidth: 3))
        .accessibilityHidden(true)
    }

    /// Чип под аватаром: зона нажатия 44 pt при видимой высоте капсулы из макета.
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

    private var entry: some View {
        VStack(spacing: Spacing.m) {
            if let problem = session.problem {
                Text(problem)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.error)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }

            IdreButton(title: "Продолжить", size: .large) {
                // В предпросмотре для снимков (`-onboarding name`) входа не было: кнопка ничего не делает.
                guard session.awaitsName else { return }
                let entered = trimmed
                let image = picked
                Task { await session.finishSignUp(name: entered, avatar: image) }
            }
            .disabled(!canContinue)
            .opacity(canContinue ? 1 : 0.4)

            Text("Дальше — сразу приложение. Группу можно создать позже.")
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
    }
}
