import CoreLocation
import SwiftUI

/// Вкладки листа дня. Для снимков экрана: `-resortSheet program|hours|help` (ResortDayDemo.swift).
enum ResortDayTab: String, CaseIterable, Identifiable {
    case program, hours, help

    var id: String { rawValue }

    var title: String {
        switch self {
        case .program: return "Программа"
        case .hours: return "Часы"
        case .help: return "Помощь"
        }
    }
}

/// С чего открыть лист дня.
struct ResortDayStart: Identifiable {
    let id = UUID()
    /// Первый день полоски.
    let from: String
    var tab = ResortDayTab.program
    /// Выбранный день; nil — первый в полоске.
    var day: String?
    /// Раскрытое событие: `ResortEvent.key`.
    var event: String?
}

/// Лист «День на курорте»: программа, часы работы с меню ресторанов и куда звонить.
/// Макеты — Figma, раздел 21 (332:11638), правила — docs/spec-additions-resort-day-2026-12.md.
struct ResortDaySheet: View {
    /// Закрыть лист и показать на карте метку с этим именем, а без имени — где человек сейчас.
    let showOnMap: (String?) -> Void

    @EnvironmentObject private var session: Session
    @EnvironmentObject private var guide: ResortGuide
    @EnvironmentObject private var tracker: Tracker
    @ObservedObject private var network = NetworkMonitor.shared
    @Environment(\.dismiss) private var dismiss
    private let from: String
    @State private var tab: ResortDayTab
    @State private var picked: String
    @State private var opened: String?
    @State private var page: WebPage?

    init(start: ResortDayStart, showOnMap: @escaping (String?) -> Void) {
        self.showOnMap = showOnMap
        from = start.from
        _tab = State(initialValue: start.tab)
        _picked = State(initialValue: start.day ?? start.from)
        _opened = State(initialValue: start.event)
    }

