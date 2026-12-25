// swift-tools-version: 5.10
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
    targets: [
        .target(
            name: "SmartWisprCore",
            path: "Sources/SmartWisprCore"
        ),
        .executableTarget(
            name: "SmartWisprApp",
            dependencies: ["SmartWisprCore"],
            path: "Sources/SmartWisprApp"
        ),
        .testTarget(
            name: "SmartWisprTests",
            dependencies: ["SmartWisprCore"],
            path: "Tests/SmartWisprTests"
        )
    ]
)
