import AccountSwitchCore
import Foundation

/// The invented accounts.
enum DemoData {
    static func standInBundleID(of app: SupportedApp) -> String {
        "com.rrgmc.ai-account-switch.link-target" + (app.id == SupportedApp.claude.id ? "" : ".\(app.id)")
    }

    /// The supported apps with schemes and places of their own. A Debug build declares these schemes.
    static let apps: [SupportedApp] = AppCatalog(home: "").apps.map { app in
        var app = app
        app.scheme = "ai-account-switch-test" + (app.id == SupportedApp.claude.id ? "" : "-\(app.id)")
        app.originalPaths = [appPath(app.name)]
        return app
    }

    static func appPath(_ name: String) -> String { "/Invented/\(name).app" }

    /// "Work" has a copy of ours for each app, and "Client" is opened from another tool's copy.
    private static func hasCopy(_ account: Account) -> Bool { account.name == "Work" }
    static let copies = Set(apps.map { InventedCopies.path(for: "Work", app: $0) })

    static func appPath(of account: Account, _ catalog: AppCatalog) -> String {
        guard let app = catalog.app(id: account.app) else { return "" }
        if hasCopy(account) { return InventedCopies.path(for: account.name, app: app) }
        return FolderKey(account.appFolder) == FolderKey(catalog.defaultAppFolder(of: app))
            ? appPath(app.name) : appPath("Other Tool/\(app.name) \(account.name)")
    }

    static func accounts(_ catalog: AppCatalog) -> [Account] {
        catalog.apps.flatMap { app in
            // "Work" of ChatGPT is `work-chatgpt`.
            let suffix = app.id == SupportedApp.claude.id ? "" : "-\(app.id)"
            func account(_ id: String, _ name: String) -> Account {
                Account(
                    id: AccountID(id + suffix)!, name: name, app: app.id,
                    appFolder: "\(catalog.defaultAppFolder(of: app))-\(name)",
                    codeFolder: "\(catalog.defaultCodeFolder(of: app))-\(id)")
            }
            let personal = Account(
                id: AccountID("personal" + suffix)!, name: "Personal", app: app.id,
                appFolder: catalog.defaultAppFolder(of: app), codeFolder: catalog.defaultCodeFolder(of: app))
            let others = [account("work", "Work"), account("client", "Client")]
            return [personal] + (app.id == SupportedApp.claude.id ? others : [others[0]])
        }
    }

    /// Stands in for `claude` and `codex`.
    static func writeProgram(to folder: URL) throws -> URL {
        let url = folder.appending(path: "program"), events = folder.appending(path: "terminal-events").path
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = """
            #!/bin/sh
            printf '%s | %s | %s | %s\\n' "$TERM_PROGRAM" "$PWD" "${CLAUDE_CONFIG_DIR-none}" "${CODEX_HOME-none}" \
              | tee -a "\(events)"
            printf 'This is the demo.\\n'
            sleep 5
            """
        try Data((text + "\n").utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    static func write(to folder: URL, catalog: AppCatalog, isInvented: Bool = true) throws {
        let accounts = accounts(catalog)
        // The accounts start anew, and the other settings stay, so that a restart can be tested.
        var settings = (try? SettingsFile(folder: folder).read()) ?? PrivateSettings()
        settings.appPaths = [:]
        for account in accounts {
            settings.appPaths[account.id.text] = isInvented
                ? appPath(of: account, catalog) : catalog.app(id: account.app)?.originalPaths.first
        }
        if isInvented {
            settings.copies = [:]
            for account in accounts where hasCopy(account) {
                let icon = CopyIcon(
                    color: settings.colors[account.id.text] ?? AccountColor(for: account.id), name: account.name)
                settings.copies[account.id.text] = OwnCopy(path: appPath(of: account, catalog), icon: icon)
            }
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
    private static let open: Set<String> = ["personal", "work", "personal-chatgpt"]
    // Real process IDs are positive.
    private var nextPID: Int32 = -1

    init(catalog: AppCatalog) {
        self.catalog = catalog
        for account in DemoData.accounts(catalog).reversed() where Self.open.contains(account.id.text) {
            guard let app = catalog.app(id: account.app) else { continue }
            start(DemoData.appPath(of: account, catalog), app, LaunchSettings(account: account, app: app, catalog: catalog))
        }
    }

    func processes() -> [ObservedProcess] { running }

    func open(_ appPath: String, app: SupportedApp, settings: LaunchSettings) async throws(DeliveryFailure) {
        try? await Task.sleep(for: .seconds(1))
        start(appPath, app, settings)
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

    private func start(_ appPath: String, _ app: SupportedApp, _ settings: LaunchSettings) {
        let details = ProcessDetails(
            identity: ProcessIdentity(pid: nextPID, started: 0), executable: "\(appPath)/Contents/MacOS/\(app.name)",
            arguments: settings.arguments,
            environment: settings.environment.merging(["HOME": catalog.home]) { value, _ in value })
        running.append(ObservedProcess(app: app.id, pid: nextPID, appPath: appPath, details: details))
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
    static func all(_ catalog: AppCatalog) -> [String: any DefaultAppSystem] {
        Dictionary(uniqueKeysWithValues: catalog.apps.map { ($0.id, InventedDefaultApps()) })
    }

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

/// Terminals that open nothing. The folders and the keyboard are the real ones.
@MainActor
final class InventedTerminals: TerminalSystem {
    private let system = SystemTerminals(mayAskForPermission: false)
    func isInstalled(_ terminal: TerminalApp) -> Bool { true }
    func isFolder(_ path: String) -> Bool { system.isFolder(path) }
    var isChoiceKeyDown: Bool { system.isChoiceKeyDown }
    func run(_ command: TerminalCommand, in terminal: TerminalApp) async throws(TerminalFailure) {
        Log.write("The demo doesn't open \(terminal.name)")
    }
}

/// Copies that exist only in memory.
@MainActor
final class InventedCopies: CopyStore {
    nonisolated static let folder = "/Invented/" + AppCopies.folderName
    var prepareProblem: CopyProblem?
    var refusesIcon = false
    var isOriginalNewer = false
    var copyTime: Duration = .seconds(1)
    var paths = DemoData.copies
    private var icons = DemoData.copies

    func isOurs(_ path: String) -> Bool { path.hasPrefix(Self.folder + "/") }
    func exists(_ path: String) -> Bool { paths.contains(path) }
    func hasIcon(_ path: String) -> Bool { icons.contains(path) }
    func isOriginalNewer(than path: String, app: SupportedApp) -> Bool { isOriginalNewer }
    func freePath(for name: String, app: SupportedApp) -> String { Self.path(for: name, app: app) }
    nonisolated static func path(for name: String, app: SupportedApp) -> String { "\(folder)/\(app.name) \(name).app" }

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
