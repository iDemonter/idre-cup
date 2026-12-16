import Foundation

// Прогоняет трек из файла через разбор приложения и печатает участки: их сверяет compare.mjs.
// Собирается вместе с app/IdreCup/TrackAnalyzer.swift и TrackPoint.swift.
let text = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let points = text.split(separator: "\n").compactMap { TrackPoint(line: $0) }
let stats = TrackAnalyzer.analyze(points)
print("total,\(stats.runs),\(stats.vertical),\(stats.topSpeed),\(stats.totalDistance),\(stats.movingTime)")
for segment in stats.segments {
    let start = segment.start.timeIntervalSince1970
    let end = segment.end.timeIntervalSince1970
    print("\(segment.kind == .run ? "run" : "lift"),\(start),\(end),\(segment.vertical),\(segment.distance),\(segment.topSpeed)")
}
