// swift-tools-version: 6.0
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let hasRuntime = FileManager.default.fileExists(atPath: root.appendingPathComponent("Runtime/FAIsh.xcframework").path)
let hasResources = FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources/FrontierCodex/Resources/Runtime").path)

let package = Package(
    name: "FrontierMobile",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "FrontierCore", targets: ["FrontierCore"]),
        .library(name: "FrontierCodex", targets: ["FrontierCodex"]),
        .library(name: "FrontierUI", targets: ["FrontierUI"])
    ],
    dependencies: [.package(path: "../shared/FrontierRichText")],
    targets: [
        .target(name: "FrontierCore"),
        hasRuntime ? .binaryTarget(name: "FAIsh", path: "Runtime/FAIsh.xcframework") : .target(name: "FAIsh", path: "Runtime/Unavailable", publicHeadersPath: "include"),
        .target(name: "FrontierCodex", dependencies: ["FrontierCore", "FAIsh"], resources: hasResources ? [.copy("Resources/Runtime")] : [], swiftSettings: hasResources ? [.define("FA_CODEX_RESOURCES")] : [], linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "FrontierUI", dependencies: ["FrontierCore", "FrontierCodex", .product(name: "FrontierRichText", package: "FrontierRichText")]),
        .executableTarget(name: "FrontierCoreChecks", dependencies: ["FrontierCore"], path: "Tests/FrontierCoreChecks"),
        .executableTarget(name: "FrontierCodexChecks", dependencies: ["FrontierCore", "FrontierCodex"], path: "Tests/FrontierCodexChecks"),
        .executableTarget(name: "FrontierSettingsChecks", dependencies: ["FrontierUI", "FrontierCore"], path: "Tests/FrontierSettingsChecks"),
        .executableTarget(name: "NativePreview", dependencies: ["FrontierUI", "FrontierCore"], path: "Tools/NativePreview")
    ]
)
