import AccountSwitchCore
import AppKit
import CopyIcons

/// What differs between the real accounts and the demo. Only `live` knows the real apps and the real
/// data folder.
@MainActor
struct AppEnvironment {
    let catalog: AppCatalog
    let runtime: any AccountRuntime
    let defaultApps: any DefaultAppSystem
    let copies: any CopyStore
    let loginItem: any LoginItem
    /// Holds `accounts.json` and `settings.json`.
    let folder: URL
    let isDemo: Bool

    enum Problem: Error {
        case notTheStandIn
    }

    static var realFolder: URL {
        URL.applicationSupportDirectory.appending(path: "AI Account Switch", directoryHint: .isDirectory)
    }

    static func live() -> AppEnvironment {
        let catalog = AppCatalog(home: FileManager.default.homeDirectoryForCurrentUser.path)
        let runtime = SystemRuntime(
            catalog: catalog, readiness: LaunchThenSettle(settleTime: .seconds(3)), mayAskForPermission: true)
        return AppEnvironment(
            catalog: catalog, runtime: runtime, defaultApps: SystemDefaultApps(scheme: SupportedApp.claude.scheme),
            copies: AppCopies(catalog: catalog, setIcon: IconPainter.set(_:original:copy:)),
            loginItem: SystemLoginItem(), folder: realFolder, isDemo: false)
    }

    /// Without a target, no other process is involved. With a target, only the stand-in is, and its
    /// copies are in the demo's own home folder. The demo's links have a scheme of their own, so nothing here can reach the real links.
    static func demo(_ options: LaunchOptions.Demo) throws -> AppEnvironment {
        let home = options.folder.appending(path: "home", directoryHint: .isDirectory).path
        var app = SupportedApp.claude
        app.scheme = DemoData.linkScheme
        let runtime: any AccountRuntime
        let catalog: AppCatalog
        let copies: any CopyStore
        if let target = options.target {
            guard Bundle(url: target)?.bundleIdentifier == DemoData.standInBundleID else {
                throw Problem.notTheStandIn
            }
            app.bundleID = DemoData.standInBundleID
            app.originalPaths = [target.path]
            catalog = AppCatalog(apps: [app], home: home)
            runtime = SystemRuntime(
                catalog: catalog, readiness: LaunchThenSettle(settleTime: .milliseconds(500)),
                mayAskForPermission: false)
            // The copies are in the demo's home folder, and its Trash is there too.
            let trash = options.folder.appending(path: "Trash", directoryHint: .isDirectory)
            copies = AppCopies(catalog: catalog, setIcon: IconPainter.set(_:original:copy:), trash: { url in
                try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
                try FileManager.default.moveItem(
                    at: url, to: trash.appending(path: "\(UUID().uuidString) \(url.lastPathComponent)"))
            })
        } else {
            app.bundleID = "com.example.invented"
            app.originalPaths = [DemoData.appPath("Claude")]
            catalog = AppCatalog(apps: [app], home: home)
            runtime = InventedRuntime(catalog: catalog)
            copies = InventedCopies()
        }
        try DemoData.write(to: options.folder, catalog: catalog, target: options.target)
        let defaultApps: any DefaultAppSystem = options.usesRealDefaultApp
            ? SystemDefaultApps(scheme: DemoData.linkScheme) : InventedDefaultApps()
        return AppEnvironment(
            catalog: catalog, runtime: runtime, defaultApps: defaultApps, copies: copies, loginItem: InventedLoginItem(),
            folder: options.folder, isDemo: true)
    }
}
