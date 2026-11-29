// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FrontierAgentApp",
    // macOS 14 is the floor: it is what @Observable requires, and it keeps
    // NavigationSplitView's column-visibility binding available without
    // availability guards on every view.
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../shared/FrontierRichText")],
    targets: [
        // Everything testable lives here. An executable target cannot be
        // imported by a test target without fighting @main, so the app is a
        // thin shell over this library.
        .target(
            name: "FrontierAgentCore",
            dependencies: [.product(name: "FrontierRichText", package: "FrontierRichText")],
            path: "Sources/FrontierAgentCore"
        ),
        // The app entry point. Assembled into a bundle by Scripts/bundle.sh —
        // there is no Xcode on this machine, so no xcodebuild and no automatic
        // Info.plist or icon handling.
        .executableTarget(
            name: "FrontierAgentApp",
            dependencies: ["FrontierAgentCore"],
            path: "Sources/FrontierAgentApp"
        ),
        // Draws the app icon with CoreGraphics and writes a full .iconset.
        // A separate target so `swift run IconGen` is reproducible and the icon
        // is never a checked-in binary nobody can regenerate.
        .executableTarget(
            name: "IconGen",
            path: "Sources/IconGen"
        ),
        // Tests are an executable, not a `.testTarget`.
        //
        // Both XCTest and swift-testing ship with Xcode, and this machine has
        // Command Line Tools only — `import XCTest` does not resolve, so
        // `swift test` cannot work here at all. A plain executable with a small
        // assertion harness gives real coverage and a real exit code, and it
        // runs anywhere Swift does.
        //
        // Run with: swift run FrontierAgentCoreTests
        .executableTarget(
            name: "FrontierAgentCoreTests",
            dependencies: ["FrontierAgentCore"],
            path: "Tests/FrontierAgentCoreTests"
        ),
    ]
)
