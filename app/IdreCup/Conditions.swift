import CoreLocation
import SwiftUI
import UserNotifications

/// Условия на курорте с сервера: лифты, трассы, часы, погода, снег (с сайта курорта) и прогноз (yr.no).
struct ConditionsReply: Decodable {
    struct Resort: Decodable {
        let id: String
        let name: String
    }

    struct Count: Decodable {
        let open: Int
        let total: Int
    }

    struct Hours: Decodable {
        let opens: String
        let closes: String
    }

    struct Lift: Decodable, Identifiable {
        let code: String
        let name: String
        let status: String?
        let today: Hours?
        let comment: String?
        var id: String { code + name }
        var isOpen: Bool { status == "open" }
        var isClosed: Bool { status == "closed" }
    }

    /// Трасса из списка курорта. ref — номер, у горок Стокгольма его нет.
    struct PisteItem: Decodable {
        let ref: String?
        let name: String?
        let status: String?
        let comment: String?
    }

    /// Когда курорт откроется: день «2026-12-18» и время «09:00», если оно известно.
    struct Opening: Decodable {
        let date: String
        let time: String?
    }

    struct Place: Decodable {
        let temp: Double?
        let wind: Double?
        let gust: Double?
    }

    struct Weather: Decodable {
        let top: Place?
        let valley: Place?
    }

    struct Snow: Decodable {
        let piste: Double?
        let terrain: Double?
        let fresh: Double?
        let last24h: Double?
    }

    struct Status: Decodable {
        /// Сколько работает сегодня. nil — курорт этого не пишет: это «нет данных», а не ноль.
        let lifts: Count?
        let pistes: Count?
        let liftList: [Lift]?
        let pisteList: [PisteItem]?
        /// open, closed (сегодня выходной), preseason (сезон не начался) или nil.
        let day: String?
        let opensNext: Opening?
        let weather: Weather?
        let snow: Snow?
        let closes: String?
        let source: String?
    }

    struct Day: Decodable {
        let date: String
        let min: Int
        let max: Int
        let wind: Int
        let precipitation: Double
        /// Код погоды MET Norway: «cloudy», «lightsnow», «partlycloudy_day»…
        let symbol: String?
        let text: String?
    }

    struct Hour: Decodable, Identifiable {
        let time: String
        let temp: Double
        let wind: Double
        let precipitation: Double
        let symbol: String?
        let text: String?
        var id: String { time }
    }

    struct Forecast: Decodable {
        let day: Day
        let tomorrow: Day?
        let hours: [Hour]
    }

    let resort: Resort
    /// Как сервер выбрал курорт: asked (по id), near (рядом с телефоном), default (Idre Fjäll по умолчанию).
    let matched: String?
    let status: Status?
    let forecast: Forecast?
}

extension ConditionsReply.Day {
    /// «−12…−8°, ветер до 6 м/с, небольшой снег».
    var summary: String {
        let temp = min == max ? "\(Format.degrees(Double(min)))" : "\(Format.degrees(Double(min)))…\(Format.degrees(Double(max)))"
        var parts = ["\(temp)°", "ветер до \(wind) м/с"]
        if let text { parts.append(text) }
        return parts.joined(separator: ", ")
    }
}

/// Полоса условий на «Главной»: погода сейчас и днём, до скольки лифты, сколько открыто. Нажатие — подробности.
struct ConditionsStrip: View {
    let conditions: ConditionsReply
    @State private var showsDetails = false

