import Foundation
import Observation

/// The accounts, and which of them are open. It keeps the saved files up to date.
@MainActor @Observable
public final class AccountDirectory {
    public enum StorageProblem: Equatable, Sendable {
        /// The saved accounts can't be read. We then never write, so that nothing is lost.
        case unreadable
        case notSaved
    }

    public private(set) var accounts: [Account] = []
    public private(set) var openAccounts: [AccountID: ProcessIdentity] = [:]
    public private(set) var front: AccountID?
    public private(set) var problem: StorageProblem?
    /// The account of each app that was in front last, or that got the last link, by the app's ID.
    public private(set) var lastUsed: [String: AccountID] = [:]
    /// The IDs of the apps that have a running process whose account we can't tell.
    public private(set) var appsWithUnknownAccount: Set<String> = []
    /// Copies that were started without their account's folder.
    public private(set) var copiesWithoutFolder: [ObservedProcess] = []

    @ObservationIgnored public let catalog: AppCatalog
    @ObservationIgnored public let settings: SettingsStore
    @ObservationIgnored private let runtime: any AccountRuntime
    @ObservationIgnored private let accountsFile: AccountsFile
    @ObservationIgnored private var register = AccountRegister()
    /// By the app's ID, so that another app doesn't replace the account that started a sign-in.
    @ObservationIgnored private var browserMemory: [String: BrowserMemory] = [:]
    @ObservationIgnored private let now: () -> ContinuousClock.Instant
    @ObservationIgnored private var saved: AccountRegister?
    @ObservationIgnored private let log: (String) -> Void

    /// `folder` holds the saved files.
    public init(
        catalog: AppCatalog, runtime: any AccountRuntime, folder: URL,
        now: @escaping () -> ContinuousClock.Instant = { .now }, log: @escaping (String) -> Void = { _ in }
    ) {
        self.catalog = catalog
        self.runtime = runtime
        self.now = now
        self.log = log
        accountsFile = AccountsFile(folder: folder)
        settings = SettingsStore(file: SettingsFile(folder: folder))
        do {
            try settings.load()
            let paths = settings.value.appPaths.compactMap { id, path in AccountID(id).map { ($0, path) } }
            register = AccountRegister(
                accounts: try accountsFile.read(), appPaths: Dictionary(uniqueKeysWithValues: paths))
            saved = register
        } catch {
            problem = .unreadable
            settings.lock()
            log("The saved accounts can't be read")
        }
        accounts = register.accounts
    }

    public func account(_ id: AccountID) -> Account? { accounts.first { $0.id == id } }

    /// The apps that have accounts, in the order of the catalog.
    public var usedApps: [SupportedApp] {
        catalog.apps.filter { app in accounts.contains { $0.app == app.id } }
    }

    public func accounts(of app: SupportedApp) -> [Account] { accounts.filter { $0.app == app.id } }

    /// The same account now, also when its ID has changed.
    func current(_ account: Account) -> Account? {
        accounts.first { $0.key == account.key }
    }

    /// The app that opens the account: our own copy, or else the app that it was last opened from.
    public func appPath(of id: AccountID) -> String? { ownCopy(of: id)?.path ?? register.appPaths[id] }

    // MARK: Our own copies

    public func ownCopy(of id: AccountID) -> OwnCopy? { settings.value.copies[id.text] }

    /// Uses the original app with its default folder.
    public func usesOriginalApp(_ account: Account) -> Bool { catalog.usesOriginalApp(account) }

    // MARK: The default account

    var markedDefaults: [String: AccountID] { settings.value.defaultAccounts.compactMapValues { AccountID($0) } }

    private func defaultAccount(of app: String) -> Account? {
        catalog.app(id: app).flatMap { catalog.defaultAccount(of: $0, in: accounts, marked: markedDefaults) }
    }

    /// Account links with "default" go to this account.
    public func isDefaultForLinks(_ account: Account) -> Bool { defaultAccount(of: account.app)?.id == account.id }

    /// The other account that has the ID "default" itself. While it does, no account can be marked,
    /// because its own links would go elsewhere.
    public func accountBlockingDefault(_ account: Account) -> Account? {
        accounts.first { $0.app == account.app && $0.id == .default && $0.id != account.id }
    }

