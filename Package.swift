// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SmartWispr",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SmartWisprCore", targets: ["SmartWisprCore"]),
        .executable(name: "SmartWispr", targets: ["SmartWisprApp"])
    ],
    dependencies: [
        // Opt out of TTS, Diarizer and NeMo text normalization so only fast ANE ASR compiles.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: [])
    ],
    targets: [
        .target(
            name: "SmartWisprCore",
            path: "Sources/SmartWisprCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "SmartWisprApp",
            dependencies: [
                "SmartWisprCore",
                .product(name: "FluidAudio", package: "FluidAudio")
            ],
            path: "Sources/SmartWisprApp",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SmartWisprTests",
            dependencies: ["SmartWisprCore"],
            path: "Tests/SmartWisprTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
