import XCTest
#if canImport(IdreCupTrack)
@testable import IdreCupTrack
#endif

/// Тайное задание остаётся на телефоне без связи, но только сегодняшнее и только своё.
final class MissionMemoryTests: XCTestCase {
    private let suite = "MissionMemoryTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func mission(day: String = "2027-01-05", done: Bool = false, canReplace: Bool = true) -> Mission {
        Mission(day: day, text: "Пусть Олег споёт на подъёмнике хотя бы один куплет", done: done, canReplace: canReplace, closed: false)
    }

    /// Приложение закрыли и открыли: память читает уже другой экземпляр.
    func testMissionSurvivesRestart() {
        MissionMemory(defaults: defaults).save(mission(), for: "maks")
        XCTAssertEqual(MissionMemory(defaults: defaults).mission(for: "maks", today: "2027-01-05"), mission())
    }

    /// Отметка и замена тоже запоминаются: после перезапуска задание не станет снова невыполненным.
    func testLastAnswerIsRemembered() {
        let memory = MissionMemory(defaults: defaults)
        memory.save(mission(), for: "maks")
        memory.save(mission(done: true, canReplace: false), for: "maks")
        XCTAssertEqual(memory.mission(for: "maks", today: "2027-01-05"), mission(done: true, canReplace: false))
    }

    func testYesterdayIsNotShownAndIsErased() {
        let memory = MissionMemory(defaults: defaults)
        memory.save(mission(), for: "maks")
        XCTAssertNil(memory.mission(for: "maks", today: "2027-01-06"))
        memory.forgetPast(today: "2027-01-06")
        XCTAssertNil(memory.mission(for: "maks", today: "2027-01-05"))
    }

    func testTodayIsNotErased() {
        let memory = MissionMemory(defaults: defaults)
        memory.save(mission(), for: "maks")
        memory.forgetPast(today: "2027-01-05")
        XCTAssertEqual(memory.mission(for: "maks", today: "2027-01-05"), mission())
    }

    /// На телефоне вошёл другой человек: чужое задание ему не показываем.
    func testOtherPersonDoesNotSeeIt() {
        let memory = MissionMemory(defaults: defaults)
        memory.save(mission(), for: "maks")
        XCTAssertNil(memory.mission(for: "yulia", today: "2027-01-05"))
    }

    /// Сервер ответил, что задания нет.
    func testNoMissionForgetsPrevious() {
        let memory = MissionMemory(defaults: defaults)
        memory.save(mission(), for: "maks")
        memory.save(nil, for: "maks")
        XCTAssertNil(memory.mission(for: "maks", today: "2027-01-05"))
    }
}
