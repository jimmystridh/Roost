// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Roost",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "RoostCore", swiftSettings: [.swiftLanguageMode(.v5)], linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Roost", dependencies: ["RoostCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "RoostDemo", dependencies: ["RoostCore"], path: "demo", exclude: ["artwork.py", "bookmarks.json", "images"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "RoostCoreTests", dependencies: ["RoostCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