    var body: some View {
        Button {
            showsDetails = true
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(conditions.resort.name.uppercased())
                        .font(Typo.overline)
                        .foregroundStyle(Palette.textSecondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.textSecondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    if let top = conditions.status?.weather?.top?.temp {
                        value("\(Format.degrees(top))°", "вершина")
                    }
                    if let valley = conditions.status?.weather?.valley?.temp {
                        value("\(Format.degrees(valley))°", "внизу")
                    }
                    if let status = conditions.status, !status.isShut {
                        if let closes = status.closes {
                            value(ConditionsReply.Status.short(closes), "лифты до")
                        }
                        if let pistes = status.pistes, pistes.total > 0 {
                            value("\(pistes.open)/\(pistes.total)", "трасс")
                        }
                    }
                }
                if let status = conditions.status, status.isShut, let note = status.dayNote {
                    Text(note.prefix(1).uppercased() + note.dropFirst())
                        .font(Typo.subheadline)
                        .foregroundStyle(Palette.textPrimary)
                }
                if let day = conditions.forecast?.day {
                    Text("Днём: \(day.summary)")
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showsDetails) {
            ConditionsDetails(conditions: conditions)
                .preferredColorScheme(.dark)
                .presentationDetents([.medium, .large])
        }
    }

    private func value(_ big: String, _ small: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(big)
                .font(Typo.title3)
                .foregroundStyle(Palette.textPrimary)
            Text(small)
                .font(Typo.caption2)
                .foregroundStyle(Palette.textSecondary)
        }
    }
}

/// Подробно: ветер, снег, лифты с часами и статусом, прогноз по часам.
struct ConditionsDetails: View {
    let conditions: ConditionsReply

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(conditions.resort.name)
                    .font(Typo.title1)
                    .foregroundStyle(Palette.textPrimary)
                if let status = conditions.status {
                    if status.isShut, let note = status.dayNote {
                        Text(note.prefix(1).uppercased() + note.dropFirst())
                            .font(Typo.headline)
                            .foregroundStyle(Palette.textPrimary)
                    }
                    if let top = status.weather?.top {
                        line("Вершина", [top.temp.map { "\(Format.degrees($0))°" }, top.wind.map { "ветер \(Int($0)) м/с" }, top.gust.map { "порывы \(Int($0))" }])
                    }
                    if let valley = status.weather?.valley {
                        line("Внизу", [valley.temp.map { "\(Format.degrees($0))°" }, valley.wind.map { "ветер \(Int($0)) м/с" }])
                    }
                    if let snow = status.snow {
                        line("Снег", [snow.piste.map { "в трассе \(Int($0)) см" }, snow.terrain.map { "вне трасс \(Int($0)) см" }, (snow.fresh ?? snow.last24h).map { "свежий \(Int($0)) см" }])
                    }
                    line("Открыто", [
                        status.lifts.map { "лифтов \($0.open) из \($0.total)" } ?? "лифты: нет данных",
                        status.pistes.map { "трасс \($0.open) из \($0.total)" } ?? "трассы: нет данных",
                    ])
                    if let list = status.liftList, !list.isEmpty {
                        Text("ЛИФТЫ")
                            .font(Typo.overline)
                            .foregroundStyle(Palette.textSecondary)
                            .padding(.top, 4)
                        ForEach(list) { lift in
                            HStack {
                                Circle()
                                    .fill(lift.isOpen ? Palette.success : (lift.isClosed ? Palette.error : Palette.textSecondary))
                                    .frame(width: 8, height: 8)
                                Text(lift.code == lift.name ? lift.name : "\(lift.code) · \(lift.name)")
                                    .font(Typo.subheadline)
                                    .foregroundStyle(Palette.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text(lift.today.map { "\($0.opens)–\($0.closes)" } ?? (lift.isClosed ? "закрыт" : ""))
                                    .font(Typo.caption1)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                            if let comment = lift.comment {
                                Text(comment)
                                    .font(Typo.caption2)
                                    .foregroundStyle(Palette.textSecondary)
                                    .padding(.leading, 16)
                            }
                        }
                    }
                    if let list = status.pisteList, !list.isEmpty {
                        Text("ТРАССЫ")
                            .font(Typo.overline)
                            .foregroundStyle(Palette.textSecondary)
                            .padding(.top, 4)
                        ForEach(Array(list.enumerated()), id: \.offset) { _, piste in
                            HStack(alignment: .firstTextBaseline) {
                                Text([piste.ref, piste.name].compactMap { $0 }.joined(separator: " · "))
                                    .font(Typo.subheadline)
                                    .foregroundStyle(Palette.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                OpenStatusLabel(state: OpenState(piste.status))
                            }
                            if let comment = piste.comment {
                                Text(comment)
                                    .font(Typo.caption2)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                        }
                    }
                } else {
                    Text("Сайт курорта сейчас не отдаёт данные о лифтах. Ниже прогноз погоды.")
                        .font(Typo.caption1)
                        .foregroundStyle(Palette.textSecondary)
                }
                if let forecast = conditions.forecast {
                    Text("ПРОГНОЗ")
                        .font(Typo.overline)
                        .foregroundStyle(Palette.textSecondary)
                        .padding(.top, 4)
                    line("Сегодня", [forecast.day.summary])
                    if let tomorrow = forecast.tomorrow {
                        line("Завтра", [tomorrow.summary])
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(forecast.hours) { hour in
                                VStack(spacing: 2) {
                                    Text(Format.hour(hour.time))
                                        .font(Typo.caption2)
                                        .foregroundStyle(Palette.textSecondary)
                                    Text("\(Format.degrees(hour.temp))°")
                                        .font(Typo.subheadline)
                                        .foregroundStyle(Palette.textPrimary)
                                    Text("\(Int(hour.wind.rounded())) м/с")
                                        .font(Typo.caption2)
                                        .foregroundStyle(Palette.textSecondary)
                                }
                            }
                        }
                    }
                    Text("Прогноз: MET Norway (yr.no). Лифты и снег: сайт курорта.")
                        .font(Typo.caption2)
                        .foregroundStyle(Palette.textSecondary.opacity(0.7))
                }
            }
            .padding(20)
        }
        .background(Palette.base.ignoresSafeArea())
    }

