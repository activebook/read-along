// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "readalong",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ReadAlong", targets: ["ReadAlong"]),
        .executable(name: "readalong-cli", targets: ["ReadAlongCLI"]),
        .library(name: "ReadAlongCore", targets: ["ReadAlongCore"]),
    ],
    targets: [
        .target(
            name: "ReadAlongCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "ReadAlong",
            dependencies: ["ReadAlongCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "ReadAlongCLI",
            dependencies: ["ReadAlongCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "ReadAlongCoreTests",
            dependencies: ["ReadAlongCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
