import AccountSwitchCore
import AppKit
import CopyIcons

/// What differs between the real accounts and the demo. Only `live` knows the real apps and the real
/// data folder.
@MainActor
struct AppEnvironment {
    let catalog: AppCatalog
    let runtime: any AccountRuntime
    /// One for each app, by the app's ID. Each knows only the scheme of its app.
    let defaultApps: [String: any DefaultAppSystem]
    let copies: any CopyStore
    let loginItem: any LoginItem
    let terminals: any TerminalSystem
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
            catalog: catalog, runtime: runtime, defaultApps: systemDefaultApps(catalog),
            copies: AppCopies(catalog: catalog, setIcon: IconPainter.set(_:original:copy:)),
            loginItem: SystemLoginItem(), terminals: SystemTerminals(mayAskForPermission: true),
            folder: realFolder, isDemo: false)
    }

    private static func systemDefaultApps(_ catalog: AppCatalog) -> [String: any DefaultAppSystem] {
        Dictionary(uniqueKeysWithValues: catalog.apps.map { ($0.id, SystemDefaultApps(scheme: $0.scheme)) })
    }

    /// Without a target, no other process is involved. With targets, only the stand-ins are, and their
    /// copies are in the demo's own home folder. The demo's links have schemes of their own, so nothing
    /// here can reach the real links.
    static func demo(_ options: LaunchOptions.Demo) throws -> AppEnvironment {
        let home = options.folder.appending(path: "home", directoryHint: .isDirectory).path
        let runtime: any AccountRuntime
        var catalog: AppCatalog
        let copies: any CopyStore
        if !options.targets.isEmpty {
            catalog = AppCatalog(
                apps: try options.targets.map { target in
                    guard let id = Bundle(url: target)?.bundleIdentifier,
                          var app = DemoData.apps.first(where: { DemoData.standInBundleID(of: $0) == id })
                    else { throw Problem.notTheStandIn }
                    app.bundleID = id
                    app.originalPaths = [target.path]
                    return app
                }, home: home)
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
            catalog = AppCatalog(
                apps: DemoData.apps.map { app in
                    var app = app
                    app.bundleID = "com.example.invented.\(app.id)"
                    return app
                }, home: home)
            runtime = InventedRuntime(catalog: catalog)
            copies = InventedCopies()
        }
        if options.opensTerminals {
            // Real terminals run a program of the demo, which only writes down how it was started.
            let program = try DemoData.writeProgram(to: options.folder)
            catalog = AppCatalog(apps: catalog.apps.map { app in
                var app = app
                app.command = program.path
                return app
            }, home: home)
        }
        try DemoData.write(to: options.folder, catalog: catalog, isInvented: options.targets.isEmpty)
        let defaultApps = options.usesRealDefaultApp ? systemDefaultApps(catalog) : InventedDefaultApps.all(catalog)
        return AppEnvironment(
            catalog: catalog, runtime: runtime, defaultApps: defaultApps, copies: copies, loginItem: InventedLoginItem(),
            terminals: options.opensTerminals ? SystemTerminals(mayAskForPermission: false) : InventedTerminals(), folder: options.folder, isDemo: true)
    }
}
