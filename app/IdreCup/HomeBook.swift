import Foundation

/// Точка жилья. В таком же виде она лежит в кубке на сервере (`home`).
struct HomePoint: Codable, Equatable {
    let lat: Double
    let lon: Double

    /// Шесть знаков после запятой — это 10 см: точнее метку на карте не поставить.
    var rounded: HomePoint {
        HomePoint(lat: (lat * 1_000_000).rounded() / 1_000_000, lon: (lon * 1_000_000).rounded() / 1_000_000)
    }

    /// Та же точка: округление на телефоне и на сервере её не меняет.
    func matches(_ other: HomePoint?) -> Bool {
        guard let other else { return false }
        return abs(lat - other.lat) < 0.000_002 && abs(lon - other.lon) < 0.000_002
    }
}

/// Чьё жильё показано на карте.
enum HomeOwner: Equatable {
    /// Поставлено на этом телефоне.
    case mine
    /// Домик из личного плана.
    case plan
    /// Жильё группы: его поставил кто-то другой.
    case group
}

struct ShownHome: Equatable {
    let point: HomePoint
    let owner: HomeOwner
}

/// Что телефон отправляет в кубок.
enum HomeChange: Equatable {
    case put(HomePoint)
    case clear

    var point: HomePoint? {
        if case .put(let point) = self { return point }
        return nil
    }
}

/// Чьё жильё где стоит. Телефон двигает и убирает только своё место. Жильё группы — первое поставленное в кубке:
/// его видят те, кто своё не ставил. Правила — docs/spec-additions-stay-2026-12.md. Здесь нет ни экранов, ни сети:
/// то же самое проверяется тестами без телефона (HomeBookTests).
struct HomeBook: Codable, Equatable {
    /// Поставлено на этом телефоне.
    private(set) var own: HomePoint?
    /// Жильё группы, которое поставил кто-то другой. Запомнено, чтобы показывать его и без связи.
    private(set) var group: HomePoint?
    /// Какое моё место сейчас стоит в кубке: ключ — id кубка. По нему телефон узнаёт в жилье группы своё.
    private(set) var shared: [String: HomePoint] = [:]
    /// Точка прежней сборки: та хранила одно место на всех и не помнила, своё оно или взято из кубка.
    private(set) var isInherited = false

    /// Кубок, в котором стоит точка прежней сборки, неизвестен: это первый, который увидит новая.
    private static let anyCup = ""

    init() {}

    init(own point: HomePoint) {
        own = point.rounded
    }

    init(inherited point: HomePoint) {
        own = point
        shared = [Self.anyCup: point]
        isInherited = true
    }

    private enum CodingKeys: String, CodingKey {
        case own, group, shared, isInherited
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        own = try container.decodeIfPresent(HomePoint.self, forKey: .own)
        group = try container.decodeIfPresent(HomePoint.self, forKey: .group)
        shared = try container.decodeIfPresent([String: HomePoint].self, forKey: .shared) ?? [:]
        isInherited = try container.decodeIfPresent(Bool.self, forKey: .isInherited) ?? false
    }

    // MARK: - Что показать

    /// Жильё на карте одно. `stay` — домик из личного плана.
    func shown(stay: HomePoint?) -> ShownHome? {
        if let own, !isInherited { return ShownHome(point: own, owner: .mine) }
        if let stay { return ShownHome(point: stay, owner: .plan) }
        if let own { return ShownHome(point: own, owner: .mine) }
        return group.map { ShownHome(point: $0, owner: .group) }
    }

    /// Моё место видит вся группа.
    func isShared(in cup: String?) -> Bool {
        guard let own, let cup else { return false }
        return own.matches(shared[cup])
    }

    /// Увидит ли группа место, которое сейчас поставят: в кубке пусто или стоит моё.
    func reachesGroup(_ home: HomePoint?, in cup: String) -> Bool {
        guard let home else { return true }
        return isMine(home, in: cup)
    }

    private func isMine(_ home: HomePoint, in cup: String) -> Bool {
        home.matches(own) || home.matches(shared[cup] ?? shared[Self.anyCup])
    }

    // MARK: - Поставить и убрать

    mutating func place(_ point: HomePoint) {
        own = point.rounded
        isInherited = false
    }

    /// «Убрать», а при домике из плана — «Как было».
    mutating func remove() {
        own = nil
        isInherited = false
    }

    // MARK: - Группа

    /// Что стоит в кубке по последнему ответу сервера.
    mutating func meet(_ home: HomePoint?, in cup: String) {
        if let unknown = shared.removeValue(forKey: Self.anyCup), shared[cup] == nil {
            shared[cup] = unknown
        }
        if isInherited, let home, !home.matches(own) {
            // Жильё кубка с тех пор переставили: точка прежней сборки была его копией.
            own = nil
            isInherited = false
        }
        if let home, home.matches(own) {
            shared[cup] = home
        } else if let mine = shared[cup], !mine.matches(home) {
            shared[cup] = nil
        }
        // Моё место, которое ещё не успело переехать или уйти из кубка, жильём группы не показываем.
        group = home.flatMap { isMine($0, in: cup) ? nil : $0 }
    }

    /// Что отправить в кубок, где сейчас стоит `home`; nil — ничего. Чужое место не трогаем.
    func change(for home: HomePoint?, in cup: String) -> HomeChange? {
        guard let own else {
            guard let home else { return nil }
            return isMine(home, in: cup) ? .clear : nil
        }
        // Точка прежней сборки сама в кубок не уходит: иначе убранное жильё возвращал бы каждый телефон с его копией.
        guard !isInherited, !own.matches(home) else { return nil }
        guard let home else { return .put(own) }
        return isMine(home, in: cup) ? .put(own) : nil
    }

    /// Сервер принял изменение.
    mutating func sent(_ change: HomeChange, in cup: String) {
        shared[cup] = change.point
    }

    /// Группы нет: её жильё больше не показываем, а своё остаётся.
    mutating func leaveGroup() {
        group = nil
        shared[Self.anyCup] = nil
        isInherited = false
    }
}
