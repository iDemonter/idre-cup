import SwiftUI

/// Ребёнок в профиле взрослого: имя и аватар, телефоны, код для нового телефона, группы, удаление. Figma 296:11647.
struct KidScreen: View {
    let id: String
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var issued: KidCode?
    @State private var disconnecting: Kid.Device?
    /// Группа, где имя ребёнка занято: спрашиваем другое.
    @State private var renamedIn: GroupSummary?
    @State private var otherName = ""
    @State private var removedFrom: GroupSummary?
    @State private var asksDelete = false

    private var trimmed: String {
        name.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: "Профиль", onBack: { dismiss() }, onClose: onClose)
                if let issued {
                    KidCodeStep(code: issued) { self.issued = nil }
                } else if let kid = session.kid(id) {
                    content(kid)
                } else {
                    SkeletonList(rows: 3)
                }
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            session.problem = nil
            name = session.kid(id)?.name ?? ""
        }
        .onChange(of: session.kid(id)?.name) { _, fresh in
            if let fresh { name = fresh }
        }
        .task { await session.loadKids() }
        .confirmationDialog(
            "Отключить этот телефон?",
            isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Отключить", role: .destructive) {
                if let device = disconnecting, let kid = session.kid(id) {
                    Task { await session.disconnect(device, of: kid) }
                }
            }
        } message: {
            Text("Чтобы войти на нём снова, понадобится новый код. Уже отправленные треки останутся.")
        }
        .confirmationDialog(
            "Убрать из группы «\(removedFrom?.name ?? "")»?",
            isPresented: Binding(get: { removedFrom != nil }, set: { if !$0 { removedFrom = nil } }),
            titleVisibility: .visible
        ) {
            Button("Убрать", role: .destructive) {
                if let group = removedFrom, let kid = session.kid(id) {
                    Task { await session.remove(kid, from: group.id) }
                }
            }
        } message: {
            Text("Ребёнок пропадёт из зачёта сезона и из таблицы идущего кубка. Профиль и треки останутся.")
        }
        .confirmationDialog("Удалить профиль ребёнка?", isPresented: $asksDelete, titleVisibility: .visible) {
            Button("Удалить профиль и данные", role: .destructive) {
                guard let kid = session.kid(id) else { return }
                Task {
                    if await session.delete(kid) { dismiss() }
                }
            }
        } message: {
            Text("Треки, дни, медали и место в группах удалятся навсегда. Вернуть их не сможет никто.")
        }
        .alert("Имя в группе занято", isPresented: Binding(get: { renamedIn != nil }, set: { if !$0 { renamedIn = nil } })) {
            TextField("Имя", text: $otherName)
            Button("Добавить") {
                if let group = renamedIn, let kid = session.kid(id) {
                    add(kid, to: group, name: otherName.trimmingCharacters(in: .whitespaces))
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Как называть ребёнка в группе «\(renamedIn?.name ?? "")»? Имя в профиле не изменится.")
        }
    }

    @ViewBuilder
    private func content(_ kid: Kid) -> some View {
        Text(kid.name)
            .font(Typo.title2)
            .foregroundStyle(Palette.textPrimary)
            .lineLimit(1)
        KidCard(
            hasAvatar: kid.avatar != nil,
            name: $name,
            onSave: trimmed.isEmpty || trimmed == kid.name ? nil : { rename(kid) },
            onPick: { image in Task { await session.setAvatar(image, of: kid) } },
            onRemove: { Task { await session.removeAvatar(of: kid) } }
        ) {
            AvatarView(person: kid.person, size: 112)
        }
        if let problem = session.problem {
            Text(problem)
                .font(Typo.caption1)
                .foregroundStyle(Palette.error)
        }

        SectionTitle(kid.devices.isEmpty ? "ТЕЛЕФОНЫ" : "ТЕЛЕФОНЫ · \(kid.devices.count)")
        ForEach(kid.devices) { device in
            DeviceRow(
                name: device.name ?? "iPhone",
                caption: DevicesScreen.caption(lastUsedAt: device.lastUsedAt, createdAt: device.createdAt),
                isCurrent: false,
                onDisconnect: { disconnecting = device }
            )
        }
        Button {
            Task { issued = await session.newCode(for: kid) }
        } label: {
            NavRow(symbol: "key", title: "Получить код", caption: "Для нового телефона", chevron: false)
        }
        .buttonStyle(.plain)
        .disabled(session.isBusy)

        if let groups = session.groupList, !groups.isEmpty {
            SectionTitle("ГРУППЫ")
            ForEach(groups) { group in
                let isIn = kid.groups.contains { $0.id == group.id }
                Button {
                    if isIn {
                        removedFrom = group
                    } else {
                        add(kid, to: group)
                    }
                } label: {
                    NavRow(symbol: "person.3.fill", title: group.name, value: isIn ? "Убрать" : "Добавить", chevron: false)
                }
                .buttonStyle(.plain)
                .disabled(session.isBusy)
            }
        }

        Button {
            asksDelete = true
        } label: {
            Text("Удалить профиль ребёнка")
                .font(Typo.body)
                .foregroundStyle(Palette.error)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(session.isBusy)
    }

    private func rename(_ kid: Kid) {
        let fresh = trimmed
        Task { await session.rename(kid, to: fresh) }
    }

    private func add(_ kid: Kid, to group: GroupSummary, name: String? = nil) {
        Task {
            if case .nameTaken = await session.add(kid, to: group, name: name) {
                otherName = name ?? kid.name
                renamedIn = group
            }
        }
    }
}
