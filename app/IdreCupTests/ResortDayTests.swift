import XCTest
#if canImport(IdreCupTrack)
@testable import IdreCupTrack
#endif

/// «Сегодня на курорте»: что показать в карточке, открыто ли место и когда откроется.
/// 19 января 2027 — вторник.
final class ResortDayTests: XCTestCase {
    private let tuesday = "2027-01-19"
    private let wednesday = "2027-01-20"

    private func at(_ clock: String, day: String = "2027-01-19") -> ResortClock {
        ResortClock(day: day, minute: ResortClock.minutes(clock))
    }

    private func event(_ id: String, _ start: String, _ end: String?) -> ResortEvent {
        ResortEvent(
            id: id, title: id, original: id, start: start, end: end, place: "Torget", map: nil,
            note: nil, price: nil, booking: nil, text: ""
        )
    }

    private func place(_ id: String, food: Bool = true, labels: [String] = []) -> ResortPlace {
        ResortPlace(id: id, name: id, group: food ? "food" : "other", place: "Torget", labels: labels, menu: nil)
    }

    private func open(_ id: String, _ opens: String?, _ closes: String?, note: String? = nil) -> ResortDay.Hours {
        ResortDay.Hours(id: id, opens: opens, closes: closes, note: note)
    }

    private func reply(_ places: [ResortPlace] = [], _ days: [ResortDay]) -> ResortDaysReply {
        ResortDaysReply(
            resort: ResortDaysReply.Resort(id: "idre-fjall", name: "Idre Fjäll"), source: "idrefjall.se",
            checkedAt: "2027-01-17", places: places, days: days
        )
    }

    private func book(_ tuesdayProgram: [ResortEvent], _ wednesdayProgram: [ResortEvent] = []) -> ResortDayBook {
        ResortDayBook(reply(days(tuesdayProgram, wednesdayProgram)))
    }

    private func reply(_ days: [ResortDay]) -> ResortDaysReply { reply([], days) }

    private func days(_ first: [ResortEvent], _ second: [ResortEvent]) -> [ResortDay] {
        [ResortDay(date: tuesday, program: first, hours: []), ResortDay(date: wednesday, program: second, hours: [])]
    }

    // MARK: - Время

    func testDates() {
        XCTAssertEqual(ResortClock.shift("2026-12-31", by: 1), "2027-01-01")
        XCTAssertEqual(ResortClock.shift("2027-03-27", by: 2), "2027-03-29", "перевод часов день не съедает")
        XCTAssertEqual(ResortClock.shift("2027-01-01", by: -1), "2026-12-31")
        XCTAssertEqual(ResortClock.weekday(tuesday), "вт")
        XCTAssertEqual(ResortClock.weekday("2027-01-24"), "вс")
        XCTAssertEqual(ResortClock.number("2027-01-04"), "4")
        XCTAssertEqual(ResortClock.short("09:30"), "9:30")
        XCTAssertEqual(ResortClock.short("17:00"), "17:00")
    }

    // MARK: - События

    func testEventState() {
        let disco = event("disco", "16:00", "17:00")
        XCTAssertEqual(disco.state(on: tuesday, at: at("15:59")), .upcoming)
        XCTAssertEqual(disco.state(on: tuesday, at: at("16:00")), .running)
        XCTAssertEqual(disco.state(on: tuesday, at: at("17:00")), .past)
        XCTAssertEqual(disco.state(on: wednesday, at: at("23:00")), .upcoming)
        XCTAssertEqual(disco.state(on: tuesday, at: at("08:00", day: wednesday)), .past)
    }

    /// Конца на сайте нет: событие идёт час. Ночной клуб идёт за полночь.
    func testEventWithoutEndAndAfterMidnight() {
        let race = event("race", "14:00", nil)
        XCTAssertEqual(race.state(on: tuesday, at: at("14:59")), .running)
        XCTAssertEqual(race.state(on: tuesday, at: at("15:00")), .past)
        let club = event("club", "22:00", "02:00")
        XCTAssertEqual(club.state(on: tuesday, at: at("21:00")), .upcoming)
        XCTAssertEqual(club.state(on: tuesday, at: at("23:59")), .running)
    }

