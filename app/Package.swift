// swift-tools-version:6.0
// Запись и разбор трека, день курорта, правила жилья на карте и память задания дня без iPhone и Mac: те же файлы, что в приложении, и те же тесты.
//   docker run --rm -v "<репозиторий>/app:/app" -w /app swift:6.1 swift test --scratch-path /tmp/build
// Приложение собирается не отсюда, а из project.yml.
import PackageDescription

let package = Package(
    name: "IdreCupTrack",
    targets: [
        .target(
            name: "IdreCupTrack",
            path: "IdreCup",
            sources: [
                "TrackAnalyzer.swift", "TrackPoint.swift", "TrackStore.swift", "TrackRecorder.swift",
                "ResortDay.swift", "HomeBook.swift", "MapLabels.swift", "MissionMemory.swift",
            ]
        ),
        .testTarget(name: "IdreCupTests", dependencies: ["IdreCupTrack"], path: "IdreCupTests"),
    ],
    swiftLanguageModes: [.v5]
)
