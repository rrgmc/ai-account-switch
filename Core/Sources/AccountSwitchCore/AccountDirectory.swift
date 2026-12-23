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
    /// The account that was in front last, or that got the last link.
    public private(set) var lastUsed: AccountID?
    /// An app is running whose account we can't tell.
    public private(set) var hasUnknownAccount = false
    /// Copies that were started without their account's folder.
    public private(set) var copiesWithoutFolder: [ObservedProcess] = []

    @ObservationIgnored public let catalog: AppCatalog
    @ObservationIgnored public let settings: SettingsStore
    @ObservationIgnored private let runtime: any AccountRuntime
    @ObservationIgnored private let accountsFile: AccountsFile
    @ObservationIgnored private var register = AccountRegister()
    @ObservationIgnored private var browserMemory = BrowserMemory()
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

    /// The same account now, also when its ID has changed.
    func current(_ account: Account) -> Account? {
        accounts.first { $0.app == account.app && $0.appFolder == account.appFolder }
    }

    /// The app that the account was last opened from.
    public func appPath(of id: AccountID) -> String? { register.appPaths[id] }

    /// Reads the running processes again.
    public func refresh() {
        var open: [AccountID: ProcessIdentity] = [:]
        var strays: [ObservedProcess] = []
        var foundUnknown = false
        for process in runtime.processes() {
            guard let app = catalog.app(id: process.app) else { continue }
            switch ProcessRole(of: process.details, app: app, appPath: process.appPath, catalog: catalog) {
            case .account(let found):
                guard let identity = process.details?.identity else { continue }
                guard let id = register.record(found, app: app) else {
                    foundUnknown = true
                    continue
                }
                if open[id] == nil { open[id] = identity }
            case .copyWithoutFolder:
                strays.append(process)
            case .unknown:
                foundUnknown = true
            case .helper:
                continue
            }
        }
        accounts = register.accounts
        openAccounts = open
        copiesWithoutFolder = strays
        // A copy without its folder shows the default account's data, or an account of its own.
        hasUnknownAccount = foundUnknown || !strays.isEmpty
        front = open.first { $0.value.pid == runtime.frontProcess }?.key
        if let front { lastUsed = front }
        save()
    }

    // MARK: Guesses

    func gotLink(_ id: AccountID) { lastUsed = id }

    /// A browser came forward, and this process was in front before it.
    public func browserCameForward(after process: Int32) {
        guard let account = openAccounts.first(where: { $0.value.pid == process })?.key else { return }
        browserMemory.browserCameForward(after: account, at: now())
    }

    /// The account that was in front when a browser last came forward.
    public var accountBeforeBrowser: AccountID? { browserMemory.account(at: now()) }

    // MARK: Settings

    public enum IDProblem: Equatable, Sendable {
        case invalid
        case taken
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
        let words = name.split { $0.isWhitespace || $0.isNewline }
        let name = String(words.joined(separator: " ").prefix(Self.maximumNameLength))
        guard !name.isEmpty else { return }
        register.rename(id, to: name)
        accounts = register.accounts
        save()
    }

    /// Nil when the account can get this ID.
    public func problem(withID text: String, for id: AccountID) -> IDProblem? {
        guard let new = AccountID(text) else { return .invalid }
        return new != id && account(new) != nil ? .taken : nil
    }

    /// Links with the old ID stop working. Rules and colors follow the account.
    public func changeID(of id: AccountID, to text: String) {
        guard account(id) != nil, problem(withID: text, for: id) == nil, let new = AccountID(text), new != id
        else { return }
        // The color depends on the ID until the user picks one, and it must not change here.
        let color = color(of: id)
        register.changeID(from: id, to: new)
        browserMemory.changeID(from: id, to: new)
        if lastUsed == id { lastUsed = new }
        if front == id { front = new }
        openAccounts[new] = openAccounts.removeValue(forKey: id)
        accounts = register.accounts
        change {
            $0.colors[id.text] = nil
            $0.colors[new.text] = color
            $0.rules.changeID(from: id, to: new)
        }
        save()
    }

    private func change(_ change: (inout PrivateSettings) -> Void) {
        do {
            try settings.update(change)
            if problem == .notSaved, register == saved { problem = nil }
        } catch {
            if problem != .unreadable { problem = .notSaved }
            log("The settings can't be saved")
        }
    }

    private func save() {
        guard problem != .unreadable, register != saved else { return }
        do {
            let paths = Dictionary(uniqueKeysWithValues: register.appPaths.map { ($0.key.text, $0.value) })
            try settings.update { $0.appPaths = paths }
            try accountsFile.write(register.accounts)
            saved = register
            problem = nil
        } catch {
            problem = .notSaved
            log("The accounts can't be saved")
        }
    }
}