    /// Sends account links with "default" to this account.
    public func makeDefault(_ id: AccountID) {
        guard let account = account(id), accountBlockingDefault(account) == nil else { return }
        change { $0.defaultAccounts[account.app] = id.text }
    }

    // MARK: Wrong starts

    /// The account whose copy this process was started from, without the account's folder. Nil for
    /// every process that we may not correct: one that we can't read, one of another tool's copy,
    /// and one that someone started with a folder.
    public func accountStartedWrongly(by process: ObservedProcess) -> Account? {
        guard let app = catalog.app(id: process.app),
              case .copyWithoutFolder(let path) = ProcessRole(
                of: process.details, app: app, appPath: process.appPath, catalog: catalog)
        else { return nil }
        // The settings file can name any path, so the place decides.
        guard catalog.isOwnCopy(path) else { return nil }
        let place = FolderKey(path)
        return accounts.first { account in
            account.app == app.id && !usesOriginalApp(account)
                && ownCopy(of: account.id).map { FolderKey($0.path) == place } == true
        }
    }

    /// A process that was started from the account's copy without its folder.
    public func wrongProcess(of id: AccountID) -> ProcessIdentity? {
        copiesWithoutFolder.first { accountStartedWrongly(by: $0)?.id == id }?.details?.identity
    }

    /// False when it can't be saved. The account then doesn't change.
    func setCopy(_ copy: OwnCopy, of id: AccountID) -> Bool {
        change { $0.copies[id.text] = copy }
    }

    /// False when it can't be saved. The account is then not added.
    func add(_ account: Account, color: AccountColor, copy: OwnCopy) -> Bool {
        var new = register
        new.add(account, appPath: copy.path)
        return replaceRegister(with: new) {
            $0.colors[account.id.text] = color
            $0.copies[account.id.text] = copy
        }
    }

    /// False when it can't be saved. The account then stays. Its folders are never touched.
    func remove(_ id: AccountID) -> Bool {
        var new = register
        new.remove(id)
        let isRemoved = replaceRegister(with: new) {
            $0.colors[id.text] = nil
            $0.copies[id.text] = nil
            $0.rules.remove(id)
            $0.defaultAccounts = $0.defaultAccounts.filter { $0.value != id.text }
        }
        guard isRemoved else { return false }
        for app in browserMemory.keys { browserMemory[app]?.remove(id) }
        lastUsed = lastUsed.filter { $0.value != id }
        return true
    }

    private func replaceRegister(
        with new: AccountRegister, _ change: (inout PrivateSettings) -> Void
    ) -> Bool {
        guard problem != .unreadable else { return false }
        let old = settings.value
        do {
            try settings.update {
                change(&$0)
                $0.appPaths = Self.texts(new.appPaths)
            }
            do {
                try accountsFile.write(new.accounts)
            } catch {
                try? settings.update { $0 = old }
                throw error
            }
        } catch {
            problem = .notSaved
            log("The accounts can't be saved")
            return false
        }
        register = new
        saved = new
        accounts = new.accounts
        problem = nil
        return true
    }

