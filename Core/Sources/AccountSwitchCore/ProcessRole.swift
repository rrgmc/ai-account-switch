import Foundation

/// The account that a running process belongs to.
public struct FoundAccount: Equatable, Sendable {
    public enum CodeFolder: Equatable, Sendable {
        case set(String)
        /// The process has no setting for it, so it uses the default folder.
        case notSet(String)
        case unreadable
    }

    public var app: String
    public var appFolder: String
    public var codeFolder: CodeFolder
    /// The app that the process was opened from.
    public var appPath: String
    /// The original app with the default app folder.
    public var isDefault: Bool

    public init(app: String, appFolder: String, codeFolder: CodeFolder, appPath: String, isDefault: Bool) {
        self.app = app
        self.appFolder = appFolder
        self.codeFolder = codeFolder
        self.appPath = appPath
        self.isDefault = isDefault
    }
}

/// What a process of a supported app is to us.
public enum ProcessRole: Equatable, Sendable {
    case account(FoundAccount)
    /// A copy that uses the default account's folder. The Dock starts copies like this. It shows
    /// the default account's data, but we never treat it as the default account.
    case copyWithoutFolder(appPath: String)
    case helper
    /// We can't tell the account. This must never be read as "the default account".
    case unknown
}

extension ProcessRole {
    public init(of details: ProcessDetails?, app: SupportedApp, appPath: String, catalog: AppCatalog) {
        guard let details else {
            self = .unknown
            return
        }
        guard FolderKey(appPath + "/Contents/MacOS").contains(FolderKey(details.executable)) else {
            self = FolderKey(appPath).contains(FolderKey(details.executable)) ? .helper : .unknown
            return
        }
        // Electron starts its helpers with a type, and command line tools with this variable.
        if details.argument("type") != .missing || details.environment?["ELECTRON_RUN_AS_NODE"] != nil {
            self = .helper
            return
        }
        guard !app.unsupportedVariables.contains(where: { details.environment?[$0]?.isEmpty == false }) else {
            self = .unknown
            return
        }

        let defaultAppFolder = catalog.defaultAppFolder(of: app)
        let appFolder: String
        switch details.value(of: app.appFolder) {
        case .value(let path) where path.hasPrefix("/"): appFolder = path
        case .missing: appFolder = defaultAppFolder
        default:
            self = .unknown
            return
        }

        if let again = app.appFolderAgain {
            switch details.value(of: again) {
            case .value(let path) where path.hasPrefix("/") && FolderKey(path) == FolderKey(appFolder): break
            case .missing: break
            default:
                self = .unknown
                return
            }
        }

        let codeFolder: FoundAccount.CodeFolder
        switch details.value(of: app.codeFolder) {
        case .value(let path) where path.hasPrefix("/"): codeFolder = .set(path)
        case .missing: codeFolder = .notSet(catalog.defaultCodeFolder(of: app))
        default: codeFolder = .unreadable
        }

        let usesDefaultFolder = FolderKey(appFolder) == FolderKey(defaultAppFolder)
        let isOriginal = catalog.originalPaths(of: app).contains { FolderKey($0) == FolderKey(appPath) }
        if usesDefaultFolder, !isOriginal {
            self = .copyWithoutFolder(appPath: appPath)
            return
        }
        self = .account(FoundAccount(
            app: app.id, appFolder: usesDefaultFolder ? defaultAppFolder : appFolder,
            codeFolder: codeFolder, appPath: appPath, isDefault: usesDefaultFolder))
    }
}

extension ProcessDetails {
    enum Setting: Equatable {
        case value(String)
        case missing
        /// It is set without a usable value, or macOS doesn't show it.
        case unreadable
    }

    func value(of setting: SupportedApp.FolderSetting) -> Setting {
        switch setting {
        case .argument(let name):
            return argument(name)
        case .variable(let name):
            guard let environment else { return .unreadable }
            guard let value = environment[name], !value.isEmpty else { return .missing }
            return .value(value)
        }
    }

    /// Reads a switch as Chromium does: one or two hyphens, the last one wins, and nothing after
    /// `--` counts.
    func argument(_ name: String) -> Setting {
        var result = Setting.missing
        for argument in arguments.prefix(while: { $0 != "--" }) {
            for prefix in ["--", "-"] {
                if argument == prefix + name || argument == prefix + name + "=" {
                    result = .unreadable
                } else if argument.hasPrefix(prefix + name + "=") {
                    result = .value(String(argument.dropFirst(prefix.count + name.count + 1)))
                }
            }
        }
        return result
    }
}