    func testCardShowsWhatIsLeftToday() {
        let five = [
            event("a", "11:00", "12:00"), event("b", "13:30", "14:00"), event("c", "16:00", "17:00"),
            event("d", "17:00", "19:00"), event("e", "17:00", "19:00"),
        ]
        let days = book(five, [event("f", "14:00", nil)])
        XCTAssertEqual(days.card(at: at("09:41")), .today(Array(five.prefix(3)), more: 2))
        XCTAssertEqual(days.card(at: at("16:15")), .today(Array(five.suffix(3)), more: 0), "идущее остаётся")
        XCTAssertEqual(days.card(at: at("19:10")), .tomorrow([event("f", "14:00", nil)], more: 0))
    }

    func testCardWithoutEvents() {
        XCTAssertEqual(book([]).card(at: at("10:00")), .quiet)
        XCTAssertNil(book([]).card(at: at("10:00", day: "2027-07-01")), "данных на эти дни нет — нет и карточки")
        // Накануне сезона: сегодня пусто, завтра первый день.
        let eve = book([event("a", "11:00", "12:00")])
        XCTAssertEqual(eve.card(at: at("20:00", day: "2027-01-18")), .tomorrow([event("a", "11:00", "12:00")], more: 0))
    }

    func testSoonIsLessThanAnHourAway() {
        let days = book([event("a", "16:00", "17:00"), event("b", "17:00", "19:00"), event("c", "17:00", "19:00")])
        XCTAssertEqual(days.soon(at: at("16:15"))?.event.id, "b")
        XCTAssertEqual(days.soon(at: at("16:15"))?.minutes, 45)
        XCTAssertNil(days.soon(at: at("15:00")), "ровно час — ещё рано")
        XCTAssertEqual(days.soon(at: at("15:01"))?.minutes, 59)
        XCTAssertNil(days.soon(at: at("17:00")), "уже началось")
    }

    // MARK: - Часы

    private var hoursBook: ResortDayBook {
        let places = [
            place("closed"), place("late"), place("cafe", labels: ["Utsikten"]), place("evening"),
            place("train", food: false), place("shut"),
        ]
        func day(_ date: String, late: String?) -> ResortDay {
            ResortDay(date: date, program: [], hours: [
                open("closed", "09:00", "12:00"), open("late", late, nil), open("cafe", "09:30", "17:30"),
                open("evening", "15:00", "23:00"), open("train", "08:30", "19:00", note: "перерыв 13:00–13:30"),
                open("shut", nil, nil),
            ])
        }
        return ResortDayBook(reply(places, [day(tuesday, late: "17:00"), day(wednesday, late: nil), day("2027-01-21", late: "17:00")]))
    }

    func testHoursToday() {
        let lines = hoursBook.hours(food: true, on: tuesday, at: at("12:40"))
        XCTAssertEqual(lines.map(\.id), ["cafe", "evening", "late", "closed", "shut"], "открытые, по времени открытия, закрытые")
        XCTAssertEqual(lines.map(\.main), ["до 17:30", "с 15:00", "с 17:00", "закрыто", "закрыто"])
        XCTAssertEqual(lines.map(\.second), ["с 9:30", "до 23:00", "до позднего", "завтра с 9:00", nil])
        XCTAssertEqual(lines.map(\.span), ["9:30–17:30", "15:00–23:00", "с 17:00 до позднего", nil, nil])
        XCTAssertEqual(lines.map(\.status), ["открыто до 17:30", "откроется в 15:00", "откроется в 17:00", "закрыто", "закрыто"])
    }

    func testHoursNoteAndLateEvening() {
        let train = hoursBook.hours(food: false, on: tuesday, at: at("12:40"))
        XCTAssertEqual(train.first?.note, "перерыв 13:00–13:30")
        XCTAssertEqual(train.first?.second, "с 8:30", "примечание часов не заменяет")
        let late = hoursBook.hours(food: true, on: tuesday, at: at("23:30"))
        XCTAssertEqual(late.first?.main, "до позднего", "конец не указан — открыто до конца дня")
        XCTAssertEqual(late.map(\.id), ["late", "closed", "cafe", "evening", "shut"])
    }

