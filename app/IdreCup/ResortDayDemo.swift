import Foundation

/// День курорта для снимков экрана, без сервера: `-resortDemo 09:41` — вторник 19 января, и на часах столько времени.
/// `-resortSheet program|hours|help` открывает лист дня, `-resortEvent bob-evening` раскрывает в нём событие.
/// Программа и часы — как в макетах (Figma, раздел 21). Разбираются так же, как ответ сервера.
enum ResortDayDemo {
    static let clock = UserDefaults.standard.string(forKey: "resortDemo").map {
        ResortClock(day: "2027-01-19", minute: ResortClock.minutes($0))
    }
    static let sheet = clock == nil ? nil : UserDefaults.standard.string(forKey: "resortSheet")
    static let event = UserDefaults.standard.string(forKey: "resortEvent")
    /// «Вы здесь» в «Помощи»: в симуляторе геопозиции нет. Точка на трассе 39 Glidaren.
    static let here: (lat: Double, lon: Double)? = clock == nil ? nil : (61.8906, 12.8546)

    static let book: ResortDayBook? = clock == nil ? nil : decode()

    static func decode() -> ResortDayBook? {
        (try? JSONDecoder().decode(ResortDaysReply.self, from: Data(json.utf8))).map { ResortDayBook($0) }
    }

    private static let booking = "https://www.idrefjall.se/boka/search/aktiviteter-1004"

    private static let json = """
    {
      "resort": { "id": "idre-fjall", "name": "Idre Fjäll" }, "source": "idrefjall.se", "checkedAt": "2027-01-17",
      "places": [
        { "id": "understallet", "name": "Understället", "group": "food", "place": "Torget", "labels": ["Understället"], "menu": "https://www.idrefjall.se" },
        { "id": "charlies", "name": "Charlies", "group": "food", "place": "середина Västbacken", "labels": ["Charlies"], "menu": "https://charliesidre.se/menyer/lunchmeny/" },
        { "id": "utsikten", "name": "Utsikten", "group": "food", "place": "на вершине", "labels": ["Restaurang Utsikten"], "menu": "https://www.idrefjall.se" },
        { "id": "storroset", "name": "Störröset", "group": "food", "place": "у Askes skidområde", "labels": [], "menu": "https://www.idrefjall.se" },
        { "id": "vildmarksnastet", "name": "Vildmarksnästet", "group": "food", "place": "у Askes lekplats", "labels": ["Vildmarksnästet"], "menu": "https://vildmarksnastet.se/meny" },
        { "id": "lilla-vildt", "name": "Lilla Vildt", "group": "food", "place": "Torget", "labels": ["Lilla Vildt"], "menu": "https://www.lillavildt.se/meny/" },
        { "id": "rental-torget", "name": "Прокат", "group": "other", "place": "Torget", "labels": [], "menu": null },
        { "id": "train", "name": "Fjälltåget", "group": "other", "place": "бесплатный поезд", "labels": [], "menu": null },
        { "id": "activity-center", "name": "Aktivitetscenter", "group": "other", "place": "между Torget и PW Hotel", "labels": ["Sporthall"], "menu": null },
        { "id": "reception", "name": "Ресепшен", "group": "other", "place": "Torget", "labels": ["Idre Fjäll reception"], "menu": null }
      ],
      "days": [\((18...25).map(day).joined(separator: ","))]
    }
    """

    private static func day(_ number: Int) -> String {
        let program = number == 19 ? tuesday : number == 20 ? wednesday : ""
        return #"{ "date": "2027-01-\#(number)", "program": [\#(program)], "hours": [\#(hours)] }"#
    }

    private static let clocks: [(id: String, opens: String, closes: String?)] = [
        ("understallet", "11:00", "21:00"), ("charlies", "11:00", "18:00"), ("utsikten", "09:30", "17:30"),
        ("storroset", "10:00", "17:30"), ("vildmarksnastet", "11:00", "17:00"), ("lilla-vildt", "17:00", nil),
        ("rental-torget", "08:30", "18:00"), ("train", "08:30", "19:00"), ("activity-center", "10:00", "21:30"),
        ("reception", "08:00", "17:00"),
    ]

    private static let hours = clocks.map { place in
        let closes = place.closes.map { #""\#($0)""# } ?? "null"
        let note = place.id == "train" ? #""перерыв 13:00–13:30""# : "null"
        return #"{ "id": "\#(place.id)", "opens": "\#(place.opens)", "closes": \#(closes), "note": \#(note) }"#
    }.joined(separator: ",")

    private static let tuesday = """
    { "id": "aske-home", "title": "В гости к Aske", "original": "Åk hem till Aske", "start": "11:00", "end": "12:00",
      "place": "Askes lekplats", "map": "Askes Lekplats", "note": "4–12 лет", "price": "150 кр", "booking": "\(booking)",
      "text": "Дети едут домой к Aske в санях за снегоходом, с ними гид. Без родителей. Нужен свой шлем." },
    { "id": "aske-meet", "title": "Встреча с Aske", "original": "Träffa Aske", "start": "13:30", "end": "14:00",
      "place": "Askes lekplats", "map": "Askes Lekplats", "note": null, "price": "бесплатно", "booking": null,
      "text": "Aske — талисман курорта. Приходите без записи." },
    { "id": "aske-disco", "title": "Дискотека на лыжах", "original": "Askes skiddisco", "start": "16:00", "end": "17:00",
      "place": "верх Västsexan", "map": null, "note": "5–12 лет", "price": "270 кр", "booking": "\(booking)",
      "text": "Все вместе спускаются по Blåbärslingan с музыкой, огнями и светящимися палочками." },
    { "id": "bob-evening", "title": "Вечер на снегокатах", "original": "Bobkväll", "start": "17:00", "end": "19:00",
      "place": "Barnområde Syd", "map": "Skicenter Syd", "note": null, "price": "150 кр", "booking": "\(booking)",
      "text": "Музыка на склоне, подъёмник работает. Снегокаты дают на месте, одни на несколько человек, можно взять свои. Шлем обязателен." },
    { "id": "snowshoes", "title": "Снегоступы с гидом", "original": "Snöskor berättarvandring", "start": "17:00", "end": "19:00",
      "place": "Västtransporten", "map": null, "note": "с 12 лет", "price": "775 кр", "booking": "\(booking)",
      "text": "Вечерняя прогулка с налобными фонарями и рассказами гида. По пути привал у костра, перекус возьмите с собой." }
    """

    private static let wednesday = """
    { "id": "vasalopp", "title": "Детский Васалоппет", "original": "Barnens Vasalopp", "start": "14:00", "end": null,
      "place": "Skidstadion", "map": null, "note": "беговые лыжи", "price": "150 кр", "booking": "\(booking)",
      "text": "Гонка вокруг стадиона, Aske болеет за всех. После финиша диплом и черничный суп." },
    { "id": "kids-afterski", "title": "Детский afterski", "original": "Barnens Afterski", "start": "15:30", "end": "16:00",
      "place": "Torget", "map": "Idre Fjäll reception", "note": null, "price": "бесплатно", "booking": null,
      "text": "Из зимнего расписания Aske. Приходите без записи." }
    """
}
