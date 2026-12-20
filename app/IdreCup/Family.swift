import CoreLocation
import SwiftUI

/// Личный план участника: своё жильё и занятия детей (лыжная школа).
/// Приходит с сервера в GET /v1/me только самому участнику. В репозитории его нет: план кладёт
/// владелец сервера (server/src/plan-cli.js). Нет плана — нет ни домика на карте, ни карточки школы.
struct FamilyPlan: Codable, Equatable {
    struct Stay: Codable, Equatable {
        let title: String
        let lat: Double
        let lon: Double
        /// Даты заезда и выезда: 2027-02-14.
        let from: String
        let to: String

        var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    }

    struct Place: Codable, Equatable {
        let name: String
        let lat: Double
        let lon: Double

        var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    }

    struct Lesson: Codable, Equatable {
        let title: String
        /// Кто занимается и в какой группе: «младшие», «Группа 1».
        let who: String?
        let group: String?
        /// Дни занятий: с from по to включительно.
        let from: String
        let to: String
        /// Время по Стокгольму: 10:00.
        let start: String
        let end: String
        let place: Place

        func isOn(_ day: String) -> Bool { from <= day && day <= to }

        /// Кто и какая группа одной строкой.
        var whoLine: String {
            [who, group].compactMap { $0 }.joined(separator: " · ")
        }
    }

    let stay: Stay?
    let lessons: [Lesson]

    /// Время курорта: план записан по Стокгольму, где бы ни был телефон.
    static let timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// Минуты от полуночи по Стокгольму.
    static func minutes(_ date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func minutes(_ clock: String) -> Int {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : 0
    }

    /// Занятия сегодня, по времени начала.
    func lessons(on date: Date) -> [Lesson] {
        let today = Self.day(date)
        return lessons.filter { $0.isOn(today) }.sorted { $0.start < $1.start }
    }

    /// «14–21 февраля»: даты проживания.
    var stayDates: String? {
        guard let stay else { return nil }
        if stay.from == stay.to { return Format.date(stay.from) }
        // Один месяц: «14–21 февраля»; разные: «28 февраля – 3 марта».
        if stay.from.prefix(7) == stay.to.prefix(7), let first = Int(stay.from.suffix(2)) {
            return "\(first)–\(Format.date(stay.to))"
        }
        return "\(Format.date(stay.from)) – \(Format.date(stay.to))"
    }

    /// Свои места для карты: домик и места сбора школы. Одно место — один значок, даже если там две группы.
    func places(frame: LocalFrame) -> [SceneryData.Place] {
        var result: [SceneryData.Place] = []
        if let stay {
            let spot = frame.local(stay.coordinate)
            let detail = stayDates.map { "Жильё · \($0)" } ?? "Жильё"
            result.append(SceneryData.Place(kind: "cabin", name: stay.title, east: spot.east, north: spot.north, detail: detail))
        }
        var seen: [String] = []
        for lesson in lessons where !seen.contains(lesson.place.name) {
            seen.append(lesson.place.name)
            let here = lessons.filter { $0.place.name == lesson.place.name }
            let groups = here.compactMap(\.group).joined(separator: ", ")
            let spot = frame.local(lesson.place.coordinate)
            let detail = ["Сбор: \(lesson.title.lowercased())", groups.isEmpty ? nil : groups, "\(lesson.start)–\(lesson.end)"]
                .compactMap { $0 }
                .joined(separator: " · ")
            result.append(SceneryData.Place(kind: "school", name: lesson.place.name, east: spot.east, north: spot.north, detail: detail))
        }
        return result
    }

    /// Меняется вместе с планом: по нему модель понимает, что свои значки пора перерисовать.
    var key: String {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

// MARK: - Значок своего места

/// Значок своего места на карте: «Наш домик» или место сбора лыжной школы. Макет: Figma, FamilyPlaceBadge.
struct FamilyPlaceBadge: View {
    let kind: String
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: kind == "cabin" ? "house.fill" : "figure.skiing.downhill")
            .font(.system(size: size * 0.46, weight: .bold))
            .foregroundStyle(Palette.onAccent)
            .frame(width: size, height: size)
            .background(Palette.accent, in: Circle())
            .overlay(Circle().stroke(Palette.base, lineWidth: 2))
    }
}

// MARK: - Карточка лыжной школы

/// «Мой день» в дни занятий: когда отвести, когда и где забрать. Макет: Figma, SkiSchoolCard и SkiSchoolRow.
struct SkiSchoolCard: View {
    let lessons: [FamilyPlan.Lesson]
    let now: Date
    let showOnMap: (FamilyPlan.Place) -> Void

    private enum Stage { case before, running, finished }

    private func stage(_ lesson: FamilyPlan.Lesson) -> Stage {
        let minute = FamilyPlan.minutes(now)
        if minute < FamilyPlan.minutes(lesson.start) { return .before }
        if minute < FamilyPlan.minutes(lesson.end) { return .running }
        return .finished
    }

    /// Главное занятие сейчас: идущее, иначе ближайшее, иначе последнее.
    private var lead: FamilyPlan.Lesson? {
        lessons.first { stage($0) == .running } ?? lessons.first { stage($0) == .before } ?? lessons.last
    }

    /// У всех групп одно время: тогда оно только в заголовке.
    private var sameTime: Bool {
        Set(lessons.map { "\($0.start)–\($0.end)" }).count <= 1
    }

    private var title: String {
        guard let lead else { return "" }
        switch stage(lead) {
        case .before: return "Сбор в \(lead.start)"
        case .running: return "Забрать в \(lead.end)"
        case .finished: return "Закончилась в \(lead.end)"
        }
    }

    private var isOver: Bool { lead.map { stage($0) == .finished } ?? true }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(lessons.first?.title ?? "Занятия") · сегодня".uppercased())
                .font(Typo.overline)
                .foregroundStyle(Palette.textSecondary)
            Text(title)
                .font(Typo.headline)
                .foregroundStyle(isOver ? Palette.textSecondary : Palette.textPrimary)
            ForEach(Array(lessons.enumerated()), id: \.offset) { _, lesson in
                row(lesson)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private func row(_ lesson: FamilyPlan.Lesson) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "figure.skiing.downhill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Palette.accentText)
                .frame(width: 36, height: 36)
                .background(Palette.accentSoft, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(lesson.whoLine.isEmpty ? lesson.title : lesson.whoLine)
                    .font(Typo.subheadline)
                    .foregroundStyle(Palette.textPrimary)
                Text(sameTime ? lesson.place.name : "\(lesson.place.name) · \(lesson.start)–\(lesson.end)")
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                showOnMap(lesson.place)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "map.fill")
                        .font(.system(size: 12, weight: .bold))
                    Text("Карта")
                        .font(Typo.subheadline)
                }
                .foregroundStyle(Palette.accentText)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Palette.accentSoft, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(lesson.place.name) на карте")
        }
        .padding(.vertical, 6)
    }
}

/// Запрос «показать место на карте» из «Моего дня»: номер меняется на каждое нажатие.
struct MapFocus: Equatable {
    let id: Int
    /// Имя своего места: как в плане (place.name или stay.title).
    let name: String
}
