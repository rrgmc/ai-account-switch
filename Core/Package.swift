// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AccountSwitchCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AccountSwitchCore", targets: ["AccountSwitchCore"]),
    ],
    targets: [
        .target(name: "AccountSwitchCore"),
        .testTarget(name: "AccountSwitchCoreTests", dependencies: ["AccountSwitchCore"]),
    ]
)
