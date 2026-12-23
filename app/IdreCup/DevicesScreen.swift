import SwiftUI

/// Вход и устройства: способ входа (Apple ID), телефоны профиля, отключение чужого телефона, выход на этом. Figma 155:6599.
struct DevicesScreen: View {
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    @State private var disconnecting: DevicesReply.Device?
    @State private var asksSignOut = false
    @State private var restoreCode: RestoreCode?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: "Профиль", onBack: { dismiss() }, onClose: onClose)

                Text("Вход и устройства")
                    .font(Typo.title2)
                    .foregroundStyle(Palette.textPrimary)

                loginSection
                if let problem = session.problem {
                    Text(problem)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.error)
                }
                phonesSection

                IdreButton(title: "Выйти на этом телефоне", kind: .secondary) {
                    asksSignOut = true
                }
                .padding(.top, 6)

                if session.hasAppleLogin == false {
                    // В макете этой кнопки нет: код возврата в заметке к разделу отмечен как нерешённый.
                    // Оставлена как запасной путь по спецификации — для тех, кто не привязал Apple ID.
                    Button {
                        Task { restoreCode = await session.ownRestoreCode() }
                    } label: {
                        Text("Переезжаю на новый телефон без Apple ID: получить код возврата")
                            .font(Typo.caption1)
                            .foregroundStyle(Palette.accentText)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(session.isBusy)
                }
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        // Профиль мог прийти с сервера уже после открытия листа: тогда спрашиваем устройства ещё раз.
        .task(id: session.profile?.id) {
            await session.loadDevices()
        }
        .confirmationDialog(
            "Отключить этот телефон?",
            isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Отключить", role: .destructive) {
                if let device = disconnecting {
                    Task { await session.disconnect(device) }
                }
            }
        } message: {
            Text("Он больше не сможет писать в ваш профиль. Уже отправленные треки останутся.")
        }
        .confirmationDialog("Выйти на этом телефоне?", isPresented: $asksSignOut, titleVisibility: .visible) {
            Button("Выйти", role: .destructive) {
                session.signOut()
                onClose()
            }
        } message: {
            Text(session.hasAppleLogin == true
                ? "Профиль, треки и группы останутся. Вернуться можно тем же Apple ID."
                : "К профилю не привязан Apple ID. Вернуться можно будет только по коду возврата: получите его до выхода.")
        }
        .alert(item: $restoreCode) { issued in
            Alert(
                title: Text("Код возврата: \(issued.code)"),
                message: Text("На новом телефоне: «Войти по коду» на первом экране. Действует \(issued.hours) часа, один раз."),
                dismissButton: .default(Text("Понятно"))
            )
        }
    }

    // MARK: - Способ входа

    @ViewBuilder
    private var loginSection: some View {
        SectionTitle("СПОСОБ ВХОДА")
        NavRow(symbol: "apple.logo", title: "Apple", caption: "Вход через Apple ID", value: appleValue, chevron: false)
        if session.hasAppleLogin == false {
            IdreButton(title: "Привязать Apple ID", symbol: "apple.logo") {
                Task { await session.linkApple() }
            }
            .disabled(session.isBusy)
            note("Привяжите Apple ID: на новом телефоне вход тем же Apple ID вернёт профиль, треки и группы.")
        } else {
            note("На новом телефоне войдите тем же Apple ID: профиль, треки и группы вернутся.")
        }
    }

    // MARK: - Телефоны

    @ViewBuilder
    private var phonesSection: some View {
        SectionTitle(phonesTitle)
        if let devices = session.devices?.devices {
            ForEach(devices) { device in
                DeviceRow(
                    name: device.name ?? "iPhone",
                    caption: caption(for: device),
                    isCurrent: device.current,
                    onDisconnect: disconnectAction(for: device)
                )
            }
        } else {
            SkeletonRow()
            SkeletonRow()
        }
        note("Отключённый телефон больше не пишет в ваш профиль. Уже отправленные треки остаются.")
    }

    /// Отключить можно только другой телефон: свой — кнопкой «Выйти на этом телефоне».
    private func disconnectAction(for device: DevicesReply.Device) -> (() -> Void)? {
        guard !device.current else { return nil }
        return { disconnecting = device }
    }

    /// «подключён» или «не подключён»; пока сервер не ответил — ничего.
    private var appleValue: String? {
        guard let linked = session.hasAppleLogin else { return nil }
        return linked ? "подключён" : "не подключён"
    }

    private var phonesTitle: String {
        guard let count = session.devices?.devices.count else { return "ТЕЛЕФОНЫ" }
        return "ТЕЛЕФОНЫ · \(count)"
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Typo.footnote)
            .foregroundStyle(Palette.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// «этот телефон», «был в сети 14 декабря» или «добавлен 2 декабря».
    private func caption(for device: DevicesReply.Device) -> String {
        if device.current { return "этот телефон" }
        return Self.caption(lastUsedAt: device.lastUsedAt, createdAt: device.createdAt)
    }

    static func caption(lastUsedAt: Double?, createdAt: Double?) -> String {
        if let used = lastUsedAt { return "был в сети \(day(used))" }
        if let created = createdAt { return "добавлен \(day(created))" }
        return "другой телефон"
    }

    /// «14 декабря» из секунд с 1970 (миллисекунды тоже поймём).
    private static func day(_ stamp: Double) -> String {
        let seconds = stamp > 100_000_000_000 ? stamp / 1000 : stamp
        return Date(timeIntervalSince1970: seconds).formatted(.dateTime.day().month(.wide).locale(Format.russian))
    }
}
