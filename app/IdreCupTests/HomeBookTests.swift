import XCTest
#if canImport(IdreCupTrack)
@testable import IdreCupTrack
#endif

/// Чьё жильё где стоит (docs/spec-additions-stay-2026-12.md). Точки выдуманные.
final class HomeBookTests: XCTestCase {
    private let first = HomePoint(lat: 61.881, lon: 12.841)
    private let second = HomePoint(lat: 61.882, lon: 12.842)
    private let third = HomePoint(lat: 61.883, lon: 12.843)
    private let cabin = HomePoint(lat: 61.884, lon: 12.844)

    /// Кубок на сервере: одно жильё, его меняет любой запрос.
    private struct Cup {
        let id: String
        var home: HomePoint?
    }

    /// Обмен телефона с кубком: узнать, что стоит, отправить своё, если есть что. Возвращает, что ушло.
    @discardableResult
    private func sync(_ phone: inout HomeBook, _ cup: inout Cup) -> HomeChange? {
        phone.meet(cup.home, in: cup.id)
        guard let change = phone.change(for: cup.home, in: cup.id) else { return nil }
        cup.home = change.point
        phone.sent(change, in: cup.id)
        phone.meet(cup.home, in: cup.id)
        XCTAssertNil(phone.change(for: cup.home, in: cup.id), "после обмена отправлять нечего")
        return change
    }

    // MARK: - Поставить, переставить, убрать

    func testFirstPlacedHomeIsSeenByGroup() {
        var cup = Cup(id: "a")
        var mine = HomeBook()
        var other = HomeBook()
        XCTAssertNil(mine.shown(stay: nil))
        XCTAssertTrue(mine.reachesGroup(cup.home, in: cup.id))

        mine.place(first)
        XCTAssertFalse(mine.isShared(in: cup.id))
        XCTAssertEqual(sync(&mine, &cup), .put(first))
        XCTAssertTrue(mine.isShared(in: cup.id))

        XCTAssertNil(sync(&other, &cup))
        XCTAssertEqual(mine.shown(stay: nil), ShownHome(point: first, owner: .mine))
        XCTAssertEqual(other.shown(stay: nil), ShownHome(point: first, owner: .group))
        XCTAssertFalse(other.isShared(in: cup.id))
    }

    func testSecondFamilyDoesNotMoveFirst() {
        var cup = Cup(id: "a")
        var mine = HomeBook()
        var other = HomeBook()
        mine.place(first)
        sync(&mine, &cup)
        sync(&other, &cup)

        XCTAssertFalse(other.reachesGroup(cup.home, in: cup.id))
        other.place(second)
        XCTAssertNil(sync(&other, &cup))
        XCTAssertNil(sync(&mine, &cup))

        XCTAssertEqual(cup.home, first)
        XCTAssertEqual(mine.shown(stay: nil), ShownHome(point: first, owner: .mine))
        XCTAssertEqual(other.shown(stay: nil), ShownHome(point: second, owner: .mine))
        XCTAssertFalse(other.isShared(in: cup.id))
    }

    func testMovingOwnHomeMovesGroupHome() {
        var cup = Cup(id: "a")
        var mine = HomeBook()
        var kid = HomeBook()
        mine.place(first)
        sync(&mine, &cup)
        XCTAssertTrue(mine.reachesGroup(cup.home, in: cup.id))

        mine.place(second)
        XCTAssertFalse(mine.isShared(in: cup.id), "группа ещё видит прежнее место")
        XCTAssertEqual(sync(&mine, &cup), .put(second))
        sync(&kid, &cup)
        XCTAssertEqual(kid.shown(stay: nil), ShownHome(point: second, owner: .group))
    }

