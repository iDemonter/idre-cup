#if canImport(CoreLocation)
import CoreLocation
#endif
import Foundation

/// Одна точка трека: то, что приходит от GPS раз в секунду.
struct TrackPoint: Equatable {
    let time: Date
    let latitude: Double
    let longitude: Double
    /// Высота над уровнем моря, м.
    let altitude: Double
    /// Скорость по GPS, м/с. Меньше нуля: телефон её не знает.
    let speed: Double
    /// Точность по горизонтали, м.
    let accuracy: Double

    init(time: Date, latitude: Double, longitude: Double, altitude: Double, speed: Double, accuracy: Double) {
        self.time = time
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.speed = speed
        self.accuracy = accuracy
    }

    /// Расстояние по земле до другой точки, м.
    func meters(to other: TrackPoint) -> Double {
        let north = (other.latitude - latitude) * 111_320
        let east = (other.longitude - longitude) * 111_320 * cos(latitude * .pi / 180)
        return (north * north + east * east).squareRoot()
    }

    // MARK: - Строка файла

    /// Время (секунды с 1970), широта, долгота, высота, скорость, точность.
    var line: String {
        String(format: "%.3f,%.6f,%.6f,%.1f,%.2f,%.1f", time.timeIntervalSince1970, latitude, longitude, altitude, speed, accuracy)
    }

    init?(line: Substring) {
        let parts = line.split(separator: ",")
        guard
            parts.count == 6,
            let seconds = Double(parts[0]),
            let latitude = Double(parts[1]),
            let longitude = Double(parts[2]),
            let altitude = Double(parts[3]),
            let speed = Double(parts[4]),
            let accuracy = Double(parts[5])
        else {
            return nil
        }
        // Испорченная строка: такое число уронило бы отправку на сервер.
        guard [seconds, latitude, longitude, altitude, speed, accuracy].allSatisfy(\.isFinite),
              seconds > 0, abs(latitude) <= 90, abs(longitude) <= 180
        else {
            return nil
        }
        self.init(time: Date(timeIntervalSince1970: seconds), latitude: latitude, longitude: longitude, altitude: altitude, speed: speed, accuracy: accuracy)
    }
}

#if canImport(CoreLocation)
extension TrackPoint {
    init(_ location: CLLocation) {
        self.init(
            // До миллисекунд, как в файле: иначе после перезапуска последняя точка ушла бы на сервер ещё раз.
            time: Date(timeIntervalSince1970: (location.timestamp.timeIntervalSince1970 * 1_000).rounded() / 1_000),
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            // Без высоты (в помещении, по Wi-Fi) телефон отдаёт любое число: 0 значит «неизвестна», разбор возьмёт последнюю.
            altitude: location.verticalAccuracy > 0 ? location.altitude : 0,
            speed: location.speed,
            accuracy: location.horizontalAccuracy
        )
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
#endif
