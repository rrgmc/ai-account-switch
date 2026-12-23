// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AccountSwitchCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AccountSwitchCore", targets: ["AccountSwitchCore"]),
        .library(name: "CopyIcons", targets: ["CopyIcons"]),
    ],
    targets: [
        .target(name: "AccountSwitchCore"),
        // Needs AppKit. It is here and not in the app, so that `swift test` covers it.
        .target(name: "CopyIcons", dependencies: ["AccountSwitchCore"]),
        .testTarget(name: "AccountSwitchCoreTests", dependencies: ["AccountSwitchCore", "CopyIcons"]),
    ]
)
