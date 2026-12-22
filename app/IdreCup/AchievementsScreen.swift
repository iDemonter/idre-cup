import SwiftUI

/// «Ачивки»: все медали по группам. Нажатие открывает лист с уровнями и прогрессом. Figma 146:4080.
struct AchievementsScreen: View {
    /// То, что профиль уже загрузил: экран открывается сразу с медалями.
    let known: AchievementsReply?
    let onClose: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    @State private var reply: Loadable<AchievementsReply> = .loading
    @State private var opened: Achievement?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetNavBar(back: "Профиль", onBack: { dismiss() }, onClose: onClose)

                Text("Ачивки")
                    .font(Typo.title2)
                    .foregroundStyle(Palette.textPrimary)

                switch reply {
                case .loading:
                    SkeletonList()
                case .failed(let failure):
                    ArchiveFailureView(failure: failure) {
                        Task { await load() }
                    }
                case .loaded(let list):
                    ForEach(list.groups) { group in
                        section(group)
                    }
                }
            }
            .padding(Spacing.screen)
        }
        .background(Palette.base.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            if let known {
                reply = .loaded(known)
            } else if reply.value == nil {
                await load()
            }
            openForSnapshot()
        }
        .sheet(item: $opened) { item in
            AchievementSheet(item: item)
                .preferredColorScheme(.dark)
        }
    }

    private func section(_ group: AchievementsReply.Group) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 7, alignment: .top), count: 3)
        return VStack(alignment: .leading, spacing: Spacing.m) {
            SectionTitle("\(group.name.uppercased()) · \(group.earned) ИЗ \(group.items.count)")
            LazyVGrid(columns: columns, spacing: Spacing.l) {
                ForEach(group.items) { item in
                    Button {
                        opened = item
                    } label: {
                        AchievementCell(item: item)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func load() async {
        reply = .loading
        do {
            reply = .loaded(try await session.achievements())
        } catch {
            guard !Task.isCancelled else { return }
            reply = .failed(Archive.failure(error))
        }
    }

    /// Для снимков экрана: `-achievement marathon` сразу открывает лист этой ачивки.
    private func openForSnapshot() {
        guard let id = UserDefaults.standard.string(forKey: "achievement") else { return }
        opened = reply.value?.all.first { $0.id == id }
    }
}

/// Лист ачивки: медаль, условие, уровни и сколько осталось. Figma 147:4666, без уровней — 255:11938.
struct AchievementSheet: View {
    let item: Achievement

    /// Высота содержимого: лист ровно по нему.
    @State private var height: CGFloat = 520

    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.surface)
    }

    private var content: some View {
        VStack(spacing: Spacing.m) {
            AchievementBadge(medal: item.medal(level: item.level), isLocked: !item.isEarned, size: 160)
                .background {
                    if item.isEarned {
                        Circle()
                            .fill(Palette.accent.opacity(0.2))
                            .frame(width: 180, height: 180)
                            .blur(radius: 23)
                    }
                }
                .padding(.vertical, Spacing.m)

            Text(item.name)
                .font(Typo.title2)
                .foregroundStyle(Palette.textPrimary)
            Text(item.condition)
                .font(Typo.footnote)
                .foregroundStyle(Palette.textSecondary)
            if let date = item.lastEarned {
                Text("Получена \(Format.dateLong(date))")
                    .font(Typo.caption2)
                    .foregroundStyle(Palette.textTertiary)
            }

            if item.hasLevels {
                levels
            }
            if let best = item.bestText {
                progress(best)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.screen)
        .padding(.top, 25)
        .padding(.bottom, Spacing.l)
    }

    private var levels: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(item.levels) { level in
                let isLocked = level.earnedOn == nil
                VStack(spacing: 3) {
                    AchievementBadge(medal: item.medal(level: level.level), isLocked: isLocked, size: 56)
                    Text(threshold(level))
                        .font(Typo.headline)
                        .foregroundStyle(isLocked ? Palette.textSecondary : Palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(rim(level))
                        .font(Typo.caption2)
                        .foregroundStyle(Palette.textTertiary)
                }
                .frame(width: 90)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken(level))
            }
        }
        .padding(.top, Spacing.s)
    }

    /// «25», «10 000 м».
    private func threshold(_ level: Achievement.Level) -> String {
        guard let target = level.target else { return "" }
        return item.unit == "m" ? item.amount(target) : Format.count(Int(target))
    }

    /// «Серебро, 25 спусков, закрыта» для VoiceOver.
    private func spoken(_ level: Achievement.Level) -> String {
        var parts = [rim(level)]
        if let target = level.target { parts.append(item.amount(target)) }
        parts.append(level.earnedOn == nil ? "закрыта" : "получена")
        return parts.joined(separator: ", ")
    }

    private func rim(_ level: Achievement.Level) -> String {
        Achievement.rims.indices.contains(level.level - 1) ? Achievement.rims[level.level - 1] : "уровень \(level.level)"
    }

    private func progress(_ best: String) -> some View {
        VStack(spacing: Spacing.s) {
            HStack {
                Text(best)
                    .foregroundStyle(Palette.textPrimary)
                Spacer(minLength: Spacing.s)
                if let left = item.remainderText {
                    Text(left)
                        .foregroundStyle(Palette.accentText)
                }
            }
            .font(Typo.footnote)
            if let share = item.share {
                AchievementProgress(share: share)
            }
        }
        .padding(.top, 10)
        .accessibilityElement(children: .combine)
    }
}
