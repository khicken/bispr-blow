// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BisprBlow",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "BisprBlow",
            path: "Sources/BisprBlow",
            resources: [.copy("Resources")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
