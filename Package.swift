// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Kite",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "KiteCore"),
        .executableTarget(name: "Kite", dependencies: ["KiteCore"]),
        .executableTarget(name: "KiteChecks", dependencies: ["KiteCore"], path: "Tests/KiteTests")
    ],
    swiftLanguageModes: [.v5]
)
