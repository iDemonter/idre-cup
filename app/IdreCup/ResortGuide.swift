import Foundation

/// День курорта на телефоне: загружает программу и часы, хранит их и знает, который час на курорте.
/// Живёт в RootView: данные нужны и «Главной», и карте. Правила — docs/spec-additions-resort-day-2026-12.md.
@MainActor
final class ResortGuide: ObservableObject {
    /// Курорт, для которого есть таблица (server/config/resort-day.json).
    static let resort = "idre-fjall"

    @Published private(set) var book: ResortDayBook?
    /// День и минута по часам курорта.
    @Published private(set) var now = ResortGuide.clock()
    /// Сервер ответил, или ответа не будет. До этого «данных нет» ещё не значит, что их нет.
    @Published private(set) var isSettled = false

    /// Дней в одном ответе: неделя полоски и ещё один, чтобы у закрытого места было «завтра с 17:00».
    private static let span = ResortDayBook.stripDays + 1
    /// Когда пришёл кусок, который начинается с этого дня.
    private var loadedAt: [String: Date] = [:]

    init() {
        book = ResortDayDemo.book ?? Self.saved()
    }

    // MARK: - Который час

    /// Часы идут, пока приложение на экране: «открыто», «идёт» и «через 45 минут» меняются сами.
    func run() async {
        while !Task.isCancelled {
            let fresh = Self.clock()
            if fresh != now { now = fresh }
            let passed = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
            try? await Task.sleep(for: .seconds(60.1 - passed))
        }
    }

    private nonisolated static func clock() -> ResortClock {
        ResortDayDemo.clock ?? ResortClock(day: FamilyPlan.day(Date()), minute: FamilyPlan.minutes(Date()))
    }

    // MARK: - Загрузка

    /// Первый день назначенного кубка, если он на этом курорте: его программу показываем ещё дома.
    static func trip(_ session: Session) -> String? {
        guard case .none(let next?) = session.cupMoment, next.resort?.id == resort else { return nil }
        return next.startsOn
    }

    /// Ближайшая неделя, а перед поездкой ещё и дни кубка. Меняются они редко: каждый кусок просим не чаще раза в час.
    /// Нет связи — остаётся то, что уже лежит на телефоне.
    func load(_ session: Session) async {
        guard ResortDayDemo.book == nil, GroupsDemo.mode == nil, session.hasProfile else { return }
        var starts = [now.day]
        if let trip = Self.trip(session), trip > now.day { starts.append(trip) }
        for from in starts where Date().timeIntervalSince(loadedAt[from] ?? .distantPast) > 3_600 {
            guard let reply = await session.resortDays(Self.resort, from: from, count: Self.span) else { continue }
            loadedAt[from] = Date()
            take(reply, from: from)
        }
        // Оборванная загрузка ещё ничего не значит: следом начнётся новая.
        if !Task.isCancelled { isSettled = true }
    }

    private func take(_ reply: ResortDaysReply, from: String) {
        var fresh = book ?? ResortDayBook(reply)
        fresh.take(reply, from: from, count: Self.span)
        fresh.forget(before: now.day)
        guard fresh != book else { return }
        book = fresh
        save()
    }

    // MARK: - На телефоне

    private static let file = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("resort-days.json")
    /// Снимки экрана (ключ из параметра запуска, демо-группа) на телефоне ничего не запоминают.
    private static let isOff = ProcessInfo.processInfo.arguments.contains("-token") || GroupsDemo.mode != nil

    private static func saved() -> ResortDayBook? {
        guard !isOff, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(ResortDayBook.self, from: data)
    }

    private func save() {
        guard !Self.isOff, let book, let data = try? JSONEncoder().encode(book) else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: .atomic)
    }
}
