import AccountSwitchCore
import Foundation

/// The invented accounts.
enum DemoData {
    static let standInBundleID = "com.rrgmc.ai-account-switch.link-target"
    /// Stands in for `claude`. A Debug build declares it.
    static let linkScheme = "ai-account-switch-test"

    static func appPath(_ name: String) -> String { "/Invented/\(name).app" }

    /// "Work" has a copy of ours, and "Client" is opened from another tool's copy.
    static let workCopy = InventedCopies.folder + "/Claude Work.app"

    static func appPath(of account: Account) -> String {
        switch account.id.text {
        case "personal": appPath("Claude")
        case "work": workCopy
        default: appPath("Other Tool/Claude \(account.name)")
        }
    }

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
        for account in accounts { settings.appPaths[account.id.text] = target?.path ?? appPath(of: account) }
        if target == nil {
            let work = AccountID("work")!
            let icon = CopyIcon(color: settings.colors[work.text] ?? AccountColor(for: work), name: "Work")
            settings.copies = [work.text: OwnCopy(path: workCopy, icon: icon)]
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
    var permission = ControlPermission.granted
    private var running: [ObservedProcess] = []
    private let catalog: AppCatalog
    // Real process IDs are positive.
    private var nextPID: Int32 = -1

    init(catalog: AppCatalog) {
        self.catalog = catalog
        for account in DemoData.accounts(catalog).prefix(2) {
            let settings = LaunchSettings(account: account, app: catalog.apps[0], catalog: catalog)
            start(DemoData.appPath(of: account), settings)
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

    func permission(for process: ProcessIdentity, ask: Bool) async -> ControlPermission { permission }
    func send(_ link: RawLink, to process: ProcessIdentity) throws(DeliveryFailure) {}

    func bringForward(_ process: ProcessIdentity) {
        frontProcess = process.pid
        onChange?()
    }

    func quit(_ process: ProcessIdentity) {
        running.removeAll { $0.pid == process.pid }
        onChange?()
    }

    func stop(_ process: ProcessIdentity) async -> Bool {
        quit(process)
        return true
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

/// Copies that exist only in memory.
@MainActor
final class InventedCopies: CopyStore {
    nonisolated static let folder = "/Invented/" + AppCopies.folderName
    var prepareProblem: CopyProblem?
    var refusesIcon = false
    var isOriginalNewer = false
    var copyTime: Duration = .seconds(1)
    var paths: Set<String> = [DemoData.workCopy]
    private var icons: Set<String> = [DemoData.workCopy]

    func isOurs(_ path: String) -> Bool { path.hasPrefix(Self.folder + "/") }
    func exists(_ path: String) -> Bool { paths.contains(path) }
    func hasIcon(_ path: String) -> Bool { icons.contains(path) }
    func isOriginalNewer(than path: String, app: SupportedApp) -> Bool { isOriginalNewer }
    func freePath(for name: String, app: SupportedApp) -> String { "\(Self.folder)/\(app.name) \(name).app" }

    func prepare(_ app: SupportedApp, icon: CopyIcon) async throws(CopyProblem) -> PreparedCopy {
        try? await Task.sleep(for: copyTime)
        if let prepareProblem { throw prepareProblem }
        return PreparedCopy(path: "", hasIcon: !refusesIcon)
    }

    func install(_ copy: PreparedCopy, at path: String) throws(CopyProblem) {
        paths.insert(path)
        if copy.hasIcon { icons.insert(path) }
    }

    func discard(_ copy: PreparedCopy) {}
    func setIcon(_ icon: CopyIcon, of path: String, app: SupportedApp) -> Bool {
        if !refusesIcon { icons.insert(path) }
        return !refusesIcon
    }
    func moveToTrash(_ path: String) throws(CopyProblem) { paths.remove(path) }
    func removeLeftovers() {}
}
