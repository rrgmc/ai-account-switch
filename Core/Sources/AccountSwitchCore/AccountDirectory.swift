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
    /// Copies that were started without their account's folder.
    public private(set) var copiesWithoutFolder: [ObservedProcess] = []

    @ObservationIgnored public let catalog: AppCatalog
    @ObservationIgnored private let runtime: any AccountRuntime
    @ObservationIgnored private let accountsFile: AccountsFile
    @ObservationIgnored private let settingsFile: SettingsFile
    @ObservationIgnored private var register = AccountRegister()
    @ObservationIgnored private var settings = PrivateSettings()
    @ObservationIgnored private var saved: AccountRegister?
    @ObservationIgnored private let log: (String) -> Void

    /// `folder` holds the saved files.
    public init(
        catalog: AppCatalog, runtime: any AccountRuntime, folder: URL, log: @escaping (String) -> Void = { _ in }
    ) {
        self.catalog = catalog
        self.runtime = runtime
        self.log = log
        accountsFile = AccountsFile(folder: folder)
        settingsFile = SettingsFile(folder: folder)
        do {
            settings = try settingsFile.read()
            let paths = settings.appPaths.compactMap { id, path in AccountID(id).map { ($0, path) } }
            register = AccountRegister(
                accounts: try accountsFile.read(), appPaths: Dictionary(uniqueKeysWithValues: paths))
            saved = register
        } catch {
            problem = .unreadable
            log("The saved accounts can't be read")
        }
        accounts = register.accounts
    }

    public func account(_ id: AccountID) -> Account? { accounts.first { $0.id == id } }

    /// The app that the account was last opened from.
    public func appPath(of id: AccountID) -> String? { register.appPaths[id] }

    /// Reads the running processes again.
    public func refresh() {
        var open: [AccountID: ProcessIdentity] = [:]
        var strays: [ObservedProcess] = []
        for process in runtime.processes() {
            guard let app = catalog.app(id: process.app) else { continue }
            switch ProcessRole(of: process.details, app: app, appPath: process.appPath, catalog: catalog) {
            case .account(let found):
                guard let identity = process.details?.identity else { continue }
                if let id = register.record(found, app: app), open[id] == nil { open[id] = identity }
            case .copyWithoutFolder:
                strays.append(process)
            case .helper, .unknown:
                continue
            }
        }
        accounts = register.accounts
        openAccounts = open
        copiesWithoutFolder = strays
        front = open.first { $0.value.pid == runtime.frontProcess }?.key
        save()
    }

    private func save() {
        guard problem != .unreadable, register != saved else { return }
        do {
            settings.appPaths = Dictionary(
                uniqueKeysWithValues: register.appPaths.map { ($0.key.text, $0.value) })
            try settingsFile.write(settings)
            try accountsFile.write(register.accounts)
            saved = register
            problem = nil
        } catch {
            problem = .notSaved
            log("The accounts can't be saved")
        }
    }
}
