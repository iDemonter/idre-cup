import CoreLocation
import Foundation

/// Данные «Главной». Живут в RootView, а не на экране: возврат с другой вкладки ничего не сбрасывает,
/// и «на курорте» не превращается на секунду в «дома».
@MainActor
final class HomeFeed: ObservableObject {
    /// Личный сезон для карточки и последнего дня.
    struct Personal {
        /// За все сезоны ни одного дня.
        let isEmpty: Bool
        /// Текущий сезон; nil, если дней нет совсем.
        let season: MySeasonReply?
        /// Последний прошлый сезон, в котором были дни.
        var past: MySeasonsReply.Season?
    }

    /// Погода, лифты и снег на курорте, где сейчас телефон (иначе последний открытый на карте или Idre Fjäll).
    @Published private(set) var conditions: ConditionsReply?
    @Published private(set) var personal: Loadable<Personal> = .loading
    /// Таблица идущего кубка.
    @Published private(set) var standings: StandingsReply?
    /// Мои пройденные трассы за день с сервера: ими подписываются спуски.
    @Published private(set) var trails: [MyTrail] = []

    /// Чьи это цифры и чья таблица: у другого профиля и в другом кубке прежние не показываем.
    private var owner: String?
    private var cup: String?
    private var personalAt: Date?
    private var refreshing: Task<Void, Never>?

    // MARK: - Место

    /// Курорт, рядом с которым телефон, по данным самого телефона: работает и без связи.
    private func localResort(_ tracker: Tracker) -> String? {
        tracker.here.flatMap { ResortModel.nearest(to: $0) }
    }

    /// Телефон рядом с курортом. Курорты без модели узнаёт сервер.
    func isNearResort(_ tracker: Tracker) -> Bool {
        HomeDemo.isNear || conditions?.matched == "near" || localResort(tracker) != nil
    }

    /// Телефон на Idre Fjäll: программа и часы есть только для него. Himmelfjäll лежит на той же карте, но это другой курорт.
    func isOnIdre(_ tracker: Tracker) -> Bool {
        if HomeDemo.isNear { return true }
        if let conditions, conditions.matched == "near" { return conditions.resort.id == ResortGuide.resort }
        return localResort(tracker) == "idre"
    }

    /// Название курорта для заголовка; nil — курорт не опознан.
    func resortName(_ tracker: Tracker) -> String? {
        if let conditions, HomeDemo.isNear || conditions.matched == "near" { return conditions.resort.name }
        if tracker.isDemo || HomeDemo.isNear { return "Idre Fjäll" }
        return localResort(tracker).map { ResortModel.names[$0] ?? "Idre Fjäll" }
    }

    // MARK: - Загрузка

    func loadConditions(_ session: Session, tracker: Tracker) async {
        var reply = await session.conditions(near: tracker.here)
        // Сервер не нашёл курорта рядом: берём тот, что узнал телефон, или последний открытый на карте, а не Idre по умолчанию.
        let local = localResort(tracker)
        if reply?.matched == "default",
           let picked = local ?? UserDefaults.standard.string(forKey: "mapResort"), picked != "idre", picked != "idre-fjall",
           let chosen = await session.conditions(resort: picked) {
            reply = chosen
        }
        guard !Task.isCancelled else { return }
        guard let fresh = reply ?? HomeDemo.conditions else { return }
        conditions = fresh
        ConditionsAlerts.updateMorning(fresh)
        updateClosing(tracker)
    }

    /// Предупреждать о закрытии лифтов можно, только если телефон на этом курорте:
    /// сводка курорта с карты или Idre по умолчанию — не повод для уведомления.
    func updateClosing(_ tracker: Tracker) {
        guard let conditions else { return }
        let isHere = conditions.matched == nil || conditions.matched == "near"
        ConditionsAlerts.scheduleClosing(conditions, recording: tracker.isRecording && !tracker.isDemo && isHere)
    }

    func loadPersonal(_ session: Session) async {
        let who = session.profile?.id ?? session.me?.id
        if who != owner {
            owner = who
            personal = .loading
            personalAt = nil
            trails = []
        }
        // Вернулись на вкладку: те же цифры второй раз за минуту не спрашиваем.
        if let personalAt, Date().timeIntervalSince(personalAt) < 60 { return }
        if let demo = HomeDemo.pastOnly {
            personal = .loaded(demo)
            return
        }
        do {
            let list = try await session.mySeasons()
            let season = list.all.days > 0 ? try await session.mySeason(list.current) : nil
            guard !Task.isCancelled else { return }
            personal = .loaded(Personal(
                isEmpty: list.all.days == 0, season: season,
                past: HomeFacts.past(list.seasons, current: list.current)
            ))
            personalAt = Date()
        } catch {
            // Нет связи: прежние цифры остаются.
            guard !Task.isCancelled, personal.value == nil else { return }
            personal = .failed(Archive.failure(error))
        }
    }

    /// Обновление профиля и группы доводится до конца, даже если экран закрыли или телефон убрали: оно идёт
    /// несколькими запросами, и оборванное посередине оставило бы человека без группы. Второе параллельно не начинаем.
    func refresh(_ session: Session) async {
        if let refreshing {
            await refreshing.value
            return
        }
        let running = Task { await session.refresh() }
        refreshing = running
        await running.value
        refreshing = nil
    }

    /// Таблица нужна, только пока кубок идёт.
    func loadStandings(_ session: Session) async {
        let current = session.phase == .signedIn && session.cupIsOn ? session.group?.cup?.id ?? session.cup?.id : nil
        if current != cup {
            cup = current
            standings = nil
        }
        guard current != nil, let fresh = await session.standings(), !Task.isCancelled else { return }
        standings = fresh
    }

    func loadTrails(_ session: Session) async {
        guard let day = await session.day(), !Task.isCancelled else { return }
        trails = day.myTrails ?? []
    }
}

extension Loadable {
    /// Ответ уже есть, какой бы он ни был.
    var isSettled: Bool {
        if case .loading = self { return false }
        return true
    }
}