    private func line(_ title: String, _ parts: [String?]) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(Typo.subheadline)
                .foregroundStyle(Palette.textPrimary)
                .frame(width: 80, alignment: .leading)
            Text(parts.compactMap { $0 }.joined(separator: " · "))
                .font(Typo.caption1)
                .foregroundStyle(Palette.textSecondary)
        }
    }
}

enum ConditionsAlerts {
    static let closingID = "lifts-closing"

    /// Утреннее напоминание с погодой: ближайшее 9:15 (сегодня или завтра) получает прогноз.
    static func updateMorning(_ conditions: ConditionsReply) {
        guard let forecast = conditions.forecast else { return }
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
            for request in requests where request.identifier.hasPrefix(Notifier.morningPrefix) {
                guard let trigger = request.trigger as? UNCalendarNotificationTrigger,
                      let date = trigger.nextTriggerDate() else { continue }
                let day: ConditionsReply.Day?
                if calendar.isDateInToday(date) {
                    day = forecast.day
                } else if calendar.isDateInTomorrow(date) {
                    day = forecast.tomorrow
                } else {
                    continue
                }
                guard let day, let content = request.content.mutableCopy() as? UNMutableNotificationContent else { continue }
                content.body = "\(conditions.resort.name): \(day.summary). Включите запись трека, чтобы спуски пошли в зачёт."
                center.add(UNNotificationRequest(identifier: request.identifier, content: content, trigger: trigger))
            }
        }
    }

    /// За 30 минут до закрытия последнего лифта, пока идёт запись.
    static func scheduleClosing(_ conditions: ConditionsReply, recording: Bool) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [closingID])
        guard recording, let closes = conditions.status?.closes else { return }
        let parts = closes.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        guard let closing = calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date()) else { return }
        let warning = closing.addingTimeInterval(-30 * 60)
        guard warning > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = "Лифты закрываются в \(closes)"
        content.body = "\(conditions.resort.name): осталось полчаса, успейте на последний подъём."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: warning.timeIntervalSinceNow, repeats: false)
        center.add(UNNotificationRequest(identifier: closingID, content: content, trigger: trigger))
    }
}
