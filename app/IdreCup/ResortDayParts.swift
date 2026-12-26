import SwiftUI

// Части листа «День на курорте» (Figma, лист компонентов 324:1197): DayStrip 325:1286, DayChip 325:1285,
// ProgramCard 325:1278, HoursRow 325:1335, HelpRow 325:1363.

// MARK: - Дни

/// Полоска дней: неделя с сегодняшнего дня, а перед поездкой — с первого дня кубка.
struct DayStrip: View {
    let days: [String]
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(days, id: \.self) { day in
                Button {
                    pick(day)
                } label: {
                    DayChip(day: day, isSelected: day == selected)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(ResortClock.weekday(day)), \(Format.date(day))")
                .accessibilityAddTraits(day == selected ? .isSelected : [])
            }
            // В начале и в конце сезона дней меньше, а ширина у фишек та же.
            ForEach(days.count..<max(days.count, ResortDayBook.stripDays), id: \.self) { _ in
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
        }
    }
}

struct DayChip: View {
    let day: String
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 1) {
            Text(ResortClock.weekday(day).uppercased())
                .font(Typo.caption2)
                .foregroundStyle(isSelected ? Palette.onAccent : Palette.textSecondary)
            Text(ResortClock.number(day))
                .font(Typo.headline)
                .foregroundStyle(isSelected ? Palette.onAccent : Palette.textPrimary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(isSelected ? Palette.accent : Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .contentShape(Rectangle())
    }
}

// MARK: - Программа

/// Событие в листе дня. Нажатие раскрывает, что там будет, и кнопки «На карте» и «Забронировать».
struct ProgramCard: View {
    let event: ResortEvent
    let state: ResortEvent.State
    let isOpen: Bool
    /// На телефоне ребёнка «Забронировать» нет: бронь оплачивает взрослый.
    let canBook: Bool
    let toggle: () -> Void
    let showOnMap: (String) -> Void
    let openBooking: (String) -> Void

    private var booking: String? { canBook ? event.booking : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    ProgramRow(event: event, state: state)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isOpen ? "Свернуть" : "Подробнее")
            if isOpen {
                VStack(alignment: .leading, spacing: 6) {
                    Text(event.text)
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.textPrimary)
                    Text("На сайте курорта: \(event.original)")
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                if event.map != nil || booking != nil {
                    buttons
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, Spacing.xs)
        .padding(.bottom, isOpen ? 14 : Spacing.xs)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }

    private var buttons: some View {
        HStack(spacing: Spacing.s) {
            if let map = event.map {
                IdreButton(title: "На карте", symbol: "map.fill", kind: .secondary) { showOnMap(map) }
                    // «Забронировать» длиннее: ей достаётся всё остальное место.
                    .fixedSize(horizontal: booking != nil, vertical: false)
            }
            if let booking {
                IdreButton(title: "Забронировать") { openBooking(booking) }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

// MARK: - Часы

/// Открыто, ещё откроется или закрыто. Цвет — не единственный признак: рисунок тоже разный.
struct HoursStateIcon: View {
    let state: ResortHoursLine.State

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch state {
        case .open: return "checkmark.circle.fill"
        case .later: return "clock.fill"
        case .closed: return "xmark.circle.fill"
        }
    }

    private var color: Color {
        switch state {
        case .open: return Palette.success
        case .later: return Palette.textSecondary
        case .closed: return Palette.error
        }
    }
}

/// Место в «Часах»: до скольки открыто и меню ресторана.
struct HoursRow: View {
    let line: ResortHoursLine
    /// nil — на сайте ресторана меню нет.
    let openMenu: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            HoursStateIcon(state: line.state)
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.place.name)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                Text(line.place.place)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
                if let note = line.note {
                    Text(note)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([line.place.name, line.status, line.place.place, line.note].compactMap { $0 }.joined(separator: ", "))
            if let openMenu {
                menuButton(openMenu)
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text(line.main)
                    .font(Typo.subheadline)
                    .foregroundStyle(line.state == .open ? Palette.textPrimary : Palette.textSecondary)
                if let second = line.second {
                    Text(second)
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .fixedSize()
            .frame(minWidth: 76, alignment: .trailing)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 5)
        // Строка без «Меню» той же высоты, что и с кнопкой.
        .frame(minHeight: 48)
    }

    private func menuButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("Меню")
                .font(Typo.footnote)
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, Spacing.m)
                .frame(minHeight: 32)
                .background(Palette.raised, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Зона нажатия 44 pt, а строка остаётся высотой в текст.
        .padding(.vertical, -3)
        .accessibilityLabel("Меню \(line.place.name)")
    }
}

// MARK: - Помощь

/// Строка «Помощи»: кому звонить и зачем, справа звонок или карта. Звонок iOS переспрашивает сама.
struct HelpRow: View {
    let symbol: String
    let title: String
    let caption: String
    var phone: ResortHelp.Phone?
    /// 112: красная кнопка с номером.
    var isUrgent = false
    var showOnMap: (() -> Void)?
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isUrgent ? Palette.textPrimary : Palette.accentText)
                .frame(width: 36, height: 36)
                .background(isUrgent ? Palette.errorSoft : Palette.accentSoft, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                Text(caption)
                    .font(Typo.caption1)
                    .foregroundStyle(Palette.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let phone {
                Button {
                    call(phone)
                } label: {
                    if isUrgent {
                        urgentFace(phone)
                    } else {
                        roundFace("phone.fill")
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Позвонить: \(title)")
            } else if let showOnMap {
                Button(action: showOnMap) {
                    roundFace("map.fill")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Показать на карте")
            }
        }
        .padding(.vertical, Spacing.xs)
        // Строка без кнопки той же высоты, что и с кнопкой.
        .frame(minHeight: 52)
    }

    private func call(_ phone: ResortHelp.Phone) {
        if let url = URL(string: "tel:\(phone.number)") { openURL(url) }
    }

    private func roundFace(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Palette.accentText)
            .frame(width: 44, height: 44)
            .background(Palette.accentSoft, in: Circle())
            .contentShape(Circle())
    }

    private func urgentFace(_ phone: ResortHelp.Phone) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "phone.fill")
                .font(.system(size: 12, weight: .bold))
            Text(phone.text)
                .font(Typo.subheadline)
        }
        .foregroundStyle(Palette.textPrimary)
        .fixedSize()
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Palette.errorSoft, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.error, lineWidth: 2))
        .contentShape(Capsule())
    }
}