    private var days: [String] { guide.book?.week(from: from) ?? [] }
    private var day: String? { days.contains(picked) ? picked : days.first }
    /// Дней нет (связи ещё не было, курорт закрыт) — остаются телефоны: они лежат в приложении.
    private var showsHelp: Bool { tab == .help || day == nil }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if day != nil { tabs }
                    if let day, !showsHelp {
                        DayStrip(days: days, selected: day) { next in
                            picked = next
                            opened = nil
                        }
                        if tab == .hours { hours(on: day) } else { program(on: day) }
                    } else {
                        help
                    }
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.top, Spacing.l)
                .padding(.bottom, Spacing.xl)
            }
            .onAppear {
                if let opened { scroll.scrollTo(opened) }
            }
        }
        .background(Palette.base.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .webPage($page)
        .task(id: showsHelp) {
            // Место для диспетчера 112 должно быть свежим. Во время записи точки приходят и так.
            while showsHelp, !Task.isCancelled {
                tracker.locateOnce()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    // MARK: - Шапка

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(guide.book?.resort.name ?? "Idre Fjäll")
                    .overlineStyle()
                    .foregroundStyle(Palette.textSecondary)
                Text(day == nil ? "Помощь" : "День на курорте")
                    .font(Typo.largeTitle)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(Palette.raised, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Круг 32 pt стоит по краю экрана, зона нажатия шире него.
            .padding(.trailing, -6)
            .accessibilityLabel("Закрыть")
        }
    }

    private var tabs: some View {
        Picker("", selection: $tab) {
            ForEach(ResortDayTab.allCases) { item in
                Text(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
    }

    /// Откуда данные и когда их проверили.
    private func footnote(_ checkedAt: String?) -> some View {
        let source = "По сайту \(guide.book?.source ?? "idrefjall.se")"
        return Text(checkedAt.map { "\(source) · проверено \(Format.date($0))" } ?? source)
            .font(Typo.caption1)
            .foregroundStyle(Palette.textSecondary)
    }

    private func card<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
        VStack(spacing: 0, content: rows)
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    // MARK: - Программа

    @ViewBuilder
    private func program(on day: String) -> some View {
        let events = guide.book?.program(on: day) ?? []
        if events.isEmpty {
            EmptyState(symbol: "calendar", title: "Событий нет", text: "На этот день в программе курорта ничего нет.")
        } else {
            VStack(spacing: Spacing.s) {
                ForEach(events, id: \.key) { event in
                    ProgramCard(
                        event: event,
                        state: event.state(on: day, at: guide.now),
                        isOpen: opened == event.key,
                        canBook: !session.isKid,
                        toggle: {
                            withAnimation(.snappy) { opened = opened == event.key ? nil : event.key }
                        },
                        showOnMap: { showOnMap($0) },
                        openBooking: { page = WebPage($0) }
                    )
                    .id(event.key)
                }
            }
        }
        footnote(guide.book?.checkedAt)
    }

    // MARK: - Часы

    @ViewBuilder
    private func hours(on day: String) -> some View {
        hoursGroup("Еда", guide.book?.hours(food: true, on: day, at: guide.now) ?? [])
        hoursGroup("Остальное", guide.book?.hours(food: false, on: day, at: guide.now) ?? [])
        footnote(guide.book?.checkedAt)
    }

    @ViewBuilder
    private func hoursGroup(_ title: String, _ lines: [ResortHoursLine]) -> some View {
        if !lines.isEmpty {
            SectionTitle(title)
            card {
                ForEach(lines) { line in
                    HoursRow(line: line, openMenu: line.place.menu.map { menu in { page = WebPage(menu) } })
                }
            }
        }
    }

    // MARK: - Помощь

    /// Работает без связи и без сервера: телефоны лежат в приложении (ResortHelp).
    @ViewBuilder
    private var help: some View {
        if network.isOffline {
            NoticeBanner(text: "Нет интернета. Для звонка он не нужен.")
                // Поля экрана у баннера свои.
                .padding(.horizontal, -Spacing.screen)
        }
        card {
            HelpRow(
                symbol: "staroflife.fill", title: "Экстренный вызов", caption: "скорая, спасатели, полиция",
                phone: ResortHelp.emergency, isUrgent: true
            )
            hereRow
        }
        SectionTitle("Врач")
        card {
            HelpRow(symbol: "stethoscope", title: "Врач на курорте", caption: "Skidstadion, 8–9 и 16–17, без записи")
            HelpRow(
                symbol: "questionmark.bubble.fill", title: ResortHelp.nurse.text, caption: "совет медика по телефону",
                phone: ResortHelp.nurse
            )
            HelpRow(
                symbol: "cross.case.fill", title: "Поликлиника в Särna", caption: ResortHelp.clinic.text,
                phone: ResortHelp.clinic
            )
            HelpRow(symbol: "pills.fill", title: "Аптека", caption: "в Idre нет, ближайшие в Sälen и Älvdalen")
        }
        SectionTitle("Курорт")
        card {
            let cabin = ResortHelp.cabin(minute: guide.now.minute)
            HelpRow(symbol: "key.fill", title: "Помощь с домиком", caption: cabin.caption, phone: cabin.phone)
            HelpRow(symbol: "bed.double.fill", title: "Ресепшен", caption: reception, phone: ResortHelp.reception)
        }
        footnote(ResortHelp.checkedAt)
    }

    /// Ближайшая трасса и координаты: их называют диспетчеру 112. Место неизвестно — строки нет.
    @ViewBuilder
    private var hereRow: some View {
        if let here = ResortDayDemo.here.map({ CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }) ?? tracker.here {
            // Точка старше пяти минут — уже не «вы здесь»: человек мог уехать.
            let isFresh = ResortDayDemo.here != nil || Date().timeIntervalSince(tracker.hereAt) < 300
            let spot = ResortHelp.coordinates(lat: here.latitude, lon: here.longitude)
            HelpRow(
                symbol: "location.fill",
                title: [isFresh ? "Вы здесь" : "Последнее место", SlopeNames.shared.nearest(to: here)]
                    .compactMap { $0 }.joined(separator: ": "),
                caption: isFresh ? "\(spot) — назовите 112" : "\(spot) · в \(Format.clock(tracker.hereAt))",
                showOnMap: ResortModel.nearest(to: here) == nil ? nil : { showOnMap(nil) }
            )
        }
    }

    /// «0253-412 53 · сегодня до 17:00». Часы — из той же таблицы, что во вкладке «Часы».
    private var reception: String {
        let phone = ResortHelp.reception.text
        guard let line = guide.book?.hours(place: "reception", at: guide.now) else { return phone }
        let hours = line.state == .closed ? line.second ?? line.main : "сегодня \(line.main)"
        return "\(phone) · \(hours)"
    }
}