    func testRemovedHomeStaysRemoved() {
        var cup = Cup(id: "a")
        var mine = HomeBook()
        var other = HomeBook()
        mine.place(first)
        sync(&mine, &cup)
        sync(&other, &cup)

        mine.remove()
        // Пока кубок не ответил, убранное место не возвращается на карту как «жильё группы».
        mine.meet(cup.home, in: cup.id)
        XCTAssertNil(mine.shown(stay: nil))
        XCTAssertEqual(sync(&mine, &cup), .clear)
        XCTAssertNil(cup.home)

        // Другой телефон его не возвращает: у него была только копия.
        XCTAssertNil(sync(&other, &cup))
        XCTAssertNil(cup.home)
        XCTAssertNil(other.shown(stay: nil))
    }

    func testOwnHomeGoesToGroupWhenPlaceIsFree() {
        var cup = Cup(id: "a")
        var mine = HomeBook()
        var other = HomeBook()
        mine.place(first)
        sync(&mine, &cup)
        other.place(second)
        sync(&other, &cup)

        mine.remove()
        sync(&mine, &cup)
        XCTAssertEqual(sync(&other, &cup), .put(second))
        sync(&mine, &cup)
        XCTAssertEqual(mine.shown(stay: nil), ShownHome(point: second, owner: .group))
    }

    func testPlacedTwiceWhileFirstRequestWasOnItsWay() {
        var cup = Cup(id: "a")
        var mine = HomeBook()
        mine.place(first)
        let change = mine.change(for: cup.home, in: cup.id)
        XCTAssertEqual(change, .put(first))
        // Запрос ушёл, а человек уже поставил точнее.
        mine.place(second)
        cup.home = first
        mine.sent(.put(first), in: cup.id)
        XCTAssertEqual(sync(&mine, &cup), .put(second))
        XCTAssertEqual(cup.home, second)
    }

    func testServerAnswerWasLost() {
        var cup = Cup(id: "a")
        var mine = HomeBook()
        mine.place(first)
        // Сервер место записал, а ответ до телефона не дошёл.
        cup.home = first
        XCTAssertNil(sync(&mine, &cup))
        XCTAssertTrue(mine.isShared(in: cup.id))
    }

    func testRoundingDoesNotMakeAnotherPlace() {
        var cup = Cup(id: "a")
        var mine = HomeBook()
        let rough = HomePoint(lat: 61.88634012345, lon: 12.83393098765)
        mine.place(rough)
        XCTAssertEqual(mine.own, HomePoint(lat: 61.88634, lon: 12.833931))
        cup.home = rough
        XCTAssertNil(sync(&mine, &cup))
        XCTAssertTrue(mine.isShared(in: cup.id))
    }

    // MARK: - Несколько кубков и групп

    func testNewCupGetsOwnHome() {
        var old = Cup(id: "a")
        var new = Cup(id: "b")
        var mine = HomeBook()
        var other = HomeBook()
        mine.place(first)
        sync(&mine, &old)
        sync(&other, &old)

        XCTAssertNil(sync(&other, &new), "копия чужого места в новый кубок не уходит")
        XCTAssertNil(other.shown(stay: nil))
        XCTAssertEqual(sync(&mine, &new), .put(first))
        sync(&other, &new)
        XCTAssertEqual(other.shown(stay: nil), ShownHome(point: first, owner: .group))
    }

    func testMoveReachesEveryGroupWhereHomeIsMine() {
        var friends = Cup(id: "a")
        var family = Cup(id: "b")
        var mine = HomeBook()
        mine.place(first)
        sync(&mine, &friends)
        sync(&mine, &family)

        mine.place(second)
        XCTAssertEqual(sync(&mine, &friends), .put(second))
        // В другой группе всё ещё стоит прежнее место, и телефон помнит, что оно своё.
        XCTAssertEqual(sync(&mine, &family), .put(second))
    }

    func testLeavingGroupKeepsOwnHome() {
        var cup = Cup(id: "a", home: first)
        var mine = HomeBook()
        sync(&mine, &cup)
        XCTAssertEqual(mine.shown(stay: nil)?.owner, .group)
        mine.leaveGroup()
        XCTAssertNil(mine.shown(stay: nil))

        mine.place(second)
        mine.leaveGroup()
        XCTAssertEqual(mine.shown(stay: nil), ShownHome(point: second, owner: .mine))
    }

    // MARK: - Личный план