    /// Про другой день «открыто» не говорим.
    func testHoursAnotherDay() {
        let lines = hoursBook.hours(food: true, on: wednesday, at: at("12:40"))
        XCTAssertEqual(lines.map(\.id), ["closed", "cafe", "evening", "late", "shut"])
        XCTAssertEqual(lines.map(\.state), [.later, .later, .later, .closed, .closed])
        XCTAssertEqual(lines.first?.main, "с 9:00")
        XCTAssertEqual(lines.first?.second, "до 12:00")
        XCTAssertNil(lines[3].second)
    }

    /// Закрыто: когда откроется, если это известно.
    func testReopening() {
        XCTAssertEqual(hoursBook.hours(place: "late", at: at("12:00", day: wednesday))?.second, "завтра с 17:00")
        XCTAssertNil(hoursBook.hours(place: "cafe", at: at("20:00", day: "2027-01-21"))?.second, "что в пятницу, неизвестно")

        // Закрыто и сегодня, и завтра: называем день недели.
        func day(_ date: String, _ opens: String?) -> ResortDay {
            ResortDay(date: date, program: [], hours: [open("pub", opens, nil)])
        }
        let pub = ResortDayBook(reply([place("pub")], [day(tuesday, nil), day(wednesday, nil), day("2027-01-21", "17:00")]))
        XCTAssertEqual(pub.hours(place: "pub", at: at("12:00"))?.second, "чт с 17:00")
    }

    func testHoursForMapLabel() {
        XCTAssertEqual(hoursBook.hours(label: "Utsikten", at: at("10:00"))?.place.id, "cafe")
        XCTAssertNil(hoursBook.hours(label: "Парковка", at: at("10:00")))
        XCTAssertNil(hoursBook.hours(label: "Utsikten", at: at("10:00", day: "2027-02-10")), "дня в книге нет")
    }

    // MARK: - Книга

    func testBookKeepsBothPieces() {
        var days = book([event("a", "11:00", nil)])
        let trip = ResortDay(date: "2027-02-15", program: [event("b", "14:00", nil)], hours: [])
        days.take(reply([trip]), from: "2027-02-15", count: 8)
        XCTAssertTrue(days.has(tuesday), "дни поездки не вытесняют ближайшие")
        XCTAssertEqual(days.week(from: "2027-02-15"), ["2027-02-15"])
        XCTAssertEqual(days.week(from: tuesday), [tuesday, wednesday], "дней без данных в полоске нет")

        days.take(reply([ResortDay(date: wednesday, program: [], hours: [])]), from: wednesday, count: 8)
        days.forget(before: wednesday)
        XCTAssertFalse(days.has(tuesday))
        XCTAssertTrue(days.has("2027-02-15"))

        // Курорт закрылся: дней из промежутка в ответе нет — на телефоне их тоже больше нет.
        days.take(reply([]), from: "2027-02-14", count: 8)
        XCTAssertFalse(days.has("2027-02-15"))
    }

    func testBookSurvivesRestart() throws {
        let data = try JSONEncoder().encode(hoursBook)
        XCTAssertEqual(try JSONDecoder().decode(ResortDayBook.self, from: data), hoursBook)
    }

    // MARK: - Помощь

    func testCabinHelp() {
        XCTAssertEqual(ResortHelp.cabin(minute: 14 * 60).caption, "Stugservice 0253-413 14 · до 21:00")
        XCTAssertEqual(ResortHelp.cabin(minute: 12 * 60 + 30).caption, "Stugservice 0253-413 14 · обед до 13:00")
        for minute in [21 * 60, 23 * 60, 3 * 60, 8 * 60 - 1] {
            XCTAssertEqual(ResortHelp.cabin(minute: minute).phone.number, "+46705321963")
        }
        XCTAssertEqual(ResortHelp.coordinates(lat: 61.89062, lon: 12.85457), "61,8906 · 12,8546")
    }
}