    private static func texts(_ paths: [AccountID: String]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: paths.map { ($0.key.text, $0.value) })
    }

    public func finishSetup() { change { $0.isSetUp = true } }

    /// Reads the running processes again.
    public func refresh() {
        var open: [AccountID: ProcessIdentity] = [:]
        var strays: [ObservedProcess] = []
        var unknown: Set<String> = []
        for process in runtime.processes() {
            guard let app = catalog.app(id: process.app) else { continue }
            switch ProcessRole(of: process.details, app: app, appPath: process.appPath, catalog: catalog) {
            case .account(let found):
                guard let identity = process.details?.identity else { continue }
                let hasDefault = catalog.defaultAccount(of: app, in: register.accounts, marked: markedDefaults) != nil
                let canBeDefault = !hasDefault && catalog.canHaveIDDefault(app)
                guard let id = register.record(found, app: app, canHaveIDDefault: canBeDefault) else {
                    unknown.insert(app.id)
                    continue
                }
                if open[id] == nil { open[id] = identity }
            case .copyWithoutFolder:
                strays.append(process)
            case .unknown:
                unknown.insert(app.id)
            case .helper:
                continue
            }
        }
        accounts = register.accounts
        openAccounts = open
        copiesWithoutFolder = strays
        // A copy without its folder shows the default account's data, or an account of its own.
        appsWithUnknownAccount = unknown.union(strays.map(\.app))
        front = open.first { $0.value.pid == runtime.frontProcess }?.key
        if let front { use(front) }
        save()
    }

    // MARK: Guesses

    func gotLink(_ id: AccountID) { use(id) }

    private func use(_ id: AccountID) {
        if let app = account(id)?.app { lastUsed[app] = id }
    }

    /// A browser came forward, and this process was in front before it.
    public func browserCameForward(after process: Int32) {
        guard let id = openAccounts.first(where: { $0.value.pid == process })?.key, let app = account(id)?.app
        else { return }
        browserMemory[app, default: BrowserMemory()].browserCameForward(after: id, at: now())
    }

    /// The account of this app that was in front when a browser last came forward.
    public func accountBeforeBrowser(app: String) -> AccountID? { browserMemory[app]?.account(at: now()) }

    // MARK: Settings

    public enum IDProblem: Equatable, Sendable {
        case invalid
        case taken
        /// "default" belongs to the default account of the first app.
        case reserved
    }

    public static let maximumNameLength = 40

    public func color(of id: AccountID) -> AccountColor {
        settings.value.colors[id.text] ?? AccountColor(for: id)
    }

    public func setColor(_ color: AccountColor, of id: AccountID) {
        change { $0.colors[id.text] = color }
    }

    public func setRule(_ rule: LinkRule, for group: LinkGroup, app: String) {
        change { $0.rules[app, group] = rule }
    }

    /// Changes nothing when the name is empty.
    public func rename(_ id: AccountID, to name: String) {
        let name = Self.cleanName(name)
        guard !name.isEmpty else { return }
        register.rename(id, to: name)
        accounts = register.accounts
        save()
    }

    /// Nil when the account can get this ID.
    public func problem(withID text: String, for id: AccountID) -> IDProblem? {
        guard let new = AccountID(text) else { return .invalid }
        guard new != id else { return nil }
        if account(new) != nil { return .taken }
        guard new == .default, let account = account(id) else { return nil }
        let canHaveIt = isDefaultForLinks(account) && catalog.app(id: account.app).map(catalog.canHaveIDDefault) == true
        return canHaveIt ? nil : .reserved
    }

    /// Links with the old ID stop working. Rules, colors and the default mark follow the account, and an
    /// account with the ID "default" stays the default one.
    public func changeID(of id: AccountID, to text: String) {
        guard let app = account(id)?.app, problem(withID: text, for: id) == nil, let new = AccountID(text), new != id
        else { return }
        // The color depends on the ID until the user picks one, and it must not change here.
        let color = color(of: id)
        register.changeID(from: id, to: new)
        for app in browserMemory.keys { browserMemory[app]?.changeID(from: id, to: new) }
        lastUsed = lastUsed.mapValues { $0 == id ? new : $0 }
        if front == id { front = new }
        openAccounts[new] = openAccounts.removeValue(forKey: id)
        accounts = register.accounts
        change {
            $0.colors[id.text] = nil
            $0.colors[new.text] = color
            $0.copies[new.text] = $0.copies.removeValue(forKey: id.text)
            $0.rules.changeID(from: id, to: new)
            $0.defaultAccounts = $0.defaultAccounts.mapValues { $0 == id.text ? new.text : $0 }
            if id == .default { $0.defaultAccounts[app] = new.text }
        }
        save()
    }

    @discardableResult
    private func change(_ change: (inout PrivateSettings) -> Void) -> Bool {
        do {
            try settings.update(change)
            if problem == .notSaved, register == saved { problem = nil }
            return true
        } catch {
            if problem != .unreadable { problem = .notSaved }
            log("The settings can't be saved")
            return false
        }
    }

    private func save() {
        guard problem != .unreadable, register != saved else { return }
        do {
            try settings.update { $0.appPaths = Self.texts(register.appPaths) }
            try accountsFile.write(register.accounts)
            saved = register
            problem = nil
        } catch {
            problem = .notSaved
            log("The accounts can't be saved")
        }
    }
}
