import Foundation

/// Моё задание на сегодня. Больше его не видит никто.
struct Mission: Codable, Equatable {
    let day: String
    let text: String
    let done: Bool
    /// Заменить можно один раз за день.
    let canReplace: Bool
    /// Вечерняя игра началась: задания закрыты.
    let closed: Bool
}

/// Задание дня в памяти телефона: его можно прочитать и без связи, даже если приложение закрыли и открыли снова.
/// Прошлые дни не храним: сервер стирает их задания, и телефону они ни к чему.
struct MissionMemory {
    let defaults: UserDefaults

    private static let key = "missionOfDay"

    private struct Saved: Codable {
        /// Участник, которому выдали задание: на этом телефоне мог войти и другой человек.
        let owner: String
        let mission: Mission
    }

    private var saved: Saved? {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }

    /// `mission` — ответ сервера. nil значит, что задания нет: прежнее забываем.
    func save(_ mission: Mission?, for owner: String) {
        guard let mission, let data = try? JSONEncoder().encode(Saved(owner: owner, mission: mission)) else {
            clear()
            return
        }
        defaults.set(data, forKey: Self.key)
    }

    /// Задание участника на день `today` («2027-01-05»).
    func mission(for owner: String, today: String) -> Mission? {
        guard let saved, saved.owner == owner, saved.mission.day == today else { return nil }
        return saved.mission
    }

    /// Наступил другой день: вчерашнее задание стираем.
    func forgetPast(today: String) {
        if let saved, saved.mission.day != today { clear() }
    }

    func clear() {
        defaults.removeObject(forKey: Self.key)
    }
}
