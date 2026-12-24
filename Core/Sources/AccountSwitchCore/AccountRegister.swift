import Foundation

/// The known accounts, and the app that each was opened from.
public struct AccountRegister: Equatable, Sendable {
    public private(set) var accounts: [Account]
    public private(set) var appPaths: [AccountID: String]

    public init(accounts: [Account] = [], appPaths: [AccountID: String] = [:]) {
        self.accounts = accounts
        self.appPaths = appPaths
    }

    /// Adds or updates the account of a running process. An account is recognized by its app folder,
    /// because two processes can't share that folder.
    ///
    /// Nil when the account is new and its code folder can't be read. Saving a guess could
    /// send other programs' links to the wrong account.
    ///
    /// Without `canHaveIDDefault`, the ID "default" belongs to another account, or to another app.
    public mutating func record(_ found: FoundAccount, app: SupportedApp, canHaveIDDefault: Bool = true) -> AccountID? {
        let key = FolderKey(found.appFolder)
        if let index = accounts.firstIndex(where: { $0.app == found.app && FolderKey($0.appFolder) == key }) {
            // A missing setting doesn't replace a known folder. Another tool may have opened the
            // account without it.
            if case .set(let folder) = found.codeFolder { accounts[index].codeFolder = folder }
            appPaths[accounts[index].id] = found.appPath
            return accounts[index].id
        }

        let codeFolder: String
        switch found.codeFolder {
        case .set(let folder), .notSet(let folder): codeFolder = folder
        case .unreadable: return nil
        }
        let name = found.isDefault ? "Default" : Self.name(forAppFolder: found.appFolder, app: app)
        // Links with "default" go to the default account, so no other account gets that ID.
        let id = AccountID(
            name: name, app: app, accounts: accounts, reservesDefault: !(found.isDefault && canHaveIDDefault))
        accounts.append(Account(
            id: id, name: name, app: found.app, appFolder: found.appFolder, codeFolder: codeFolder))
        appPaths[id] = found.appPath
        return id
    }

    mutating func add(_ account: Account, appPath: String) {
        accounts.append(account)
        appPaths[account.id] = appPath
    }

    mutating func remove(_ id: AccountID) {
        accounts.removeAll { $0.id == id }
        appPaths[id] = nil
    }

    mutating func rename(_ id: AccountID, to name: String) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].name = name
    }

    mutating func changeID(from old: AccountID, to new: AccountID) {
        guard let index = accounts.firstIndex(where: { $0.id == old }) else { return }
        accounts[index].id = new
        appPaths[new] = appPaths.removeValue(forKey: old)
    }

    /// "Work" for a folder called `Claude-Work`, or `Codex-Work` for ChatGPT.
    static func name(forAppFolder folder: String, app: SupportedApp) -> String {
        let path = URL(fileURLWithPath: folder).standardizedFileURL
        for part in [path.lastPathComponent, path.deletingLastPathComponent().lastPathComponent] {
            let separators = "-_. "
            // The default folder can have another name than the app.
            let prefixes = [app.name, (app.defaultAppFolder as NSString).lastPathComponent]
            let suffixes = prefixes.compactMap { prefix -> Substring? in
                guard part.lowercased().hasPrefix(prefix.lowercased()) else { return nil }
                let suffix = part.dropFirst(prefix.count)
                return suffix.first.map(separators.contains) ?? true ? suffix : nil
            }
            guard let suffix = suffixes.first else { return part }
            let rest = suffix.drop(while: separators.contains)
            if let first = rest.first { return first.uppercased() + rest.dropFirst() }
        }
        return app.name
    }
}
