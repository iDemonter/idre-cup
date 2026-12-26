import CoreLocation
import Foundation

extension HomePoint {
    init(_ spot: CLLocationCoordinate2D) {
        self.init(lat: spot.latitude, lon: spot.longitude)
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

/// Жильё на карте: хранение на телефоне и обмен с кубком. Чьё место показывать и что отправлять, решает HomeBook.
@MainActor
final class HomeStore: ObservableObject {
    @Published private(set) var book: HomeBook

    private static let bookKey = "homeBook"
    /// Место прежней сборки: одно на всех, без пометки, чьё оно. Этими же именами его задают для снимков экрана:
    /// -homeLat 61.88634 -homeLon 12.83393.
    private static let latitudeKey = "homeLat"
    private static let longitudeKey = "homeLon"

    /// Место из параметров запуска на телефоне не остаётся: следующий снимок начинается с чистой карты.
    private let isTemporary: Bool
    private var isExchanging = false
    /// Сервер не принял место: раньше этого времени не повторяем.
    private var retryAt = Date.distantPast

    init() {
        let defaults = UserDefaults.standard
        var old: HomePoint?
        if defaults.object(forKey: Self.latitudeKey) != nil, defaults.object(forKey: Self.longitudeKey) != nil {
            let point = HomePoint(lat: defaults.double(forKey: Self.latitudeKey), lon: defaults.double(forKey: Self.longitudeKey))
            if CLLocationCoordinate2DIsValid(point.coordinate) { old = point }
        }
        let isAsked = defaults.volatileDomain(forName: UserDefaults.argumentDomain)[Self.latitudeKey] != nil
        isTemporary = isAsked
        if isAsked, let old {
            book = HomeBook(own: old)
        } else if let data = defaults.data(forKey: Self.bookKey), let saved = try? JSONDecoder().decode(HomeBook.self, from: data) {
            book = saved
        } else if let old {
            book = HomeBook(inherited: old)
        } else {
            book = HomeBook()
        }
    }

    func place(_ spot: CLLocationCoordinate2D) {
        guard CLLocationCoordinate2DIsValid(spot) else { return }
        retryAt = .distantPast
        update { $0.place(HomePoint(spot)) }
    }

    func remove() {
        retryAt = .distantPast
        update { $0.remove() }
    }

    private func update(_ change: (inout HomeBook) -> Void) {
        var next = book
        change(&next)
        guard next != book else { return }
        book = next
        guard !isTemporary, let data = try? JSONEncoder().encode(next) else { return }
        let defaults = UserDefaults.standard
        defaults.set(data, forKey: Self.bookKey)
        // Место прежней сборки уже в книге.
        defaults.removeObject(forKey: Self.latitudeKey)
        defaults.removeObject(forKey: Self.longitudeKey)
    }

    // MARK: - Обмен с кубком

    /// Узнать жильё группы и отправить своё, если в кубке пусто или стоит моё.
    /// Не вышло — место стоит на телефоне, повторим позже.
    func exchange(with session: Session, isOffline: Bool) async {
        guard !isExchanging else { return }
        isExchanging = true
        defer { isExchanging = false }

        meet(session)
        guard change(in: session) != nil, !isOffline, Date() >= retryAt else { return }
        // Пока телефон был без связи, жильё мог поставить кто-то другой: перед отправкой узнаём, что стоит в кубке сейчас.
        guard await session.freshCup() != nil else { return }
        meet(session)
        // Второй раз — если человек переставил жильё, пока прежнее место было в пути.
        for _ in 0..<2 {
            guard let cup = session.cup, let next = change(in: session) else { return }
            guard await session.shareHome(next.point) else {
                retryAt = Date().addingTimeInterval(300)
                return
            }
            update { $0.sent(next, in: cup.id) }
            meet(session)
        }
    }

    /// С детского телефона место группе не уходит.
    private func change(in session: Session) -> HomeChange? {
        guard session.phase == .signedIn, !session.isKid, let cup = session.cup else { return nil }
        return book.change(for: cup.home, in: cup.id)
    }

    private func meet(_ session: Session) {
        switch session.phase {
        case .signedIn:
            if let cup = session.cup {
                update { $0.meet(cup.home, in: cup.id) }
            } else {
                update { $0.leaveGroup() }
            }
        case .profileOnly, .signedOut:
            update { $0.leaveGroup() }
        case .loading, .noServer:
            // Сервер ещё не ответил: жильё группы остаётся тем, которое запомнили.
            break
        }
    }
}
