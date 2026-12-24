// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AccountSwitchCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AccountSwitchCore", targets: ["AccountSwitchCore"]),
        .library(name: "CopyIcons", targets: ["CopyIcons"]),
    ],
    dependencies: [
        .package(url: "https://github.com/RangelReale/personal-ai-shared", exact: "0.4.0"),
    ],
    targets: [
        .target(
            name: "AccountSwitchCore",
            dependencies: [.product(name: "UpdateCheck", package: "personal-ai-shared")]),
        // Needs AppKit. It is here and not in the app, so that `swift test` covers it.
        .target(name: "CopyIcons", dependencies: ["AccountSwitchCore"]),
        .testTarget(name: "AccountSwitchCoreTests", dependencies: ["AccountSwitchCore", "CopyIcons"]),
    ]
)
