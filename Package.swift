// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MoonClean",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MoonClean", targets: ["MoonClean"]),
        .executable(name: "MoonCleanReport", targets: ["MoonCleanReport"]),
        .executable(name: "MoonCleanAudit", targets: ["MoonCleanAudit"])
    ],
    targets: [
        .target(name: "TemperatureBridge", linkerSettings: [.linkedFramework("IOKit")]),
        .target(name: "CleanCore", dependencies: ["TemperatureBridge"]),
        .executableTarget(name: "MoonClean", dependencies: ["CleanCore"]),
        .executableTarget(name: "MoonCleanReport", dependencies: ["CleanCore"]),
        .executableTarget(name: "MoonCleanAudit", dependencies: ["CleanCore"]),
        .testTarget(name: "CleanCoreTests", dependencies: ["CleanCore"])
    ],
    swiftLanguageModes: [.v5]
)
