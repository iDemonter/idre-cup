import Foundation
#if canImport(IdreCupTrack)
@testable import IdreCupTrack
#endif

/// Выдуманный день: точка в секунду, место и высота считаются из скорости. Настоящих треков и мест здесь нет.
struct FakeDay {
    static let start = Date(timeIntervalSince1970: 1_798_970_400)

    private(set) var points: [TrackPoint] = []
    var time: Date
    private var north = 0.0
    private var height = 800.0

    init(from time: Date = FakeDay.start) {
        self.time = time
    }

    /// Спуск: 10 м/с, вниз 2 м/с.
    mutating func run(_ seconds: Int = 150) { move(seconds, speed: 10, climb: -2) }

    /// Подъёмник: 5 м/с, вверх 1 м/с.
    mutating func lift(_ seconds: Int = 300) { move(seconds, speed: 5, climb: 1) }

    mutating func stand(_ seconds: Int) { move(seconds, speed: 0, climb: 0) }

    mutating func move(_ seconds: Int, speed: Double, climb: Double) {
        for _ in 0..<seconds {
            north += climb < 0 ? -speed : speed
            height += climb
            add(speed: speed)
        }
    }

    /// Домик: место и высота плавают, скорость неизвестна.
    mutating func indoors(_ seconds: Int) {
        for second in 0..<seconds {
            let wave = Double(second)
            add(speed: -1, north: 15 * sin(wave / 40), height: 14 * sin(wave / 240), accuracy: 35)
        }
    }

    /// Точек нет, а человек едет дальше.
    mutating func silence(_ seconds: Int, speed: Double = 0, climb: Double = 0) {
        north += (climb < 0 ? -speed : speed) * Double(seconds)
        height += climb * Double(seconds)
        time = time.addingTimeInterval(Double(seconds))
    }

    /// Скачок GPS: одна точка в стороне и с безумной скоростью.
    mutating func jump(meters: Double) { add(speed: 70, north: meters) }

    mutating func lap() {
        lift()
        stand(20)
        run()
        stand(40)
    }

    private mutating func add(speed: Double, north offset: Double = 0, height shift: Double = 0, accuracy: Double = 5) {
        time = time.addingTimeInterval(1)
        points.append(TrackPoint(time: time, latitude: 60 + (north + offset) / 111_320, longitude: 10, altitude: height + shift, speed: speed, accuracy: accuracy))
    }

    static func laps(_ count: Int, from time: Date = FakeDay.start) -> FakeDay {
        var day = FakeDay(from: time)
        for _ in 0..<count { day.lap() }
        return day
    }
}

/// Своя папка на каждый тест.
func freshFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("idrecup-\(UUID().uuidString)", isDirectory: true)
}

/// Свои настройки на каждый тест.
func emptyDefaults() -> UserDefaults {
    UserDefaults(suiteName: "idrecup-\(UUID().uuidString)")!
}
