// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Kite",
    platforms: [.macOS("26.0")],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.2")],
    targets: [
        .target(name: "KiteCore"),
        .executableTarget(name: "Kite", dependencies: ["KiteCore", .product(name: "Sparkle", package: "Sparkle")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "KiteChecks", dependencies: ["KiteCore"], path: "Tests/KiteTests")
    ],
    swiftLanguageModes: [.v5]
)