    func testPlanCabinMovesAndComesBack() {
        var cup = Cup(id: "a")
        var mine = HomeBook()
        XCTAssertEqual(mine.shown(stay: cabin), ShownHome(point: cabin, owner: .plan))
        XCTAssertNil(sync(&mine, &cup), "личный план группе не виден")

        mine.place(first)
        XCTAssertEqual(mine.shown(stay: cabin), ShownHome(point: first, owner: .mine))
        XCTAssertEqual(sync(&mine, &cup), .put(first))

        mine.remove()
        XCTAssertEqual(mine.shown(stay: cabin), ShownHome(point: cabin, owner: .plan))
        XCTAssertEqual(sync(&mine, &cup), .clear)
    }

    func testPlanCabinIsMoreImportantThanGroupHome() {
        var cup = Cup(id: "a", home: first)
        var mine = HomeBook()
        sync(&mine, &cup)
        XCTAssertEqual(mine.shown(stay: cabin), ShownHome(point: cabin, owner: .plan))
        XCTAssertEqual(mine.shown(stay: nil), ShownHome(point: first, owner: .group))
    }

    // MARK: - Точка прежней сборки

    func testInheritedHomeFollowsCup() {
        var cup = Cup(id: "a", home: first)
        var phone = HomeBook(inherited: first)
        XCTAssertNil(sync(&phone, &cup))
        XCTAssertEqual(phone.shown(stay: nil), ShownHome(point: first, owner: .mine))
        XCTAssertEqual(phone.shown(stay: cabin), ShownHome(point: cabin, owner: .plan))

        cup.home = second
        XCTAssertNil(sync(&phone, &cup))
        XCTAssertEqual(phone.shown(stay: nil), ShownHome(point: second, owner: .group))
    }

    func testFirstMoveAfterUpdateMovesGroupHome() {
        var cup = Cup(id: "a", home: first)
        var mine = HomeBook(inherited: first)
        // Переставили сразу после обновления, до первого ответа сервера.
        mine.place(second)
        XCTAssertTrue(mine.reachesGroup(cup.home, in: cup.id))
        XCTAssertEqual(sync(&mine, &cup), .put(second))
        XCTAssertEqual(cup.home, second)
    }

    func testRemovedAfterUpdate() {
        var cup = Cup(id: "a", home: first)
        var mine = HomeBook(inherited: first)
        var other = HomeBook(inherited: first)
        sync(&other, &cup)
        mine.remove()
        XCTAssertEqual(sync(&mine, &cup), .clear)

        // Второй обновившийся телефон убранное не возвращает, но и своё место без спроса не теряет.
        XCTAssertNil(sync(&other, &cup))
        XCTAssertNil(cup.home)
        XCTAssertEqual(other.shown(stay: nil), ShownHome(point: first, owner: .mine))
        XCTAssertFalse(other.isShared(in: cup.id))
    }

    func testInheritedHomeWithoutGroupIsOwn() {
        var phone = HomeBook(inherited: first)
        phone.leaveGroup()
        XCTAssertEqual(phone.shown(stay: cabin), ShownHome(point: first, owner: .mine))
        var cup = Cup(id: "a")
        XCTAssertEqual(sync(&phone, &cup), .put(first))
    }

    // MARK: - Хранение

    func testBookSurvivesRestart() throws {
        var cup = Cup(id: "a", home: second)
        var mine = HomeBook()
        mine.place(first)
        sync(&mine, &cup)
        let saved = try JSONEncoder().encode(mine)
        XCTAssertEqual(try JSONDecoder().decode(HomeBook.self, from: saved), mine)
        XCTAssertEqual(mine.group, second)
    }

    func testBookReadsShortRecord() throws {
        let book = try JSONDecoder().decode(HomeBook.self, from: Data(#"{"own":{"lat":61.881,"lon":12.841}}"#.utf8))
        XCTAssertEqual(book.shown(stay: nil), ShownHome(point: first, owner: .mine))
        XCTAssertTrue(book.shared.isEmpty)
    }
}
