import AccountSwitchCore
import AppKit

/// What differs between the real accounts and the demo. Only `live` knows the real apps and the real
/// data folder.
@MainActor
struct AppEnvironment {
    let catalog: AppCatalog
    let runtime: any AccountRuntime
    let defaultApps: any DefaultAppSystem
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
            folder: realFolder, isDemo: false)
    }

    /// Without a target, no other process is involved. With a target, only the stand-in is. The
    /// demo's links have a scheme of their own, so nothing here can reach the real links.
    static func demo(_ options: LaunchOptions.Demo) throws -> AppEnvironment {
        let home = options.folder.appending(path: "home", directoryHint: .isDirectory).path
        var app = SupportedApp.claude
        app.scheme = DemoData.linkScheme
        let runtime: any AccountRuntime
        let catalog: AppCatalog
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
        } else {
            app.bundleID = "com.example.invented"
            app.originalPaths = [DemoData.appPath("Claude")]
            catalog = AppCatalog(apps: [app], home: home)
            runtime = InventedRuntime(catalog: catalog)
        }
        try DemoData.write(to: options.folder, catalog: catalog, target: options.target)
        let defaultApps: any DefaultAppSystem = options.usesRealDefaultApp
            ? SystemDefaultApps(scheme: DemoData.linkScheme) : InventedDefaultApps()
        return AppEnvironment(
            catalog: catalog, runtime: runtime, defaultApps: defaultApps, folder: options.folder, isDemo: true)
    }
}
