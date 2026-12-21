import SwiftUI
import UIKit

/// «Мой день»: запись трека и итоги дня по нему. Макет: Figma, экран 04.
/// Места и очки появятся, когда заработает сервер; пока здесь только свои цифры.
struct MyDayScreen: View {
    @EnvironmentObject private var tracker: Tracker
    @EnvironmentObject private var session: Session
    @ObservedObject private var link = PhoneLink.shared
    /// Мои пройденные трассы за день с сервера: ими подписываются спуски.
    @State private var trails: [MyTrail] = []
    /// Погода, лифты и снег на курорте, где сейчас телефон (иначе Idre Fjäll).
    @State private var conditions: ConditionsReply?
    /// Показать демо-день (трек строит RootView: ему известны трассы и рельеф).
    let startDemo: () -> Void
    /// Кнопка «Карта» в карточке лыжной школы: открыть карту на месте сбора.
    var showOnMap: (FamilyPlan.Place) -> Void = { _ in }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if tracker.isDenied {
                    // Без геопозиции записи не будет: об этом первым делом.
                    deniedNote
                }
                if tracker.isDemo {
                    demoBanner
                }
                if isActive {
                    // На склоне: запись, что сейчас и последний спуск, потом итоги. Погода — полосой ниже.
                    RecordBar(tracker: tracker)
                    alwaysNote
                    // Лыжная школа детей: когда забрать — важнее последнего спуска.
                    schoolCard
                    RideCard(tracker: tracker)
                    if hasDay {
                        DayHero(state: tracker.isRecording ? .recording : .paused, stats: tracker.stats)
                    }
                    if let conditions {
                        ConditionsStrip(conditions: conditions)
                    }
                } else {
                    // Кнопка записи всегда первая: утром её не надо искать под погодой.
                    recordButton
                    alwaysNote
                    schoolCard
                    if hasDay || tracker.isDemo {
                        // День накатан: весь итог на одном экране.
                        DayHero(state: .off, stats: tracker.stats)
                    } else if let conditions {
                        DayBrief(conditions: conditions)
                    }
                }
                if let note = tracker.autoStopNote, !tracker.isRecording {
                    Text(note)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.accentText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                }
                if tracker.stats.pointCount > 0 {
                    DayFacts(tracker: tracker)
                }
                segmentList
                if hasDay, !isActive, !tracker.isDemo, let conditions {
                    ConditionsStrip(conditions: conditions)
                }
                // Во время записи демо-день не предлагаем: случайное нажатие остановило бы трек.
                if !tracker.isDemo, !isActive {
                    demoButton
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Palette.base.ignoresSafeArea())
        .task(id: session.phase == .signedIn) {
            while !Task.isCancelled && session.phase == .signedIn {
                if let day = await session.day() {
                    trails = day.myTrails ?? []
                }
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .task(id: session.hasProfile) {
            // Условия на курорте нужны и без группы: хватает профиля.
            // Меняются они медленно: раз в 5 минут хватает (сервер сам ходит на сайты не чаще раза в 10 минут).
            while !Task.isCancelled && session.hasProfile {
                var reply = await session.conditions(near: tracker.here)
                // Телефон далеко от курортов: показываем курорт, последний открытый на карте, а не Idre по умолчанию.
                if reply?.matched == "default",
                   let picked = UserDefaults.standard.string(forKey: "mapResort"), picked != "idre-fjall",
                   let chosen = await session.conditions(resort: picked) {
                    reply = chosen
                }
                if let fresh = reply {
                    conditions = fresh
                    ConditionsAlerts.updateMorning(fresh)
                    ConditionsAlerts.scheduleClosing(fresh, recording: tracker.isRecording && !tracker.isDemo && atResort(fresh))
                }
                try? await Task.sleep(for: .seconds(300))
            }
        }
        .onChange(of: tracker.isRecording) { _, recording in
            if let conditions {
                ConditionsAlerts.scheduleClosing(conditions, recording: recording && !tracker.isDemo && atResort(conditions))
            }
        }
    }

    /// Предупреждать о закрытии лифтов можно, только если телефон на этом курорте:
    /// сводка курорта с карты или Idre по умолчанию — не повод для уведомления.
    private func atResort(_ reply: ConditionsReply) -> Bool {
        reply.matched == nil || reply.matched == "near"
    }

    /// Идёт запись или пауза: тогда наверху запись и последний спуск, а не сводка дня.
    private var isActive: Bool { tracker.isRecording || (tracker.isPaused && !tracker.isDemo) }

    /// Трасса, пройденная на этом спуске: её отрезок лежит внутри спуска (с запасом на сглаживание).
    private func trail(for segment: TrackSegment) -> MyTrail? {
        guard segment.kind == .run, !tracker.isDemo else { return nil }
        let from = segment.start.timeIntervalSince1970 - 40
        let to = segment.end.timeIntervalSince1970 + 40
        return trails.first { $0.start >= from && $0.end <= to }
    }

    // MARK: - Лыжная школа

    /// Карточка лыжной школы в дни занятий из личного плана. Плана нет — карточки нет.
    /// Время на ней обновляется раз в минуту: «Сбор в …» сменяется на «Забрать в …».
    @ViewBuilder
    private var schoolCard: some View {
        if let plan = session.plan, !tracker.isDemo {
            TimelineView(.everyMinute) { context in
                let lessons = plan.lessons(on: context.date)
                if !lessons.isEmpty {
                    SkiSchoolCard(lessons: lessons, now: context.date, showOnMap: showOnMap)
                }
            }
        }
    }

    // MARK: - Шапка

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Format.day(Date()).uppercased())
                    .font(Typo.overline)
                    .foregroundStyle(Palette.textSecondary)
                Text("Мой день")
                    .font(Typo.largeTitle)
                    .foregroundStyle(Palette.textPrimary)
            }
            Spacer()
        }
    }

    private var demoBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "play.circle.fill")
            Text("Демо-день: цифры выдуманы, трек проложен по трассам Nord")
                .font(Typo.caption1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Palette.accentText)
        .padding(12)
        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }


    // MARK: - Запись

    /// Сегодня уже катались: есть хоть один спуск или подъём.
    private var hasDay: Bool { !tracker.stats.segments.isEmpty }

    @ViewBuilder
    private var recordButton: some View {
        if tracker.isDemo {
            bigButton("Вернуться к своему дню", symbol: "arrow.uturn.backward", filled: false) { tracker.leaveDemo() }
        } else {
            bigButton(hasDay ? "Продолжить запись" : "Начать запись", symbol: "record.circle", filled: true) { tracker.start() }
        }
    }

    @ViewBuilder
    private var alwaysNote: some View {
        if link.hasWatchApp && !tracker.isAlways && !tracker.isDemo {
            Button {
                tracker.requestAlways()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "applewatch")
                    Text("Чтобы включать запись с часов, когда телефон в кармане, разреши геопозицию «Всегда». Нажми здесь.")
                        .multilineTextAlignment(.leading)
                }
                .font(Typo.footnote)
                .foregroundStyle(Palette.accentText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func bigButton(_ title: String, symbol: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                Text(title)
            }
            .font(Typo.headline)
            .foregroundStyle(filled ? Palette.onAccent : Palette.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(filled ? Palette.accent : Palette.raised, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .stroke(Palette.border, lineWidth: filled ? 0 : 1.5)
            )
        }
        .buttonStyle(.plain)
    }

    private var deniedNote: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "location.slash.fill")
                Text("Нет доступа к геопозиции. Открыть настройки")
                    .font(Typo.subheadline)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
            }
            .foregroundStyle(Palette.textPrimary)
            .padding(14)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Спуски и подъёмы

    @ViewBuilder
    private var segmentList: some View {
        if !tracker.stats.segments.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("СПУСКИ И ПОДЪЁМЫ")
                    .font(Typo.overline)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.bottom, 6)
                ForEach(Array(tracker.stats.segments.reversed())) { segment in
                    segmentRow(segment)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
    }

    private func segmentRow(_ segment: TrackSegment) -> some View {
        let isRun = segment.kind == .run
        let name = tracker.name(of: segment)?.title ?? trail(for: segment).map { "\(Format.trail($0.number)) \($0.name)" }
        return HStack(spacing: 12) {
            Image(systemName: isRun ? "arrow.down.right" : "arrow.up.right")
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(isRun ? Palette.onAccent : Palette.textSecondary)
                .frame(width: 30, height: 30)
                .background(isRun ? Palette.accent : Palette.raised, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(name ?? (isRun ? "Спуск" : "Подъём"))
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(segmentDetails(segment))
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
                if let trail = trail(for: segment) {
                    // Зачётное время по створам: его же видит рейтинг.
                    Text("в зачёт \(Format.lap(trail.seconds))")
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.accentText)
                }
            }
            Spacer(minLength: 0)
            if isRun {
                Text(Format.kmh(segment.topSpeed))
                    .font(Typo.numberM)
                    .foregroundStyle(Palette.accentText)
            }
        }
        .padding(.vertical, 8)
    }

    private func segmentDetails(_ segment: TrackSegment) -> String {
        let sign = segment.kind == .run ? "−" : "+"
        return "\(Format.clock(segment.start)) · \(sign)\(Format.meters(segment.vertical)) м · \(Format.duration(segment.duration))"
    }

    // MARK: - Демо

    private var demoButton: some View {
        Button {
            startDemo()
        } label: {
            Text("Показать демо-день")
                .font(Typo.subheadline)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .stroke(Palette.border, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                )
        }
        .buttonStyle(.plain)
    }
}
