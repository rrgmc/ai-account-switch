import AccountSwitchCore
import Foundation

/// The invented accounts.
enum DemoData {
    static let standInBundleID = "com.rrgmc.ai-account-switch.link-target"
    /// Stands in for `claude`. A Debug build declares it.
    static let linkScheme = "ai-account-switch-test"

    static func appPath(_ name: String) -> String { "/Invented/\(name).app" }

    static func accounts(_ catalog: AppCatalog) -> [Account] {
        let claude = catalog.apps[0]
        func account(_ id: String, _ name: String) -> Account {
            Account(
                id: AccountID(id)!, name: name, app: claude.id,
                appFolder: "\(catalog.home)/Library/Application Support/Claude-\(name)",
                codeFolder: "\(catalog.home)/.claude-\(id)")
        }
        let personal = Account(
            id: AccountID("personal")!, name: "Personal", app: claude.id,
            appFolder: catalog.defaultAppFolder(of: claude), codeFolder: catalog.defaultCodeFolder(of: claude))
        return [personal, account("work", "Work"), account("client", "Client")]
    }

    static func write(to folder: URL, catalog: AppCatalog, target: URL?) throws {
        let accounts = accounts(catalog)
        // The accounts start anew, and the other settings stay, so that a restart can be tested.
        var settings = (try? SettingsFile(folder: folder).read()) ?? PrivateSettings()
        settings.appPaths = [:]
        for account in accounts {
            let name = account.id.text == "personal" ? "Claude" : "Claude \(account.name)"
            settings.appPaths[account.id.text] = target?.path ?? appPath(name)
        }
        try SettingsFile(folder: folder).write(settings)
        try AccountsFile(folder: folder).write(accounts)
    }
}

/// Runs invented accounts. It never touches another process.
@MainActor
final class InventedRuntime: AccountRuntime {
    var onChange: (() -> Void)?
    var onBrowserForward: ((Int32) -> Void)?
    private(set) var frontProcess: Int32?
    private var running: [ObservedProcess] = []
    private let catalog: AppCatalog
    // Real process IDs are positive.
    private var nextPID: Int32 = -1

    init(catalog: AppCatalog) {
        self.catalog = catalog
        for account in DemoData.accounts(catalog).prefix(2) {
            let name = account.id.text == "personal" ? "Claude" : "Claude \(account.name)"
            start(DemoData.appPath(name), LaunchSettings(account: account, app: catalog.apps[0], catalog: catalog))
        }
    }

    func processes() -> [ObservedProcess] { running }

    func open(_ appPath: String, app: SupportedApp, settings: LaunchSettings) async throws(DeliveryFailure) {
        try? await Task.sleep(for: .seconds(1))
        start(appPath, settings)
        onChange?()
    }

    func waitUntilReady(_ process: ProcessIdentity) async throws(DeliveryFailure) {
        try? await Task.sleep(for: .seconds(1))
    }

    func permission(for process: ProcessIdentity, ask: Bool) async -> ControlPermission { .granted }
    func send(_ link: RawLink, to process: ProcessIdentity) throws(DeliveryFailure) {}

    func bringForward(_ process: ProcessIdentity) {
        frontProcess = process.pid
        onChange?()
    }

    func quit(_ process: ProcessIdentity) {
        running.removeAll { $0.pid == process.pid }
        onChange?()
    }

    private func start(_ appPath: String, _ settings: LaunchSettings) {
        let details = ProcessDetails(
            identity: ProcessIdentity(pid: nextPID, started: 0), executable: "\(appPath)/Contents/MacOS/Claude",
            arguments: settings.arguments,
            environment: settings.environment.merging(["HOME": catalog.home]) { value, _ in value })
        running.append(ObservedProcess(app: catalog.apps[0].id, pid: nextPID, appPath: appPath, details: details))
        frontProcess = nextPID
        nextPID -= 1
    }
}

/// Plays the part of macOS that knows the default apps. It changes nothing outside our app.
@MainActor
final class InventedDefaultApps: DefaultAppSystem {
    var onAppStart: ((String) -> Void)?
    var onActivity: (() -> Void)?
    let ownApp = LinkApp(bundleID: "com.example.own", path: "/Invented/AI Account Switch.app")
    static let otherTool = LinkApp(bundleID: "com.example.tool", path: "/Invented/Other Tool.app")
    var current: LinkApp? = otherTool
    var refuses = false
    var isDeclared = true

    func canReceive(_ scheme: String) -> Bool { isDeclared }
    func defaultApp(for scheme: String) -> LinkApp? { current }
    func setDefaultApp(_ app: LinkApp, for scheme: String) async { if !refuses { current = app } }
    func app(at path: String) -> LinkApp? { path == Self.otherTool.path ? Self.otherTool : nil }
    func app(bundleID: String) -> LinkApp? { bundleID == Self.otherTool.bundleID ? Self.otherTool : nil }
    func wait(_ time: Duration) async { try? await Task.sleep(for: time) }
}
