// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "FrontierRichText", platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "FrontierRichText", targets: ["FrontierRichText"])],
    dependencies: [.package(url: "https://github.com/mgriebling/SwiftMath.git", exact: "1.7.3")],
    targets: [
        .target(name: "FrontierRichText", dependencies: [.product(name: "SwiftMath", package: "SwiftMath")], resources: [.copy("Notices")]),
        .executableTarget(name: "RichTextChecks", dependencies: ["FrontierRichText"])
    ]
)
